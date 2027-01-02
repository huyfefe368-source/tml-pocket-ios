using System.Buffers.Binary;
using System.Reflection;
using System.Security.Cryptography;

namespace MobileLauncher.Ios;

// FNA normally expands a compressed XNB into a single managed byte array.
// Keep the original decoder and the original font pages, but feed the ordinary
// uncompressed XNB path from disk. No graphics object is created on the worker.
internal sealed class IosFontCache
{
    private static readonly string[] Names = ["Item_Stack", "Mouse_Text", "Death_Text", "Combat_Text", "Combat_Crit"];
    private readonly Dictionary<string, string> _paths = new(StringComparer.Ordinal);
    private readonly CancellationTokenSource _stop = new();
    private readonly Task _worker;
    private volatile string _progress = "Preparing fonts";
    internal string Progress => _progress;
    internal bool IsComplete => _worker.IsCompleted;
    internal Task Completion => _worker;
    internal void Cancel() => _stop.Cancel();

    internal IosFontCache(string content, string cache, Assembly fna)
    {
        _worker = Task.Run(() =>
        {
            foreach (string name in Names)
            {
                if (_stop.IsCancellationRequested) break;
                string source = Path.GetFullPath(Path.Combine(content, "Fonts", name + ".xnb"));
                try
                {
                    if (!File.Exists(source)) continue;
                    _progress = $"Preparing {name}";
                    string? path = Expand(source, Path.Combine(cache, "font-xnb-v1"), fna, name);
                    if (path != null) _paths[source] = path;
                }
                catch (OperationCanceledException) when (_stop.IsCancellationRequested) { break; }
                catch (Exception ex)
                {
                    // Keep the genuine source usable on low disk space or a different format.
                    Console.Error.WriteLine($"[iOS Fonts] {name}: using original XNB. {ex.GetBaseException().Message}");
                }
            }
        });
    }

    internal Stream Resolve(Stream original)
    {
        if (!_worker.IsCompletedSuccessfully || original is not FileStream file || !_paths.TryGetValue(file.Name, out string? path))
            return original;
        FileStream cached;
        try { cached = File.OpenRead(path); }
        catch (IOException) { return original; } // iOS can purge Caches at any time.
        file.Dispose();
        Console.WriteLine($"[iOS Fonts] Reading {Path.GetFileName(path)} from disk cache");
        return cached;
    }

    private string? Expand(string source, string root, Assembly fna, string name)
    {
        using var file = File.OpenRead(source);
        Span<byte> header = stackalloc byte[14];
        file.ReadExactly(header);
        if (!header[..3].SequenceEqual("XNB"u8) || header[4] is not (4 or 5) ||
            (header[5] & 0xC0) != 0x80) return null;
        int size = BinaryPrimitives.ReadInt32LittleEndian(header[10..]);
        if (size is <= 0 or > 256 * 1024 * 1024 || file.Length > 64 * 1024 * 1024 ||
            BinaryPrimitives.ReadInt32LittleEndian(header[6..]) != file.Length)
            throw new InvalidDataException("Unexpected XNB dimensions");

        file.Position = 0;
        string key = Convert.ToHexStringLower(SHA256.HashData(file));
        string target = Path.Combine(root, name + "-" + key + ".xnb");
        if (File.Exists(target) && new FileInfo(target).Length == size + 10)
        {
            Console.WriteLine($"[iOS Fonts] Cache hit: {name}");
            return target;
        }

        Directory.CreateDirectory(root);
        Console.WriteLine($"[iOS Fonts] Decoding {name}: {file.Length} -> {size} bytes");
        string temp = target + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var output = new FileStream(temp, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None, 65536))
            {
                header[5] &= 0x7f;
                BinaryPrimitives.WriteInt32LittleEndian(header[6..], size + 10);
                output.Write(header[..10]);
                file.Position = 14;
                byte[] compressed = new byte[checked((int)file.Length - 14)];
                file.ReadExactly(compressed);
                using var input = new MemoryStream(compressed, writable: false);
                var decoderType = fna.GetType("Microsoft.Xna.Framework.Content.LzxDecoder", true)!;
                const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic | BindingFlags.Public;
                object decoder = Activator.CreateInstance(decoderType, flags, null, [16], null)!;
                var decode = decoderType.GetMethod("Decompress", flags)!
                    .CreateDelegate<Func<Stream, int, Stream, int, int>>(decoder);
                int nextReport = 0;
                while (output.Position < size + 10)
                {
                    _stop.Token.ThrowIfCancellationRequested();
                    int block = ReadWord(input);
                    int frame = 32768;
                    if ((block >> 8) == 255)
                    {
                        frame = ((block & 255) << 8) | input.ReadByte();
                        block = ReadWord(input);
                    }
                    long end = input.Position + block;
                    long expected = output.Position + frame;
                    if (frame is <= 0 or > 32768 || block <= 0 || end > input.Length ||
                        expected > size + 10 || decode(input, block, output, frame) != 0 || output.Position != expected)
                        throw new InvalidDataException($"Invalid LZX block at {end}");
                    // The decoder can look ahead into the following frame header.
                    input.Position = end;
                    int percent = (int)((expected - 10) * 100 / size);
                    if (percent >= nextReport)
                    {
                        _progress = $"{name} · {percent}%";
                        nextReport = percent + 5;
                    }
                }
            }
            File.Move(temp, target, overwrite: true);
            Console.WriteLine($"[iOS Fonts] Ready: {name}");
            return target;
        }
        finally { File.Delete(temp); }
    }

    private static int ReadWord(Stream input)
    {
        int high = input.ReadByte(), low = input.ReadByte();
        if (low < 0) throw new EndOfStreamException();
        return (high << 8) | low;
    }
}
