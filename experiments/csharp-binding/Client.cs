using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

public sealed partial class Client : SafeHandle
{
    private const string Library = "poc_callback";

    [LibraryImport(Library)]
    private static partial nint poc_create();

    [LibraryImport(Library)]
    private static partial void poc_destroy(nint client);

    [LibraryImport(Library)]
    private static unsafe partial int poc_register(Client client, uint id, nuint context,
        delegate* unmanaged[Cdecl]<nuint, int, int*, int> callback,
        delegate* unmanaged[Cdecl]<nuint, void> release);

    [LibraryImport(Library)]
    private static partial int poc_remove(Client client, uint id);

    [LibraryImport(Library)]
    private static partial int poc_search(Client client, uint id, int query, out int result);

    public Client() : base(nint.Zero, true) => SetHandle(poc_create());

    public override bool IsInvalid => handle == nint.Zero;

    protected override bool ReleaseHandle()
    {
        poc_destroy(handle);
        return true;
    }

    public bool Register(uint id, Func<int, int> provider) => RegisterProvider(id, provider, true);

    public bool RegisterAsync(uint id, Func<int, CancellationToken, Task<int>> provider) =>
        RegisterProvider(id, provider, false);

    private unsafe bool RegisterProvider(uint id, Delegate provider, bool synchronous)
    {
        var root = GCHandle.Alloc(provider);
        try
        {
            delegate* unmanaged[Cdecl]<nuint, int, int*, int> callback = synchronous ? &Dispatch : null;
            if (poc_register(this, id, (nuint)GCHandle.ToIntPtr(root), callback, &Release) == 1)
                return true;
        }
        catch
        {
            root.Free();
            throw;
        }
        root.Free();
        return false;
    }

    public bool Remove(uint id) => poc_remove(this, id) == 1;

    public Task<int> Search(uint id, int query) => Task.Run(() =>
    {
        int status = poc_search(this, id, query, out int result);
        return status switch
        {
            0 => result,
            1 => throw new ProviderException(),
            2 => throw new KeyNotFoundException(),
            _ => throw new InvalidOperationException("Unexpected native status.")
        };
    });

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static unsafe int Dispatch(nuint context, int query, int* result)
    {
        try
        {
            var provider = (Func<int, int>)GCHandle.FromIntPtr((nint)context).Target!;
            *result = provider(query);
            return 0;
        }
        catch (Exception)
        {
            return 1;
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void Release(nuint context) => GCHandle.FromIntPtr((nint)context).Free();
}

public sealed class ProviderException : Exception;
