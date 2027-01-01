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
