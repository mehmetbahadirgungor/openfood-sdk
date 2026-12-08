using System;
using System.IO;
using Microsoft.Build.Framework;
using Microsoft.Build.Utilities;

public sealed class VerifyOpenFoodNativeAssetsTask : Task
{
    [Required] public string PackageId { get; set; }
    public string Library { get; set; }
    public string Rid { get; set; }
    public string NativeDir { get; set; }

    public override bool Execute()
    {
        string stem;
        switch (PackageId)
        {
            case "OpenFood": stem = "openfood_csharp"; break;
            case "OpenFood.Off": stem = "openfood_off_native"; break;
            case "OpenFood.Usda": stem = "openfood_usda_native"; break;
            default: return Error("Unsupported OpenFood package: " + PackageId);
        }
        var single = !string.IsNullOrEmpty(Library);
        if (single == !string.IsNullOrEmpty(NativeDir))
            return Error("OpenFood NuGet packages require one of OpenFoodNativeLibrary or OpenFoodNativeDir.");

        try
        {
            if (single)
                return VerifyLibrary(Library, Rid, stem);

            var root = Path.GetFullPath(NativeDir).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            var files = Directory.GetFiles(root, "*", SearchOption.AllDirectories);
            if (files.Length == 0)
                return Error("OpenFoodNativeDir contains no native libraries.");

            foreach (var file in files)
            {
                var parts = file.Substring(root.Length).Split(Path.DirectorySeparatorChar);
                if (parts.Length != 3 || parts[1] != "native")
                    return Error("OpenFoodNativeDir assets must use <rid>/native/<library>: " + file);
                if (!VerifyLibrary(file, parts[0], stem))
                    return false;
            }
            return true;
        }
        catch (Exception error) when (error is IOException || error is UnauthorizedAccessException)
        {
            return Error("Could not read an OpenFood native asset: " + error.Message);
        }
    }

    private bool VerifyLibrary(string path, string rid, string stem)
    {
        var parts = (rid ?? "").Split('-');
        if (parts.Length != 2 || (parts[1] != "x64" && parts[1] != "arm64"))
            return Error("Unsupported OpenFood native RID: " + rid);

        string expected;
        switch (parts[0])
        {
            case "linux": expected = "lib" + stem + ".so"; break;
            case "osx": expected = "lib" + stem + ".dylib"; break;
            case "win": expected = stem + ".dll"; break;
            default: return Error("Unsupported OpenFood native RID: " + rid);
        }
        if (Path.GetFileName(path) != expected)
            return Error("Expected " + expected + " for " + rid + ": " + path);

        using (var reader = new BinaryReader(File.OpenRead(path)))
        {
            var arm64 = parts[1] == "arm64";
            var magic = reader.ReadUInt32();
            var valid = parts[0] == "linux" ? IsElf(reader, magic, arm64) :
                parts[0] == "osx" ? IsMachO(reader, magic, arm64) : IsPe(reader, magic, arm64);
            return valid || Error("OpenFood native binary does not match " + rid + ": " + path);
        }
    }

    private static bool IsElf(BinaryReader reader, uint magic, bool arm64)
    {
        if (magic != 0x464c457f || reader.BaseStream.Length < 64 || reader.ReadUInt16() != 0x0102)
            return false;
        reader.BaseStream.Position = 16;
        if (reader.ReadUInt16() != 3 || reader.ReadUInt16() != (arm64 ? 0xb7 : 0x3e))
            return false;

        var length = (ulong)reader.BaseStream.Length;
        reader.BaseStream.Position = 32;
        var offset = reader.ReadUInt64();
        reader.BaseStream.Position = 52;
        var headerSize = reader.ReadUInt16();
        var entrySize = reader.ReadUInt16();
        var count = reader.ReadUInt16();
        if (headerSize != 64 || entrySize != 56 || offset < headerSize || offset > length ||
            (ulong)count * entrySize > length - offset)
            return false;

        var hasLoad = false;
        var hasDynamic = false;
        for (var index = 0; index < count; index++)
        {
            var header = (long)(offset + (ulong)index * entrySize);
            reader.BaseStream.Position = header;
            var type = reader.ReadUInt32();
            if (type != 1 && type != 2) // PT_LOAD and PT_DYNAMIC
                continue;
            reader.BaseStream.Position = header + 8;
            var position = reader.ReadUInt64();
            reader.BaseStream.Position = header + 32;
            var size = reader.ReadUInt64();
            if (position > length || size > length - position)
                return false;
            hasLoad |= type == 1 && size > 0;
            hasDynamic |= type == 2 && size > 0;
        }
        return hasLoad && hasDynamic;
    }

    private static bool IsMachO(BinaryReader reader, uint magic, bool arm64)
    {
        var cpu = arm64 ? 0x0100000cu : 0x01000007u;
        var length = (ulong)reader.BaseStream.Length;
        if (magic == 0xfeedfacf)
            return IsMachOSlice(reader, 0, length, cpu);

        var wide = magic == 0xbfbafeca;
        if (!wide && magic != 0xbebafeca)
            return false;
        var count = ReadBigEndian32(reader);
        var entrySize = wide ? 32u : 20u;
        var tableEnd = 8 + (ulong)count * entrySize;
        if (tableEnd > length)
            return false;
        for (uint index = 0; index < count; index++)
        {
            reader.BaseStream.Position = (long)(8 + (ulong)index * entrySize);
            if (ReadBigEndian32(reader) != cpu)
                continue;
            reader.ReadUInt32(); // CPU subtype
            var offset = wide ? (ulong)ReadBigEndian32(reader) << 32 | ReadBigEndian32(reader) : ReadBigEndian32(reader);
            var size = wide ? (ulong)ReadBigEndian32(reader) << 32 | ReadBigEndian32(reader) : ReadBigEndian32(reader);
            return offset >= tableEnd && offset <= length && size <= length - offset &&
                IsMachOSlice(reader, offset, size, cpu);
        }
        return false;
    }

    private static bool IsMachOSlice(BinaryReader reader, ulong offset, ulong size, uint cpu)
    {
        if (size < 32)
            return false;
        reader.BaseStream.Position = (long)offset;
        if (reader.ReadUInt32() != 0xfeedfacf || reader.ReadUInt32() != cpu)
            return false;
        reader.ReadUInt32(); // CPU subtype
        if (reader.ReadUInt32() != 6) // MH_DYLIB
            return false;
        var count = reader.ReadUInt32();
        var commandBytes = reader.ReadUInt32();
        if (commandBytes > size - 32 || (ulong)count * 8 > commandBytes)
            return false;

        var position = offset + 32;
        var end = position + commandBytes;
        var hasSegment = false;
        var hasDylibId = false;
        for (uint index = 0; index < count; index++)
        {
            if (end - position < 8)
                return false;
            reader.BaseStream.Position = (long)position;
            var command = reader.ReadUInt32();
            var length = reader.ReadUInt32();
            if (length < 8 || length > end - position || length % 8 != 0)
                return false;
            hasSegment |= command == 0x19 && length >= 72; // LC_SEGMENT_64
            hasDylibId |= command == 0xd && length >= 24; // LC_ID_DYLIB
            position += length;
        }
        return position == end && hasSegment && hasDylibId;
    }

    private static uint ReadBigEndian32(BinaryReader reader)
    {
        return (uint)reader.ReadByte() << 24 | (uint)reader.ReadByte() << 16 |
            (uint)reader.ReadByte() << 8 | reader.ReadByte();
    }

    private static bool IsPe(BinaryReader reader, uint magic, bool arm64)
    {
        if ((magic & 0xffff) != 0x5a4d || reader.BaseStream.Length < 64)
            return false;
        reader.BaseStream.Position = 60;
        var offset = reader.ReadUInt32();
        if ((long)offset + 264 > reader.BaseStream.Length)
            return false;
        reader.BaseStream.Position = offset;
        if (reader.ReadUInt32() != 0x4550 || reader.ReadUInt16() != (arm64 ? 0xaa64 : 0x8664))
            return false;
        var count = reader.ReadUInt16();
        reader.BaseStream.Position = offset + 20L;
        var optionalSize = reader.ReadUInt16();
        var sections = offset + 24L + optionalSize;
        if (optionalSize < 240 || sections + 40L * count > reader.BaseStream.Length ||
            (reader.ReadUInt16() & 0x2000) == 0 || reader.ReadUInt16() != 0x20b)
            return false;
        reader.BaseStream.Position = offset + 248L;
        if (reader.ReadUInt32() != 0 || reader.ReadUInt32() != 0) // No managed CLR directory.
            return false;

        var hasCode = false;
        for (var index = 0; index < count; index++)
        {
            var section = sections + 40L * index;
            reader.BaseStream.Position = section + 16;
            var size = reader.ReadUInt32();
            var position = reader.ReadUInt32();
            if ((long)position + size > reader.BaseStream.Length)
                return false;
            reader.BaseStream.Position = section + 36;
            hasCode |= size > 0 && (reader.ReadUInt32() & 0x20000000) != 0;
        }
        return hasCode;
    }

    private bool Error(string message)
    {
        Log.LogError(message);
        return false;
    }
}
