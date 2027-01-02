using System.Reflection;
using MobileLauncher.Bootstrap.Runtime;
using Mono.Cecil;

internal static class ResolverProbe
{
    public static void Check(string game, string temp)
    {
        string? saved = Environment.GetEnvironmentVariable("TML_IOS");
        int loaded = 0;
        void OnLoad(object? _, AssemblyLoadEventArgs e)
        {
            if (e.LoadedAssembly.GetName().Name is "FNA" or "ReLogic" or "Steamworks.NET") loaded++;
        }
        Environment.SetEnvironmentVariable("TML_IOS", "1");
        AppDomain.CurrentDomain.AssemblyLoad += OnLoad;
        try
        {
            using var resolver = new GameAssemblyResolver(game);
            string Find(string name) => resolver.FindAssemblyPath(new AssemblyName(name))
                ?? throw new Exception($"No path for {name}");
            long before = GC.GetAllocatedBytesForCurrentThread();
            foreach (string name in new[] { "FNA", "ReLogic", "Steamworks.NET", "System.Windows.Extensions" })
            {
                string path = Find(name);
                if (path.Contains("/runtimes/win") || path.Contains("/runtimes/linux"))
                    throw new Exception($"Wrong platform for {name}");
            }
            if (loaded != 0) throw new Exception("Indexing executed assembly loads");
            Console.WriteLine($"PASS release lookup without FNA/ReLogic/Steamworks loads, allocated {GC.GetAllocatedBytesForCurrentThread() - before} bytes on this thread");

            string root = Path.Combine(temp, "resolver");
            string Create(string folder, int major, bool reference = false)
            {
                var dir = Directory.CreateDirectory(Path.Combine(root, folder));
                var file = Path.Combine(dir.FullName, "Fixture.dll");
                using var a = AssemblyDefinition.CreateAssembly(
                    new AssemblyNameDefinition("Fixture", new Version(major, 0, 0, 0)), "Fixture", ModuleKind.Dll);
                if (reference)
                {
                    var ctor = typeof(System.Runtime.CompilerServices.ReferenceAssemblyAttribute).GetConstructor(Type.EmptyTypes)!;
                    a.CustomAttributes.Add(new CustomAttribute(a.MainModule.ImportReference(ctor)));
                }
                a.Write(file);
                return file;
            }
            string preferred = Create("cache", 1);
            Create("Libraries/a", 2, reference: true);
            Create("Libraries/ref", 2);
            Create("Libraries/runtimes/win", 2);
            string exact = Create("Libraries/z", 2);
            string broken = Create("Libraries/b", 2);
            File.WriteAllText(broken, "invalid image");
            using var fixture = new GameAssemblyResolver(root, overrideDirectory: Path.GetDirectoryName(preferred));
            string? Lookup(int major) => fixture.FindAssemblyPath(new AssemblyName("Fixture") { Version = new Version(major, 0, 0, 0) });
            if (Lookup(1) != preferred || Lookup(2) != exact || Lookup(3) != preferred)
                throw new Exception("Override, exact match or version fallback failed");
            Console.WriteLine("PASS cache priority, exact version, fallback, malformed and reference DLL filtering");
        }
        finally
        {
            AppDomain.CurrentDomain.AssemblyLoad -= OnLoad;
            Environment.SetEnvironmentVariable("TML_IOS", saved);
        }
    }

    public static void CheckEntry(Assembly game)
    {
        var previous = Assembly.GetEntryAssembly();
        using (new TmlLoaderEntrypoint.GameEntryScope(game))
            if (Assembly.GetEntryAssembly() != game) throw new Exception("Wrong game entry assembly");
        if (Assembly.GetEntryAssembly() != previous) throw new Exception("Host entry assembly was not restored");
        Console.WriteLine("PASS entry assembly switched to tModLoader and restored");
    }
}
