using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace OpenFood;

[StructLayout(LayoutKind.Sequential)]
internal readonly unsafe struct NativeBytes(byte* data, nuint length)
{
    private readonly byte* data = data;
    private readonly nuint length = length;

    internal byte[] Copy() => new ReadOnlySpan<byte>(data, checked((int)length)).ToArray();
}

[StructLayout(LayoutKind.Sequential)]
internal readonly struct NativeReply
{
    internal readonly NativeBytes Bytes;
    internal readonly uint Status;
}

[StructLayout(LayoutKind.Sequential)]
internal readonly unsafe struct HostDescriptor(
    nuint context,
    delegate* unmanaged[Cdecl]<nuint, ulong, NativeBytes, void> start,
    delegate* unmanaged[Cdecl]<nuint, ulong, void> cancel,
    delegate* unmanaged[Cdecl]<nuint, void> release)
{
    private readonly nuint context = context;
    private readonly delegate* unmanaged[Cdecl]<nuint, ulong, NativeBytes, void> start = start;
    private readonly delegate* unmanaged[Cdecl]<nuint, ulong, void> cancel = cancel;
    private readonly delegate* unmanaged[Cdecl]<nuint, void> release = release;
}

internal sealed class ClientHandle : SafeHandleZeroOrMinusOneIsInvalid
{
    internal ClientHandle(nint value) : base(ownsHandle: true) => SetHandle(value);
    protected override bool ReleaseHandle() { NativeMethods.FreeClient(handle); return true; }
}

internal sealed class PageHandle : SafeHandleZeroOrMinusOneIsInvalid
{
    internal PageHandle(nint value) : base(ownsHandle: true) => SetHandle(value);
    protected override bool ReleaseHandle() { NativeMethods.FreePage(handle); return true; }
}

internal sealed class OperationHandle : SafeHandleZeroOrMinusOneIsInvalid
{
    internal OperationHandle(nint value) : base(ownsHandle: true) => SetHandle(value);
    protected override bool ReleaseHandle() { NativeMethods.FreeOperation(handle); return true; }
}

internal static unsafe partial class NativeMethods
{
    private const string Library = "openfood_csharp";

    [LibraryImport(Library, EntryPoint = "openfood_csharp_v1_client_create")]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial NativeReply CreateClient(NativeBytes configuration, HostDescriptor ranker, out nint client);

    [LibraryImport(Library, EntryPoint = "openfood_csharp_v1_command")]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial NativeReply Command(ClientHandle client, NativeBytes packet, HostDescriptor callback);

    [LibraryImport(Library, EntryPoint = "openfood_csharp_v1_utility")]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial NativeReply Utility(NativeBytes packet);

    [LibraryImport(Library, EntryPoint = "openfood_csharp_v1_start")]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial NativeReply Start(ClientHandle client, NativeBytes packet, nuint context,
        delegate* unmanaged[Cdecl]<nuint, uint, NativeBytes, nint, void> completed, out nint operation);

    [LibraryImport(Library, EntryPoint = "openfood_csharp_v1_next")]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial NativeReply Next(PageHandle page, nuint context,
        delegate* unmanaged[Cdecl]<nuint, uint, NativeBytes, nint, void> completed, out nint operation);

    [LibraryImport(Library, EntryPoint = "openfood_csharp_v1_cancel")]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial void Cancel(OperationHandle operation);

    [LibraryImport(Library, EntryPoint = "openfood_csharp_v1_callback_complete")]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial void CompleteCallback(ulong id, uint status, NativeBytes packet);

    [LibraryImport(Library, EntryPoint = "openfood_csharp_v1_reply_free")]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial void FreeReply(NativeReply reply);

    [LibraryImport(Library, EntryPoint = "openfood_csharp_v1_client_free")]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial void FreeClient(nint client);

    [LibraryImport(Library, EntryPoint = "openfood_csharp_v1_page_free")]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial void FreePage(nint page);

    [LibraryImport(Library, EntryPoint = "openfood_csharp_v1_operation_free")]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial void FreeOperation(nint operation);
}
