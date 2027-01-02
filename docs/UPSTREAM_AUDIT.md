# iOS baseline decision

An empty workspace was populated from shallow clones. Full revisions, branches, tags observed and licensing are in [THIRD_PARTY](THIRD_PARTY.md). The GitHub open issue lists returned no entries for Khuraie and a patch PR for IndiiSkies. The release list contained ios-latest and coreclr-ios-jit-11.0.0. No upstream IPA is counted as this build.

## Base

- Khuraie 95b4588 has a standalone Swift/UIKit host, CMake, the SDL GPU fork, a CoreCLR overlay release and a portable managed project that actually builds here. React is optional for native diagnostics. Its inherited Android README and performance logs are not iOS evidence.
- IndiiSkies b044070 is a different .NET 10 iOS app despite the similar README. RotatingArtLauncher.iOS.csproj shows 0.1.28/49, iOS 16, interpreter and optional staged CoreCLR, SteamKit2 and preview artifacts. CoreClrRuntime.cs, PocketModernManagedHooks.cs and PocketWorkshopInstaller.cs merit comparison after boot. Its private baseline and externally staged inputs increase reproduction cost. No binaries imported.
- FireworkSky 40ed3e3 has newer shared UI patches, the same FAudio and SDL gitlinks, a different FNA3D and patch submodule and no ios/ host in the inspected tree. Its ImportedContentManager and ImportedGameCompatibility check resource layout. We retained the shared launch and native bridge abstractions and strengthened PC content validation. Blindly advancing patches would change the runtime contract.
- TMLDroid LibraryResolver.cs indexes Libraries and prioritizes host dependencies. The current GameAssemblyResolver already owns this. RotatingArtLauncher RendererEnvironment.kt selects OpenGL / GLES settings unsuitable for this Metal-only build. Mantovani's ContentPreflight.cs motivated independent XNB checks for splash, item and tile assets. No code copied from the unlicensed tree. Shader assets still need a real install test.

## Version evidence

Official v2026.09.3.1 has SHA-256 5aaed81b245044286c3ade200f8bac9162ef932ee8ff11a31e05da49a186c07b. Its assembly reports 1.4.4.9 and Main. runtimeconfig targets net8.0. Libraries contains FNA/1.0.0 and RuntimeDetour 25.3.2. The launcher builds for net10.0 and uses its own MonoMod on CoreCLR 11. The Linux experiment establishes partial compatibility only.

The release's InstallVerifier.cs checks desktop version 1.4.5.8 despite game code 1.4.4.9. Offline GOG fingerprints are from [that tag](https://github.com/tModLoader/tModLoader/blob/v2026.09.3.1/patches/tModLoader/Terraria/ModLoader/Engine/InstallVerifier.cs) and [v2025.06.3.0](https://github.com/tModLoader/tModLoader/blob/v2025.06.3.0/patches/tModLoader/Terraria/ModLoader/Engine/InstallVerifier.cs) for 1.4.4.9. These identify builds and do not prove ownership, content completeness or asset compatibility. The inherited iOS adapter replaces desktop verification. Host preflight now rejects unrecognized executables before invoking it. Steam imports remain unavailable.

## Renderer comparison

Inspected Natives/utils.h, GameSurfaceView.m, egl_bridge.m, ctxbridges/gl_bridge.m and submodule declarations. These are selectable names in source. Availability of the corresponding external dylibs and working shader paths on a given phone remains unverified.

| Host | Inputs and possible paths | Fit |
|---|---|---|
| PojavLauncher_iOS 1eeab5c | LWJGL GL, libgl4es_114 to GLES, libtinygl4angle to ANGLE, libOSMesa.8 / Zink selection | CALayer for OSMesa and CAMetalLayer otherwise. Useful surface lifetime reference. |
| Amethyst f98c413 | Same families plus MobileGlues submodule | Compare EGL selection and renderer change notifications only. |
| congcq/HynisJE 85135d1 | GL4ES, GL4Metal, TinyGL4ANGLE, MobileGlues, OSMesa | GL4Metal name alone cannot establish shader semantics. |
| HynisDev/Hynis-JE 73f6e5e | GL4ES, TinyGL4ANGLE, LTW, MobileGL DirectGLES, MobileGlues, OSMesa | Separate fork with distinct glue and fallback. |
| Khuraie | FNA Effect bytecode to MojoShader metal profile to SDL GPU MSL | Existing Metal-only driver. Preserves FNA state, no Java context or extra presentation loop. |

ANGLE translates GLES shaders for Metal, not arbitrary desktop GL. GL4ES adapts a subset of desktop GL/GLSL to GLES. MoltenVK translates Vulkan to Metal and adds another shader path. None was demonstrated to fix an FNA issue. FNA's Apple appendix describes a static Mono-style link including Theorafile. This dynamic host must separately verify any video dependency and signed library resolution.

## Additional mobile hosts reviewed after build 13

The [revision table](THIRD_PARTY.md#mobile-host-follow-up) pins the sources inspected. These are source comparisons. No Android package or third-party IPA was run.

| Source | Evidence | iOS decision |
|---|---|---|
| FireworkSky, TMLDroid | The newer GameAssemblyLookup delays indexing until direct candidates miss and examines metadata. TMLDroid LibraryResolver excludes Native and ref paths. | Adapted the lookup in GameAssemblyResolver with a per-launch metadata cache, preserving the Cecil override directory and token/version checks. No trial assembly loads. |
| Mantovani, CandyIsaChad | Mantovani scopes the managed entry assembly around the game. Candy's TmlIosHost uses a hook for the same identity problem under create_delegate. | Use the .NET SetEntryAssembly API for the iOS game lifetime. The pinned FNA reads GetEntryAssembly for its window title. tModLoader reads it in LogStartup. Restore the host on exit. No hook needed. |
| CandyIsaChad, IndiiSkies, previous iOS port | Candy's coreclr_host.m separates preparation from main-thread launch and expects custom runtime exports. IndiiSkies GameLoadContext uses linked native symbols. The prior ManagedBoundary.HostTest exercises a callback fixture. | Keep the independent interpreter build and UIKit main-thread SDL startup. A passing callback or a debugger flag does not establish that generated ARM64 instructions can execute. |
| Altara, Brimstone-Spark | Both GameRuntime.kt variants set managed memory and thread-stack budgets. Brimstone also targets specific Mali and Android configurations. | Reduce avoidable allocations first. Keep iOS memory budgeting tied to device headroom. The build 12 Self-Test fault was an instruction permission fault. |
| SaiXdu, RotatingArtLauncher | CoreCLRConfig.kt and CoreClrEnvironment.kt expose runtime flags and trace controls. SaiXdu loads Android native dependencies from a versioned runtime directory. | Retain the app-bundled iOS runtime and per-mode CoreLib pair. Android runtime paths and device-specific GC switches do not apply. |
| FireworkSky renderer plugins | The plugin modules package Android EGL, GLES or Vulkan components. | Retain FNA3D with SDL GPU Metal. The pinned FNA imports SDL2, FNA3D, FAudio and libtheorafile. The video decoder remains a separate dependency to verify. |
| Pocket Hoster, dantefq | Hoster stages and validates dedicated server imports. dantefq targets selected mod behavior inside mobile Terraria. | Neither exercises the PC client, its renderer and its full mod lifecycle together. |

### Release lookup measurement

Ran one fresh Linux x64 .NET 10 process per trial, three times per implementation, with TML_IOS=1. Compiled GameAssemblyResolver.cs alone with a console harness against the same extracted v2026.09.3.1 release. Measured four FindAssemblyPath requests in order for FNA, ReLogic, Steamworks.NET and System.Windows.Extensions. Counted loads into ReferenceProbe contexts using AppDomain.AssemblyLoad and measured the calling thread with GC.GetAllocatedBytesForCurrentThread.

| Resolver | Probe loads | Allocated per trial | Median elapsed |
|---|---:|---:|---:|
| 596951a | 176 | 60.99 MiB | 186.1 ms |
| Metadata lookup | 0 | 0.41 MiB | 45.2 ms |

The release contains 192 DLL files. The prior ordering selected runtimes/win for System.Windows.Extensions. The revised lookup selects the portable lib/net8.0 implementation. Allocation counts measure this lookup only. They cannot predict peak device memory, game FPS or time to menu. The .NET 11 Linux integration probe repeats the four requests and checks that no FNA, ReLogic or Steamworks assembly was loaded by the lookup.

## congcq/HynisJE renderer and runtime review

Reviewed [85135d1](https://github.com/congcq/HynisJE/tree/85135d179cd7c57693f63d92327ffca1a75dd47b) on main, GPL v3. JavaLauncher.m starts a JVM through JLI_Launch. The debugger check in Natives/utils.m cannot prove that CoreCLR can execute a managed body on iOS 18. Diagnostics now distinguish CS_DEBUGGED from a successful managed DynamicMethod test. Interpreter mode skips that test.

Natives/egl_bridge.m selects GL4ES for GL 1/2 or unspecified Auto, MobileGlues for newer major hints, and offers explicit GL4Metal, ANGLE and OSMesa/Zink paths. The GL4Metal bridge dynamically loads a bundled library. No binary or bridge code was imported. This project uses FNA3D's SDL GPU backend with the metal hint and MojoShader's Metal profile. SDL_uikitmetalview.m owns drawable resizing.

SurfaceViewController.m distinguishes physical size, scaled even dimensions and touch coordinates. Adapted even game-buffer sizing for scaled iOS targets while retaining SDL window coordinates for normalized pointer events. Added early native FNA3D logs and checks for SDL drawable and FNA3D backbuffer sizes before the red/cyan readback. A hidden window readback cannot establish onscreen presentation.
