using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using MonoMod.RuntimeDetour;
using MonoMod.Cil;
using System.Reflection.Emit;

[assembly: InternalsVisibleTo("Runtime")]

namespace MobileLauncher.Ios;

/// <summary>
/// Vertical-slice self-test invoked from the iOS PoC UI to verify CoreCLR, JIT,
/// C bridge, MonoMod ARM64 detouring, SDL3/SDL2-compat, and FNA3D Metal on real hardware
/// before importing game files.
/// </summary>
public static class IosSelfTest
{
    public static int Run()
    {
        int failures = 0;
        Console.WriteLine("=== tML Pocket iOS Vertical-Slice Self-Test ===");

        // 1. Runtime & JIT
        bool jit = NativeIosMonoMod.IsJitEnabled() != 0;
        bool noJit = IosPlatformSetup.IsInterpreterMode();
        Console.WriteLine(
            $"[INFO] Framework={RuntimeInformation.FrameworkDescription} " +
            $"OS={RuntimeInformation.OSDescription} " +
            $"Arch={RuntimeInformation.ProcessArchitecture} " +
            $"CS_DEBUGGED={(jit ? "set" : "unset")} " +
            $"InterpMode={Environment.GetEnvironmentVariable("DOTNET_InterpMode") ?? "<default>"} " +
            $"NoJitMode={(noJit ? "ON" : "OFF")}");

        // 2. Native C Bridge
        try
        {
            Console.WriteLine("[Self-Test] Reading display size");
            long packed = BridgeGetDisplaySize();
            int w = (int)(packed >> 32);
            int h = (int)(packed & uint.MaxValue);
            Console.WriteLine($"[Self-Test] Display {w}x{h}, reading thermal state and footprint");
            int thermal = BridgeGetThermalPressure();
            int pssKiB = BridgeRecentProcessPssKiB();
            Console.WriteLine($"[PASS] Native bridge: display={w}x{h}, thermal={thermal}, footprint={pssKiB / 1024} MiB");
        }
        catch (Exception ex)
        {
            failures++;
            Console.Error.WriteLine($"[FAIL] Native bridge: {ex}");
        }

        try
        {
            var dir = Directory.CreateTempSubdirectory("tml-probe-");
            try
            {
                string path = Path.Combine(dir.FullName, "probe");
                File.WriteAllText(path, "hello");
                if (File.ReadAllText(path) != "hello") throw new IOException("File round trip failed");
            }
            finally { dir.Delete(true); }
            Console.WriteLine("[PASS] Cache write/read/delete");
            if (!noJit)
            {
                Console.WriteLine("[Self-Test] Checking managed native compilation and dynamic execution");
                if (!RuntimeFeature.IsDynamicCodeCompiled)
                    throw new PlatformNotSupportedException("Runtime lacks managed native compilation");
                VerifyDynamicCode();
                Console.WriteLine("[PASS] RyuJIT mode, DynamicMethod returned 42");
            }
            else Console.WriteLine("[SKIP] DynamicMethod in interpreter mode");
        }
        catch (Exception ex)
        {
            failures++;
            Console.Error.WriteLine($"[FAIL] Runtime probe: {ex}");
        }

        // 3. Managed hook chain
        try
        {
            VerifyManagedHookSlot();
            Console.WriteLine("[PASS] ManagedHookSlot (No-JIT): baseline=21 -> hooked=121 -> chained=131 -> removed=121 -> cleared=21");
        }
        catch (Exception ex)
        {
            failures++;
            Console.Error.WriteLine($"[FAIL] ManagedHookSlot (No-JIT): {ex}");
        }

        // 4. MonoMod ARM64 Detouring via IosSystem (native MonoMod mode only)
        if (IosPlatformSetup.UseCecilPatcher())
        {
            Console.WriteLine(
                $"[SKIP] MonoMod detour and ILHook (Cecil pre-patcher active; DOTNET_InterpMode={Environment.GetEnvironmentVariable("DOTNET_InterpMode") ?? "0"})");
        }
        else
        {
            try
            {
                VerifyNativeHooks();
                Console.WriteLine("[PASS] MonoMod ILHook and detour: baseline=21 -> hooked=121 -> restored=21");
            }
            catch (Exception ex)
            {
                failures++;
                Console.Error.WriteLine($"[FAIL] MonoMod IosSystem hook: {ex}");
            }
        }

        // 4. SDL3 + SDL2-compat probe
        bool sdlInitialized = false;
        try
        {
            Console.WriteLine("[Self-Test] Starting SDL video and audio");
            SdlSetMainReady();
            int rc = SdlInit(0x00000020u | 0x00000010u); // SDL_INIT_VIDEO | SDL_INIT_AUDIO
            if (rc != 0)
            {
                string err = Marshal.PtrToStringUTF8(SdlGetError()) ?? "unknown";
                throw new InvalidOperationException($"SDL_Init failed ({rc}): {err}");
            }

            sdlInitialized = true;
            string video = Marshal.PtrToStringUTF8(SdlGetCurrentVideoDriver()) ?? "<null>";
            string audio = Marshal.PtrToStringUTF8(SdlGetCurrentAudioDriver()) ?? "<null>";
            Console.WriteLine($"[PASS] SDL2-compat/SDL3 init: video={video}, audio={audio}");
        }
        catch (Exception ex)
        {
            failures++;
            Console.Error.WriteLine($"[FAIL] SDL2-compat/SDL3 init: {ex}");
        }

        // 5. FNA3D Metal library & driver probe
        IntPtr win = IntPtr.Zero;
        IntPtr dev = IntPtr.Zero;
        try
        {
            if (!sdlInitialized) throw new InvalidOperationException("SDL unavailable");
            uint linked = Fna3dLinkedVersion();
            uint major = linked / 10000;
            uint minor = (linked % 10000) / 100;
            uint patch = linked % 100;
            uint attrs = Fna3dPrepareWindowAttributes();
            Console.WriteLine($"[PASS] FNA3D loaded: version={major}.{minor}.{patch}, windowAttrs=0x{attrs:X}");

            win = SdlCreateWindow("tMLPocketSelfTest", 0, 0, 640, 360, attrs | 0x00000008u); // SDL_WINDOW_HIDDEN
            if (win != IntPtr.Zero)
            {
                var pp = new Fna3dPresentationParameters
                {
                    BackBufferWidth = 640,
                    BackBufferHeight = 360,
                    BackBufferFormat = 0, // Color
                    MultiSampleCount = 0,
                    DeviceWindowHandle = win,
                    IsFullScreen = 1,
                    DepthStencilFormat = 2, // Depth24Stencil8
                    PresentationInterval = 1,
                    DisplayOrientation = 0,
                    RenderTargetUsage = 0
                };
                dev = Fna3dCreateDevice(ref pp, 0);
                if (dev == IntPtr.Zero)
                {
                    string sdlErr = Marshal.PtrToStringUTF8(SdlGetError()) ?? "none";
                    throw new InvalidOperationException($"FNA3D_CreateDevice returned null (Metal/SDL_GPU init failed; SDL_GetError={sdlErr})");
                }

                Fna3dGetDrawableSize(win, out int dw, out int dh);
                Fna3dGetBackbufferSize(dev, out int bw, out int bh);
                Console.WriteLine($"[iOS Render] SDL drawable {dw}x{dh}, FNA3D backbuffer {bw}x{bh}");
                if (bw != 640 || bh != 360)
                    throw new InvalidOperationException($"Expected 640x360 test backbuffer, got {bw}x{bh}");
                if (dw <= 0 || dh <= 0)
                    Console.WriteLine("[WARN] Hidden window has no drawable yet. Testing offscreen readback only.");

                VerifyClear(dev, 1, 0, 0);
                VerifyClear(dev, 0, 1, 1);
                Console.WriteLine("[PASS] FNA3D SDL_GPU clear/readback: red then cyan");
            }
            else
            {
                string err = Marshal.PtrToStringUTF8(SdlGetError()) ?? "unknown";
                throw new InvalidOperationException($"SDL_CreateWindow failed: {err}");
            }
        }
        catch (Exception ex)
        {
            failures++;
            Console.Error.WriteLine($"[FAIL] FNA3D Metal probe: {ex}");
        }
        finally
        {
            if (dev != IntPtr.Zero) Fna3dDestroyDevice(dev);
            if (win != IntPtr.Zero) SdlDestroyWindow(win);
            if (sdlInitialized)
            {
                // Leave SDL cleanly shut down so a subsequent tModLoader launch initializes fresh.
                SdlQuit();
            }
        }

        // 6. FAudio library load probe
        try
        {
            uint faudioVer = FAudioLinkedVersion();
            Console.WriteLine($"[PASS] FAudio loaded: version={faudioVer}");
        }
        catch (Exception ex)
        {
            failures++;
            Console.Error.WriteLine($"[FAIL] FAudio probe: {ex}");
        }

        Console.WriteLine(failures == 0
            ? "=== SELF-TEST PASSED (0 failures) ==="
            : $"=== SELF-TEST FINISHED ({failures} failure(s)) ===");
        return failures == 0 ? 0 : 1;
    }

    private static unsafe void VerifyClear(IntPtr device, byte r, byte g, byte b)
    {
        // 64 RGBA8 pixels give a 256-byte transfer row even on Metal.
        float* color = stackalloc float[] { r, g, b, 1 };
        byte* pixels = stackalloc byte[256];
        new Span<byte>(pixels, 256).Fill(0x7f);
        Fna3dClear(device, 1, color, 1, 0);
        Fna3dReadBackbuffer(device, 0, 0, 64, 1, pixels, 256);
        for (int i = 0; i < 256; i += 4)
        {
            if (pixels[i] != r * 255 || pixels[i+1] != g * 255 || pixels[i+2] != b * 255 || pixels[i+3] != 255)
                throw new InvalidOperationException($"Unexpected RGBA at {i/4}: {pixels[i]},{pixels[i+1]},{pixels[i+2]},{pixels[i+3]}");
        }
    }

    [DllImport("FNA3D", EntryPoint = "FNA3D_Clear", CallingConvention = CallingConvention.Cdecl)]
    private static extern unsafe void Fna3dClear(IntPtr device, int flags, float* color, float depth, int stencil);

    [DllImport("FNA3D", EntryPoint = "FNA3D_ReadBackbuffer", CallingConvention = CallingConvention.Cdecl)]
    private static extern unsafe void Fna3dReadBackbuffer(IntPtr device, int x, int y, int w, int h, byte* data, int length);

    internal static void VerifyDynamicCode()
    {
        var method = new DynamicMethod("AddOne", typeof(int), new[] { typeof(int) });
        var il = method.GetILGenerator();
        il.Emit(OpCodes.Ldarg_0);
        il.Emit(OpCodes.Ldc_I4_1);
        il.Emit(OpCodes.Add);
        il.Emit(OpCodes.Ret);
        if (method.CreateDelegate<Func<int, int>>()(41) != 42)
            throw new InvalidOperationException("DynamicMethod returned an incorrect result");
    }

    internal static void VerifyNativeHooks() => JitHookProbe.Verify();

    // Isolated in a nested type so No-JIT self-tests never resolve MonoMod.RuntimeDetour
    // in the shared CoreCLR AppDomain before a subsequent game launch loads the patched copy.
    private static class JitHookProbe
    {
        [MethodImpl(MethodImplOptions.NoInlining)]
        internal static void Verify()
        {
            int before = TargetMethod(20);
            if (before != 21)
            {
                throw new InvalidOperationException($"Unexpected baseline return {before}");
            }

            var targetInfo = typeof(IosSelfTest).GetMethod(
                nameof(TargetMethod),
                System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Static)!;

            using (new Hook(targetInfo, (Func<Func<int, int>, int, int>)((orig, x) => orig(x) + 100)))
            {
                int hooked = TargetMethod(20);
                if (hooked != 121)
                {
                    throw new InvalidOperationException($"Hook returned {hooked}, expected 121");
                }
            }

            if (TargetMethod(20) != 21) throw new InvalidOperationException("Detour not removed");
            using (new ILHook(targetInfo, il =>
            {
                var cursor = new ILCursor(il);
                cursor.GotoNext(i => i.MatchRet());
                cursor.Emit(Mono.Cecil.Cil.OpCodes.Ldc_I4, 7);
                cursor.Emit(Mono.Cecil.Cil.OpCodes.Add);
            }))
            {
                if (TargetMethod(20) != 28) throw new InvalidOperationException("ILHook failed");
            }

            int after = TargetMethod(20);
            if (after != 21)
            {
                throw new InvalidOperationException($"Unhooked return {after}, expected 21");
            }
        }
    }

    internal static void VerifyManagedHookSlot()
    {
        const string key = "IosSelfTest::TargetMethod(System.Int32)";
        ManagedHookSlot.ResetAll();
        try
        {
            ManagedHookSlot.RegisterPrepared(key, typeof(SelfTestSlotBinder));
            int baseline = SelfTestSlotBinder.Call(20);
            if (baseline != 21)
            {
                throw new InvalidOperationException($"ManagedHookSlot baseline={baseline}, expected 21");
            }

            Func<Func<int, int>, int, int> add100 = (orig, x) => orig(x) + 100;
            Func<Func<int, int>, int, int> add10 = (orig, x) => orig(x) + 10;

            ManagedHookSlot.Add(key, add100);
            int hooked = SelfTestSlotBinder.Call(20);
            if (hooked != 121)
            {
                throw new InvalidOperationException($"ManagedHookSlot hooked={hooked}, expected 121");
            }

            ManagedHookSlot.Add(key, add10);
            int chained = SelfTestSlotBinder.Call(20);
            if (chained != 131)
            {
                throw new InvalidOperationException($"ManagedHookSlot chained={chained}, expected 131");
            }

            ManagedHookSlot.Remove(key, add10);
            int removed = SelfTestSlotBinder.Call(20);
            if (removed != 121)
            {
                throw new InvalidOperationException($"ManagedHookSlot removed={removed}, expected 121");
            }

            ManagedHookSlot.ClearAll();
            int cleared = SelfTestSlotBinder.Call(20);
            if (cleared != 21)
            {
                throw new InvalidOperationException($"ManagedHookSlot cleared={cleared}, expected 21");
            }

            // Confirm unprepared AddForMethod rejects cleanly and unsupported IL edits fail explicitly.
            var method = typeof(IosSelfTest).GetMethod(
                nameof(TargetMethod),
                System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Static)!;
            bool rejected = false;
            try
            {
                ManagedHookSlot.AddForMethod(method, add100);
            }
            catch (PlatformNotSupportedException)
            {
                rejected = true;
            }
            if (!rejected)
            {
                throw new InvalidOperationException("ManagedHookSlot.AddForMethod did not reject unprepared target");
            }

            try
            {
                ManagedHookSlot.SkipModify(method, null);
                throw new InvalidOperationException("Unsupported IL hook was silently accepted");
            }
            catch (PlatformNotSupportedException) { }
        }
        finally
        {
            ManagedHookSlot.ResetAll();
        }
    }

    private static class SelfTestSlotBinder
    {
        private static Func<int, int>? _chain;

        private static void Initialize()
        {
            ManagedHookSlot.For("IosSelfTest::TargetMethod(System.Int32)").BindPublished(
                (Func<int, int>)TargetMethod,
                static (prev, hook) =>
                {
                    var p = (Func<int, int>)prev;
                    var h = (Func<Func<int, int>, int, int>)hook;
                    return (Func<int, int>)(x => h(p, x));
                },
                static published => Volatile.Write(ref _chain, (Func<int, int>?)published));
        }

        public static int Call(int x)
        {
            var chain = Volatile.Read(ref _chain);
            return chain is not null ? chain(x) : TargetMethod(x);
        }
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    private static int TargetMethod(int value) => value + 1;

    [StructLayout(LayoutKind.Sequential)]
    private struct Fna3dPresentationParameters
    {
        public int BackBufferWidth;
        public int BackBufferHeight;
        public int BackBufferFormat;
        public int MultiSampleCount;
        public IntPtr DeviceWindowHandle;
        public byte IsFullScreen;
        public int DepthStencilFormat;
        public int PresentationInterval;
        public int DisplayOrientation;
        public int RenderTargetUsage;
    }

    [DllImport("main", EntryPoint = "tml_pocket_bridge_get_display_size")]
    private static extern long BridgeGetDisplaySize();

    [DllImport("main", EntryPoint = "tml_pocket_bridge_get_thermal_pressure")]
    private static extern int BridgeGetThermalPressure();

    [DllImport("main", EntryPoint = "tml_pocket_bridge_recent_process_pss_kib")]
    private static extern int BridgeRecentProcessPssKiB();

    [DllImport("SDL2", EntryPoint = "SDL_SetMainReady", CallingConvention = CallingConvention.Cdecl)]
    private static extern void SdlSetMainReady();

    [DllImport("SDL2", EntryPoint = "SDL_Init", CallingConvention = CallingConvention.Cdecl)]
    private static extern int SdlInit(uint flags);

    [DllImport("SDL2", EntryPoint = "SDL_Quit", CallingConvention = CallingConvention.Cdecl)]
    private static extern void SdlQuit();

    [DllImport("SDL2", EntryPoint = "SDL_GetError", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr SdlGetError();

    [DllImport("SDL2", EntryPoint = "SDL_GetCurrentVideoDriver", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr SdlGetCurrentVideoDriver();

    [DllImport("SDL2", EntryPoint = "SDL_GetCurrentAudioDriver", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr SdlGetCurrentAudioDriver();

    [DllImport("SDL2", EntryPoint = "SDL_CreateWindow", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr SdlCreateWindow(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string title,
        int x,
        int y,
        int w,
        int h,
        uint flags);

    [DllImport("SDL2", EntryPoint = "SDL_DestroyWindow", CallingConvention = CallingConvention.Cdecl)]
    private static extern void SdlDestroyWindow(IntPtr window);

    [DllImport("FNA3D", EntryPoint = "FNA3D_LinkedVersion", CallingConvention = CallingConvention.Cdecl)]
    private static extern uint Fna3dLinkedVersion();

    [DllImport("FNA3D", EntryPoint = "FNA3D_PrepareWindowAttributes", CallingConvention = CallingConvention.Cdecl)]
    private static extern uint Fna3dPrepareWindowAttributes();

    [DllImport("FNA3D", EntryPoint = "FNA3D_CreateDevice", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr Fna3dCreateDevice(ref Fna3dPresentationParameters presentationParameters, byte debugMode);

    [DllImport("FNA3D", EntryPoint = "FNA3D_GetDrawableSize", CallingConvention = CallingConvention.Cdecl)]
    private static extern void Fna3dGetDrawableSize(IntPtr window, out int width, out int height);

    [DllImport("FNA3D", EntryPoint = "FNA3D_GetBackbufferSize", CallingConvention = CallingConvention.Cdecl)]
    private static extern void Fna3dGetBackbufferSize(IntPtr device, out int width, out int height);

    [DllImport("FNA3D", EntryPoint = "FNA3D_DestroyDevice", CallingConvention = CallingConvention.Cdecl)]
    private static extern void Fna3dDestroyDevice(IntPtr device);

    [DllImport("FAudio", EntryPoint = "FAudioLinkedVersion", CallingConvention = CallingConvention.Cdecl)]
    private static extern uint FAudioLinkedVersion();
}
