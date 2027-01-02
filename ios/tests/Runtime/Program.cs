using MobileLauncher.Bootstrap.Platform;
using MobileLauncher.Host;
using System.Runtime.InteropServices;
using System.Runtime.Loader;
using MobileLauncher.Ios;
using Mono.Cecil;

if (args is ["--warm"])
{
    Environment.SetEnvironmentVariable("TML_TMODLOADER_ASSEMBLY", "stale");
    Environment.SetEnvironmentVariable("TML_ANDROID_CONTENT", null);
    return;
}
if (args is ["--ios-game-v1", ..])
{
    if (Environment.GetEnvironmentVariable("TML_TMODLOADER_ASSEMBLY") != "stale")
        throw new Exception("Expected warmed managed environment");
    var forwarded = IosLaunchRequest.Apply(args);
    if (forwarded is not ["-savedirectory", "/Save Dir", "-tmlsavedirectory", "/Save Dir/Mods", _] ||
        Environment.GetEnvironmentVariable("TML_TMODLOADER_ASSEMBLY") != args[1] ||
        Environment.GetEnvironmentVariable("TML_ANDROID_CONTENT") != "/Game Files/Thế giới/Content" ||
        Environment.GetEnvironmentVariable("TML_ANDROID_TERRARIA_ROOT") != "/Game Files/Thế giới" ||
        Environment.GetEnvironmentVariable("TML_RENDER_RESOLUTION_PERCENT") != "65")
        throw new Exception("Game paths or arguments lost on warm launch");
    args = [args[1], forwarded[^1]];
    Console.WriteLine("PASS warm CoreCLR launch, Unicode paths, render scale and save arguments");
}

Console.WriteLine($"Hello from {RuntimeInformation.FrameworkDescription} {RuntimeInformation.ProcessArchitecture}");
if (GetPid() != Environment.ProcessId) throw new Exception("Native process ID mismatch");
Console.WriteLine("PASS libc P/Invoke");
foreach (var (w, h) in new[] { (2688, 1242), (2732, 2048), (1194, 834), (1280, 720) })
{
    foreach (int percent in new[] { 65, 80, 100 })
    {
        var (x, y) = AndroidDisplayResolution.ScaleIos(w, h, percent, 800, 720);
        if ((x | y) % 2 != 0 || x > w || y > h || y < 720 ||
            Math.Abs(x - y * ((double)w / h)) > 4 || (percent == 100 && (x, y) != (w, h)))
            throw new Exception($"Invalid render size {x}x{y} for {w}x{h} at {percent}%");
    }
}
if (AndroidDisplayResolution.ScaleIos(2688, 1242, 65, 800, 720) != (1748, 808))
    throw new Exception("Unexpected iPhone 11 Pro Max render size");
Console.WriteLine("PASS iOS render sizes at 65%, 80% and native scale");
IosSelfTest.VerifyDynamicCode();
IosSelfTest.VerifyManagedHookSlot();
IosSelfTest.VerifyNativeHooks();
Console.WriteLine("PASS DynamicMethod, managed chain, MonoMod detour + IL edit + restoration");

var source = Path.GetFullPath(args[0]);
var temp = Directory.CreateTempSubdirectory();
try
{
    IosGamePreflight.ValidateRelease(source);
    ResolverProbe.Check(Path.GetDirectoryName(source)!, temp.FullName);
    string content = Directory.CreateDirectory(Path.Combine(temp.FullName, "Content")).FullName;
    string images = Path.Combine(content, "Images");
    Directory.CreateDirectory(Path.Combine(images, "SplashScreens"));
    void Reject(Action action)
    {
        try { action(); }
        catch (InvalidDataException) { return; }
        throw new Exception("Invalid input accepted");
    }
    Reject(() => IosGamePreflight.ValidateImages(content));
    foreach (string name in new[] { "Item_1", "Tiles_0", "SplashScreens/Splash_1" })
        File.WriteAllBytes(Path.Combine(images, name + ".xnb"), [88, 78, 66, 119, 5, 0, 11, 0, 0, 0, 0]);
    IosGamePreflight.ValidateImages(content);
    File.AppendAllText(Path.Combine(images, "Tiles_0.xnb"), "extra");
    Reject(() => IosGamePreflight.ValidateImages(content));
    Reject(() => IosGamePreflight.ValidateContent(content));
    string unknown = Path.Combine(temp.FullName, "Terraria.exe");
    File.WriteAllText(unknown, "unknown");
    Reject(() => IosGamePreflight.ValidateRelease(unknown));
    Reject(() => IosGamePreflight.ValidateContent(content));
    Console.WriteLine("PASS release hash, XNB preflight and invalid install rejection");
    var alc = new AssemblyLoadContext("release-metadata", isCollectible: true);
    var tml = alc.LoadFromAssemblyPath(source);
    Console.WriteLine($"Loaded {tml.GetName()} entry={tml.EntryPoint?.Name}");
    ResolverProbe.CheckEntry(tml);
    if (tml.EntryPoint == null) throw new Exception("Missing tML entry point");
    alc.Unload();
    var cold = IosNoJitPatcher.PrepareCachedAssemblies(source, temp.FullName, AppContext.BaseDirectory);
    var warm = IosNoJitPatcher.PrepareCachedAssemblies(source, temp.FullName, AppContext.BaseDirectory);
    if (cold.CacheHit || cold.AppliedPatches == 0 || !warm.CacheHit || warm.PatchedTmlPath != cold.PatchedTmlPath)
        throw new Exception("Unexpected cache state");
    using (var patchedMetadata = AssemblyDefinition.ReadAssembly(cold.PatchedTmlPath))
    {
        var update = patchedMetadata.MainModule.GetType("Terraria.Main").Methods.Single(m => m.Name == "Update" && m.Parameters.Count == 1);
        var calls = update.Body.Instructions.Where(i => i.Operand is Mono.Cecil.MethodReference)
            .Select(i => ((Mono.Cecil.MethodReference)i.Operand).Name).ToArray();
        if (!calls.Contains("OnGameUpdateException") || !calls.Contains("OnGameUpdateSucceeded"))
            throw new Exception("Missing game update failure instrumentation");
        var tick = patchedMetadata.MainModule.GetType("Terraria.Main").Methods.Single(m => m.Name == "TickLoadProcess");
        var tickCalls = tick.Body.Instructions.Where(i => i.Operand is Mono.Cecil.MethodReference)
            .Select(i => ((Mono.Cecil.MethodReference)i.Operand).Name).ToArray();
        if (!tickCalls.Contains("OnDeferredLoadBeginning") || !tickCalls.Contains("OnDeferredLoadStep"))
            throw new Exception("Missing deferred load instrumentation");
        var handler = update.Body.ExceptionHandlers.Single(h => h.CatchType?.FullName == "System.Exception");
        if (handler.HandlerStart.OpCode != Mono.Cecil.Cil.OpCodes.Dup || handler.TryEnd != handler.HandlerStart)
            throw new Exception("Invalid update catch instrumentation boundary");
    }
    IosNoJitBridge.OnGameUpdateException(new InvalidOperationException("fixture update failure"));
    IosNoJitBridge.OnGameUpdateException(new InvalidOperationException("fixture update failure"));
    try
    {
        IosNoJitBridge.OnGameUpdateException(new InvalidOperationException("fixture update failure"));
        throw new Exception("Persistent startup failure did not escape");
    }
    catch (InvalidOperationException ex) when (ex.Message == "fixture update failure") { }
    IosNoJitBridge.OnDeferredLoadBeginning();
    IosNoJitBridge.OnDeferredLoadStep(true);
    IosNoJitBridge.OnDeferredLoadStep(false);
    IosNoJitBridge.OnGameUpdateSucceeded();
    IosNoJitBridge.OnGameUpdateException(new InvalidOperationException("fixture transient failure"));
    Console.WriteLine("PASS startup update exception reporting and escape, post-start recovery");
    using (var prepared = ModuleDefinition.ReadModule(cold.PatchedTmlPath))
    {
        var fonts = prepared.GetType("Terraria.Initializers.AssetInitializer").Methods.Single(m => m.Name == "LoadFonts");
        var tick = prepared.GetType("Terraria.Main").Methods.Single(m => m.Name == "TickLoadProcess");
        if (tick.Body.Instructions[0].Operand is not MethodReference wait || wait.Name != "WaitingForFonts" ||
            fonts.Body.Instructions.Count(i => i.Operand is MethodReference m && m.Name == "BeginFont") != 5 ||
            fonts.Body.Instructions.Count(i => i.Operand is MethodReference m && m.Name == "EndFont") != 5)
            throw new Exception("Missing font preparation guard or per-font probes");
        var asset = prepared.GetType("Terraria.Initializers.AssetInitializer").Methods.Single(m => m.Name == "LoadAsset");
        if (asset.Body.Instructions[0].Operand is not MethodReference pump ||
            pump.Name != nameof(IosNoJitBridge.OnStartupAssetRequest))
            throw new Exception("Missing UI yield between asset requests");
        var stages = prepared.Types.SelectMany(t => t.Methods)
            .Where(m => m.HasBody)
            .SelectMany(m => m.Body.Instructions.Where(i =>
                i.Operand is MethodReference r && r.Name == nameof(IosNoJitBridge.OnLaunchStage))
                .Select(i => (m.Name, Bit: (int)i.Previous.Previous.Operand))).ToHashSet();
        if (!stages.SetEquals(new (string, int)[] {
            ("Update", 1), ("Draw", 2), ("DrawSplash", 4), ("LoadFonts", 8),
            ("LoadTextures", 16), ("LoadSounds", 32), ("LoadMusic_InSteps", 64),
            ("PostContentLoadInitialize", 128), ("DrawMenu", 256), ("Load", 512), ("Draw", 1024)
        })) throw new Exception("Missing launch probes: " + string.Join(", ", stages));
        Console.WriteLine("PASS iOS startup, deferred assets, splash, mod and menu probes");
    }
    var patched = new AssemblyLoadContext("prepared-hook", isCollectible: true);
    var libraries = Path.Combine(Path.GetDirectoryName(source)!, "Libraries");
    patched.Resolving += (context, name) =>
    {
        string? file = Directory.EnumerateFiles(libraries, name.Name + ".dll", SearchOption.AllDirectories).FirstOrDefault();
        return file == null ? null : context.LoadFromAssemblyPath(file);
    };
    FontCacheProbe.Check(Path.GetDirectoryName(source)!, temp.FullName, cold.CacheDirectory,
        patched.LoadFromAssemblyPath(Path.Combine(libraries, "FNA", "1.0.0", "FNA.dll")));
    var game = patched.LoadFromAssemblyPath(cold.PatchedTmlPath);
    System.Runtime.CompilerServices.RuntimeHelpers.RunModuleConstructor(game.ManifestModule.ModuleHandle);
    var player = game.GetType("Terraria.Player", true)!;
    var item = game.GetType("Terraria.Item", true)!;
    var target = player.GetMethod("GetManaCost", [item])!;
    typeof(HookFixture).GetMethod("Check")!.MakeGenericMethod(player, item).Invoke(null, [target]);
    // Only run the local fixture just compiled from this repository, never user mods.
    if (args.Length == 2)
    {
        var fileType = game.GetType("Terraria.ModLoader.Core.TmodFile", true)!;
        const System.Reflection.BindingFlags flags = System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance;
        var package = fileType.GetConstructor(flags, null, [typeof(string), typeof(string), typeof(Version)], null)!
            .Invoke([args[1], null, null]);
        using var opened = (IDisposable)fileType.GetMethod("Open")!.Invoke(package, null)!;
        if (!(bool)fileType.GetMethod("VerifyHash", flags)!.Invoke(package, null)! ||
            (string?)fileType.GetProperty("Name")!.GetValue(package) != "PocketProbe")
            throw new Exception("Invalid fixture package");
        var bytes = (byte[])fileType.GetMethod("GetBytes", [typeof(string)])!.Invoke(package, ["PocketProbe.dll"])!;
        using var stream = new MemoryStream(bytes);
        var mod = patched.LoadFromStream(stream);
        var probeType = mod.GetType("PocketProbe.PocketProbe", true)!;
        Console.WriteLine($"PASS tML TmodFile hash, embedded mod assembly {mod.GetName().Name}");
        var instance = Activator.CreateInstance(probeType);
        probeType.GetMethod("Load")!.Invoke(instance, null);
        if (ManagedHookSlot.For(IosNoJitPatcher.ManaCostTarget).Current == null)
            throw new Exception("PocketProbe.Load failed to attach its hook");
        Console.WriteLine("PASS PocketProbe.Load registered the PC mod hook");
    }
    ManagedHookSlot.ResetAll();
    patched.Unload();
    foreach (var file in new[] { "tModLoader.dll", "ReLogic.dll", "MonoMod.RuntimeDetour.dll" })
    {
        using var assembly = AssemblyDefinition.ReadAssembly(Path.Combine(cold.CacheDirectory, file));
        Console.WriteLine($"PASS cached {assembly.Name.Name} {assembly.Name.Version}");
    }
}
finally
{
    temp.Delete(true);
}

[DllImport("libc", EntryPoint = "getpid")]
static extern int GetPid();

public static class HookFixture
{
    public static void Check<TPlayer, TItem>(System.Reflection.MethodInfo target)
    {
        const string key = IosNoJitPatcher.ManaCostTarget;
        if (!ManagedHookSlot.IsPrepared(key)) throw new Exception("Mana hook was not registered");
        // Test the generated delegate without constructing a world or calling the original on null.
        Func<Func<TPlayer, TItem, int>, TPlayer, TItem, int> hook = (_, _, _) => 37;
        typeof(TPlayer).Assembly.GetType("Terraria.ModLoader.MonoModHooks", true)!
            .GetMethod("Add", [typeof(System.Reflection.MethodBase), typeof(Delegate)])!.Invoke(null, [target, hook]);
        var chain = (Func<TPlayer, TItem, int>)ManagedHookSlot.For(key).Current!;
        if (chain(default!, default!) != 37) throw new Exception("Generated hook was not called");
        ManagedHookSlot.Remove(key, hook);
        if (ManagedHookSlot.For(key).Current != null) throw new Exception("Hook is still active");
        Console.WriteLine("PASS cached Player.GetManaCost binder, invoke and remove");
    }
}
