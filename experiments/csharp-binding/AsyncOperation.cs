using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

public sealed partial class Client
{
    public async Task<int> SearchAsync(
        uint id,
        int query,
        TimeSpan timeout,
        CancellationToken cancellation = default)
    {
        using var deadline = new CancellationTokenSource(timeout);
        using var combined = CancellationTokenSource.CreateLinkedTokenSource(cancellation, deadline.Token);
        using var operation = new AsyncOperation(this, id);
        using var registration = combined.Token.Register(operation.Cancel);
        operation.Begin(query);
        try
        {
            return await operation.Completion;
        }
        catch (OperationCanceledException) when (deadline.IsCancellationRequested && !cancellation.IsCancellationRequested)
        {
            throw new TimeoutException("The provider exceeded its deadline.");
        }
    }

    private sealed partial class AsyncOperation : SafeHandle
    {
        private readonly TaskCompletionSource<int> completion = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly CancellationTokenSource cancellation = new();
        private readonly GCHandle root;

        [LibraryImport(Library)]
        private static unsafe partial nint poc_async_create(Client client, uint id, nuint context,
            delegate* unmanaged[Cdecl]<nuint, nuint, int, void> start,
            delegate* unmanaged[Cdecl]<nuint, int, int, void> finish,
            delegate* unmanaged[Cdecl]<nuint, void> cancel);

        [LibraryImport(Library)]
        private static partial void poc_async_destroy(nint op);

        [LibraryImport(Library)]
        private static partial void poc_async_begin(AsyncOperation op, int query);

        [LibraryImport(Library)]
        private static partial void poc_async_cancel(AsyncOperation op);

        [LibraryImport(Library)]
        private static partial void poc_async_complete(AsyncOperation op, int status, int result);

        public unsafe AsyncOperation(Client client, uint id)
            : base(nint.Zero, true)
        {
            root = GCHandle.Alloc(this);
            try
            {
                SetHandle(poc_async_create(client, id, (nuint)GCHandle.ToIntPtr(root), &Start, &Finish, &RequestCancellation));
                if (IsInvalid)
                    throw new KeyNotFoundException("No asynchronous provider is registered for that ID.");
            }
            catch
            {
                root.Free();
                cancellation.Dispose();
                throw;
            }
        }

        public override bool IsInvalid => handle == nint.Zero;

        protected override bool ReleaseHandle()
        {
            poc_async_destroy(handle);
            root.Free();
            cancellation.Dispose();
            return true;
        }

        public Task<int> Completion => completion.Task;
        public void Begin(int query) => poc_async_begin(this, query);
        public void Cancel() => poc_async_cancel(this);

        private static AsyncOperation FromContext(nuint context) =>
            (AsyncOperation)GCHandle.FromIntPtr((nint)context).Target!;

        [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
        private static void Start(nuint context, nuint provider, int query) =>
            _ = FromContext(context).Invoke(provider, query);

        private async Task Invoke(nuint context, int query)
        {
            int status;
            int result = 0;
            try
            {
                cancellation.Token.ThrowIfCancellationRequested();
                var provider = (Func<int, CancellationToken, Task<int>>)GCHandle.FromIntPtr((nint)context).Target!;
                result = await provider(query, cancellation.Token);
                cancellation.Token.ThrowIfCancellationRequested();
                status = 0;
            }
            catch (OperationCanceledException) when (cancellation.IsCancellationRequested)
            {
                status = 3;
            }
            catch (Exception)
            {
                status = 1;
            }

            poc_async_complete(this, status, result);
        }

        [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
        private static void Finish(nuint context, int status, int result)
        {
            var operation = FromContext(context);
            switch (status)
            {
                case 0: operation.completion.TrySetResult(result); break;
                case 3: operation.completion.TrySetCanceled(operation.cancellation.Token); break;
                default: operation.completion.TrySetException(new ProviderException()); break;
            }
        }

        [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
        private static void RequestCancellation(nuint context)
        {
            var operation = FromContext(context);
            try
            {
                operation.cancellation.Cancel();
            }
            catch (AggregateException)
            {
                // A consumer cancellation handler must not throw across the C ABI.
                // The provider still owns the pending result and completes it once.
            }
        }
    }
}
