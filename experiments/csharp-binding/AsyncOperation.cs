using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

public sealed partial class Client
{
    public static async Task<int> SearchAsync(
        Func<int, CancellationToken, Task<int>> provider,
        int query,
        TimeSpan timeout,
        CancellationToken cancellation = default)
    {
        using var deadline = new CancellationTokenSource(timeout);
        using var combined = CancellationTokenSource.CreateLinkedTokenSource(cancellation, deadline.Token);
        using var operation = new AsyncOperation(provider);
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
        private readonly Func<int, CancellationToken, Task<int>> provider;
        private readonly TaskCompletionSource<int> completion = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly CancellationTokenSource cancellation = new();
        private readonly GCHandle root;

        [LibraryImport(Library)]
        private static unsafe partial nint poc_async_create(nuint context,
            delegate* unmanaged[Cdecl]<nuint, int, void> start,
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

        public unsafe AsyncOperation(Func<int, CancellationToken, Task<int>> provider)
            : base(nint.Zero, true)
        {
            this.provider = provider;
            root = GCHandle.Alloc(this);
            try
            {
                SetHandle(poc_async_create((nuint)GCHandle.ToIntPtr(root), &Start, &Finish, &RequestCancellation));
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
        private static void Start(nuint context, int query) => _ = FromContext(context).Invoke(query);

        private async Task Invoke(int query)
        {
            int status;
            int result = 0;
            try
            {
                cancellation.Token.ThrowIfCancellationRequested();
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
