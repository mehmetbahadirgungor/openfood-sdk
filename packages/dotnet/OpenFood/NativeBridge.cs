using System.Collections.Concurrent;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace OpenFood;

internal sealed class NativeFailure(byte[] payload) : Exception("OpenFood operation failed")
{
    internal byte[] Payload { get; } = payload;
}

internal readonly record struct NativeCompletion(byte[] Bytes, PageHandle? Page);
internal delegate Task<byte[]> PacketCallback(byte[] packet, CancellationToken cancellation);

internal static class NativeBridge
{
    internal static unsafe ClientHandle Create(ReadOnlySpan<byte> configuration, PacketCallback? ranker = null)
    {
        var callback = HostCallback.CreateDescriptor(ranker, out var root);
        var transferred = false;
        try
        {
            fixed (byte* bytes = configuration)
            {
                var reply = NativeMethods.CreateClient(new(bytes, (nuint)configuration.Length), callback, out var client);
                transferred = true;
                ReadReply(reply);
                return new ClientHandle(client);
            }
        }
        finally
        {
            if (!transferred && root.IsAllocated) root.Free();
        }
    }

    internal static unsafe byte[] Command(ClientHandle client, ReadOnlySpan<byte> packet, PacketCallback? provider = null)
    {
        var callback = HostCallback.CreateDescriptor(provider, out var root);
        var transferred = false;
        try
        {
            fixed (byte* bytes = packet)
            {
                var reply = NativeMethods.Command(client, new(bytes, (nuint)packet.Length), callback);
                transferred = true;
                return ReadReply(reply);
            }
        }
        finally
        {
            if (!transferred && root.IsAllocated) root.Free();
        }
    }

    internal static unsafe Task<NativeCompletion> Start(ClientHandle client, ReadOnlySpan<byte> packet, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var completion = new Completion();
        nint operation = 0;
        try
        {
            fixed (byte* bytes = packet)
            {
                ReadReply(NativeMethods.Start(client, new(bytes, (nuint)packet.Length), completion.Context, &Finish, out operation));
            }
        }
        catch
        {
            if (operation == 0) completion.Free();
            else NativeMethods.FreeOperation(operation);
            throw;
        }
        return AwaitOperation(new OperationHandle(operation), completion.Task, token);
    }

    internal static unsafe byte[] Utility(ReadOnlySpan<byte> packet)
    {
        fixed (byte* bytes = packet)
            return ReadReply(NativeMethods.Utility(new(bytes, (nuint)packet.Length)));
    }

    internal static unsafe Task<NativeCompletion> Next(PageHandle page, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var completion = new Completion();
        nint operation = 0;
        try
        {
            ReadReply(NativeMethods.Next(page, completion.Context, &Finish, out operation));
        }
        catch
        {
            if (operation == 0) completion.Free();
            else NativeMethods.FreeOperation(operation);
            throw;
        }
        return AwaitOperation(new OperationHandle(operation), completion.Task, token);
    }

    private static async Task<NativeCompletion> AwaitOperation(
        OperationHandle operation, Task<NativeCompletion> completion, CancellationToken token)
    {
        using (operation)
        using (token.UnsafeRegister(static state => NativeMethods.Cancel((OperationHandle)state!), operation))
            return await completion.ConfigureAwait(false);
    }

    private static byte[] ReadReply(NativeReply reply)
    {
        try
        {
            byte[] bytes = reply.Bytes.Copy();
            return reply.Status == 0 ? bytes : throw new NativeFailure(bytes);
        }
        finally
        {
            NativeMethods.FreeReply(reply);
        }
    }

    private sealed class Completion
    {
        private readonly TaskCompletionSource<NativeCompletion> source = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly GCHandle root;

        internal Completion() => root = GCHandle.Alloc(this);
        internal nuint Context => (nuint)GCHandle.ToIntPtr(root);
        internal Task<NativeCompletion> Task => source.Task;
        internal void Free() => root.Free();

        internal void SetResult(NativeCompletion result) => source.SetResult(result);
        internal void SetException(Exception failure) => source.TrySetException(failure);
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void Finish(nuint context, uint status, NativeBytes bytes, nint nativePage)
    {
        Completion? completion = null;
        PageHandle? page = null;
        try
        {
            completion = GCHandle.FromIntPtr((nint)context).Target as Completion;
            page = nativePage == 0 ? null : new PageHandle(nativePage);
            var payload = bytes.Copy();
            if (status != 0) throw new NativeFailure(payload);
            completion?.SetResult(new(payload, page));
        }
        catch (Exception error)
        {
            try { page?.Dispose(); } catch { }
            try { completion?.SetException(error); } catch { }
        }
        finally
        {
            try { completion?.Free(); } catch { }
        }
    }
}

internal sealed class HostCallback(PacketCallback callback)
{
    private readonly ConcurrentDictionary<ulong, Invocation> pending = new();

    internal static unsafe HostDescriptor CreateDescriptor(PacketCallback? callback, out GCHandle root)
    {
        root = default;
        if (callback is null) return default;
        root = GCHandle.Alloc(new HostCallback(callback));
        return new((nuint)GCHandle.ToIntPtr(root), &Start, &Cancel, &Release);
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void Start(nuint context, ulong id, NativeBytes packet)
    {
        HostCallback? host = null;
        Invocation? invocation = null;
        var added = false;
        try
        {
            host = (HostCallback)GCHandle.FromIntPtr((nint)context).Target!;
            var payload = packet.Copy();
            var active = new Invocation();
            invocation = active;
            if (!host.pending.TryAdd(id, active))
            {
                invocation = null;
                _ = active.FinishAsync();
                throw new InvalidOperationException("Duplicate OpenFood callback identifier");
            }
            added = true;
            _ = Task.Run(() => host.Invoke(id, payload, active));
        }
        catch (Exception)
        {
            if (added && host is not null) host.pending.TryRemove(id, out _);
            if (invocation is not null) _ = invocation.FinishAsync();
            try { Send(id, 1, """{"code":"parse"}"""u8); } catch { }
        }
    }

    private async Task Invoke(ulong id, byte[] payload, Invocation invocation)
    {
        try
        {
            invocation.Token.ThrowIfCancellationRequested();
            byte[] result = await callback(payload, invocation.Token).ConfigureAwait(false);
            Send(id, 0, result);
        }
        catch (NativeFailure failure)
        {
            Send(id, 1, failure.Payload);
        }
        catch (OperationCanceledException)
        {
            Send(id, 1, """{"code":"cancelled"}"""u8);
        }
        catch (Exception)
        {
            Send(id, 1, """{"code":"parse"}"""u8);
        }
        finally
        {
            pending.TryRemove(id, out _);
            await invocation.FinishAsync().ConfigureAwait(false);
        }
    }

    private static unsafe void Send(ulong id, uint status, ReadOnlySpan<byte> packet)
    {
        fixed (byte* bytes = packet)
            NativeMethods.CompleteCallback(id, status, new(bytes, (nuint)packet.Length));
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void Cancel(nuint context, ulong id)
    {
        try
        {
            if (GCHandle.FromIntPtr((nint)context).Target is HostCallback host
                && host.pending.TryGetValue(id, out var invocation))
            {
                invocation.Cancel();
            }
        }
        catch (Exception)
        {
            // Unmanaged entry points must never unwind managed exceptions into native frames.
        }
    }

    private sealed class Invocation
    {
        private readonly CancellationTokenSource source = new();
        private readonly object gate = new();
        private Task? cancellation;
        private bool finished;

        internal CancellationToken Token => source.Token;

        internal void Cancel()
        {
            lock (gate)
            {
                if (!finished) cancellation ??= source.CancelAsync();
            }
        }

        internal async Task FinishAsync()
        {
            Task? pendingCancellation;
            lock (gate)
            {
                finished = true;
                pendingCancellation = cancellation;
            }
            try
            {
                if (pendingCancellation is not null) await pendingCancellation.ConfigureAwait(false);
            }
            catch (Exception)
            {
                // Exceptions from consumer cancellation handlers stay on the managed side.
            }
            finally
            {
                source.Dispose();
            }
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void Release(nuint context)
    {
        try
        {
            GCHandle.FromIntPtr((nint)context).Free();
        }
        catch (Exception)
        {
            // Unmanaged entry points must never unwind managed exceptions into native frames.
        }
    }
}
