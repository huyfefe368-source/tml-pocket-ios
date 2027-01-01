using System.Buffers.Binary;
using System.Security.Cryptography;

namespace MobileLauncher.Host;

public static class IosGamePreflight
{
    // The Cecil rewrites and mobile adapters are only tested against this release.
    public static void ValidateRelease(string assemblyPath)
    {
        string root = Path.GetDirectoryName(Path.GetFullPath(assemblyPath))!;
        Verify(assemblyPath, "bf2ca4d53512d064fae664170a0d21ecc5e2ed51b5e917d871ec78cc449263e9");
        Verify(Path.Combine(root, "Libraries", "FNA", "1.0.0", "FNA.dll"),
            "f2eb9e915a8f8a4d4e8bcc4a8a00ace75f9c5f6895c3c46c0deff2174ec433fa");

        static void Verify(string path, string expected)
        {
            if (File.Exists(path))
            {
                using var file = File.OpenRead(path);
                if (Convert.ToHexStringLower(SHA256.HashData(file)) == expected) return;
            }
            throw new InvalidDataException($"Missing or unsupported {Path.GetFileName(path)}. Import official tModLoader v2026.09.3.1.");
        }
    }

    public static void ValidateContent(string content)
    {
        // Match upstream InstallVerifier's GOG fingerprints, never classify Steam as GOG.
        // MD5 here identifies a known desktop build, not an account or a signature.
        string exe = Path.Combine(Path.GetDirectoryName(Path.TrimEndingDirectorySeparator(content))!, "Terraria.exe");
        if (!File.Exists(exe)) throw new InvalidDataException("Import the GOG Terraria.exe alongside Content/.");
        using var stream = File.OpenRead(exe);
        if (Convert.ToHexStringLower(MD5.HashData(stream)) is not (
            "efccd835e6b54697e05e8a4b72d935cd" or "da2b740b4c6031df3a8b1f68b40cb82b" or
            "9db40ef7cd4b37794cfe29e8866bb6b4" or "56d1bee030a5cc5a365574eaa0a79030" or
            "a2182f5036c7925ea68b3f04e0bb77a3" or "ed920c5c5bcb4631afeb2061c0529d9b"))
            throw new InvalidDataException("Unknown GOG Terraria executable. Steam verification is unavailable on iOS.");
        ValidateImages(content);
    }

    public static void ValidateImages(string content)
    {
        Span<byte> header = stackalloc byte[10];
        foreach (string asset in new[] { "Item_1.xnb", "Tiles_0.xnb", "SplashScreens/Splash_1.xnb" })
        {
            string path = Path.Combine(content, "Images", asset);
            if (!File.Exists(path)) throw new InvalidDataException($"Missing Content/Images/{asset}");
            using var file = File.OpenRead(path);
            if (file.Length <= header.Length || file.ReadAtLeast(header, header.Length, false) != header.Length ||
                !header[..3].SequenceEqual("XNB"u8) || header[4] is not (4 or 5) ||
                BinaryPrimitives.ReadUInt32LittleEndian(header[6..]) != file.Length)
                throw new InvalidDataException($"Invalid or truncated Content/Images/{asset}");
        }
    }
}
