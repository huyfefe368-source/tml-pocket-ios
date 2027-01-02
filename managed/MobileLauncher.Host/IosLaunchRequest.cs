namespace MobileLauncher.Host;

public static class IosLaunchRequest
{
    // Consume only the private header. Preserve both save-directory arguments.
    public static string[] Apply(string[] args)
    {
        if (args.Length < 5 || args[0] != "--ios-game-v1" ||
            !Path.IsPathFullyQualified(args[1]) || !Path.IsPathFullyQualified(args[2]))
            throw new InvalidDataException("Missing iOS launch paths. Select tModLoader and Terraria in Games.");

        var root = Path.GetDirectoryName(Path.TrimEndingDirectorySeparator(args[2]))
            ?? throw new InvalidDataException("Terraria Content has no parent directory.");
        Environment.SetEnvironmentVariable("TML_TMODLOADER_ASSEMBLY", args[1]);
        Environment.SetEnvironmentVariable("TML_ANDROID_CONTENT", args[2]);
        Environment.SetEnvironmentVariable("TML_ANDROID_TERRARIA_ROOT", root);
        Environment.SetEnvironmentVariable("TML_RENDER_RESOLUTION_PERCENT", args[3]);
        Environment.SetEnvironmentVariable("TML_FIXED_2400_1080", args[4]);
        return args[5..];
    }
}
