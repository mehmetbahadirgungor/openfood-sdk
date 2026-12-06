namespace OpenFood;

internal static class PackagedProviderLibrary
{
    internal static string Resolve(string libraryName)
    {
        ArgumentNullException.ThrowIfNull(libraryName);
        if (libraryName.Length == 0 || libraryName.Any(c => !(c is >= 'a' and <= 'z' or >= '0' and <= '9' or '_')))
            throw new OpenFoodException(ErrorCode.InvalidRequest);

        var filename = OperatingSystem.IsWindows() ? $"{libraryName}.dll"
            : OperatingSystem.IsMacOS() ? $"lib{libraryName}.dylib" : $"lib{libraryName}.so";
        var runtimeDirectories = (AppContext.GetData("NATIVE_DLL_SEARCH_DIRECTORIES") as string ?? string.Empty)
            .Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries);
        foreach (var directory in runtimeDirectories.Prepend(AppContext.BaseDirectory))
        {
            if (!Path.IsPathFullyQualified(directory)) continue;
            var path = Path.Combine(directory, filename);
            if (File.Exists(path)) return path;
        }
        throw new OpenFoodException(ErrorCode.ProviderUnavailable);
    }
}
