using System.Reflection;
using System.Security.Cryptography;
using MobileLauncher.Ios;
using Mono.Cecil;

internal sealed class FontCacheProbe : IServiceProvider
{
    public object? GetService(Type serviceType) => null;

    public static void Check(string root, string temp, string cache, Assembly fna)
    {
        using var logic = ModuleDefinition.ReadModule(Path.Combine(cache, "ReLogic.dll"));
        bool Calls(string type, string method, string hook) =>
            logic.GetType(type).Methods.Any(m => m.Name == method && m.HasBody &&
                m.Body.Instructions.Any(i => i.Operand is MethodReference r && r.Name == hook));
        if (!Calls("ReLogic.Content.ContentRejectionAssetReaderException", ".ctor", "OnReaderFailure") ||
            !Calls("ReLogic.Content.Sources.XnaDirectContentSource", "OpenStream", "ResolveFontStream") ||
            !Calls("ReLogic.Graphics.DynamicSpriteFontReader", "Read", "PumpFontPage"))
            throw new Exception("Missing ReLogic font hooks");

        // Test compression with an XNB from the pinned desktop release. No PC fonts are shipped.
        string fonts = Directory.CreateDirectory(Path.Combine(temp, "Fonts")).FullName;
        string original = Path.Combine(root, "Content", "Images", "Background_284.xnb");
        string file = Path.Combine(fonts, "Item_Stack.xnb");
        File.Copy(original, file);
        string broken = Path.Combine(fonts, "Mouse_Text.xnb");
        File.WriteAllBytes(broken, File.ReadAllBytes(original)[..24]);
        var worker = new IosFontCache(temp, temp, fna);
        worker.Completion.GetAwaiter().GetResult();
        using var src = File.OpenRead(file);
        using var expanded = worker.Resolve(src);
        if (ReferenceEquals(src, expanded) || expanded.Length <= new FileInfo(file).Length)
            throw new Exception("No expanded font stream");

        var content = fna.GetType("Microsoft.Xna.Framework.Content.ContentManager", true)!;
        using var manager = (IDisposable)Activator.CreateInstance(content, new FontCacheProbe())!;
        var open = content.GetMethod("GetContentReaderFromXnb", BindingFlags.NonPublic | BindingFlags.Instance)!;
        byte[] ReadPayload(Stream stream)
        {
            using var reader = new BinaryReader(stream);
            stream.Position = 4;
            using var xnb = (BinaryReader)open.Invoke(manager, ["probe", stream, reader, 'w', null])!;
            return SHA256.HashData(xnb.BaseStream);
        }
        byte[] expected = ReadPayload(File.OpenRead(original));
        if (!expected.SequenceEqual(ReadPayload(expanded)))
            throw new Exception("FNA cache changed the XNB payload");
        var warm = new IosFontCache(temp, temp, fna);
        warm.Completion.GetAwaiter().GetResult();
        using var hit = warm.Resolve(File.OpenRead(file));
        using var truncated = File.OpenRead(broken);
        using var other = File.OpenRead(original);
        if (hit.Length <= other.Length || warm.Resolve(truncated) != truncated || warm.Resolve(other) != other)
            throw new Exception("Cache reuse or non-font fallback failed");
        var context = System.Runtime.Loader.AssemblyLoadContext.GetLoadContext(fna)!;
        var patched = context.LoadFromAssemblyPath(Path.Combine(cache, "ReLogic.dll"));
        var sourceType = patched.GetType("ReLogic.Content.Sources.XnaDirectContentSource", true)!;
        var source = Activator.CreateInstance(sourceType, new object[] { new string[] { temp } })!;
        var field = typeof(IosNoJitBridge).GetField("_fonts", BindingFlags.Static | BindingFlags.NonPublic)!;
        field.SetValue(null, warm);
        try
        {
            using var routed = (Stream)sourceType.GetMethod("OpenStream")!.Invoke(source, ["Fonts/Item_Stack.xnb"])!;
            if (routed is not FileStream cached || cached.Name == file ||
                !expected.SequenceEqual(ReadPayload(routed)))
                throw new Exception("Patched ReLogic did not use cached XNB");
        }
        finally { field.SetValue(null, null); }
        Console.WriteLine("PASS patched ReLogic XnaDirectContentSource routed cached XNB");
        Console.WriteLine("PASS FNA compressed vs cached XNB payload, warm reuse, truncated and unrelated file fallback");
    }
}
