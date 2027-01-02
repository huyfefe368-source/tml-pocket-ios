# Handoff for the next session

Based on Khuraie/tML-Pocket-iOS 95b4588539a7c7c7340cb49eb32fbea0e552aaa2. See BUILD_IOS.md and TEST_MATRIX.md.

| Milestone | State | Where to resume |
|---|---|---|
| M0 | PASS for selection | UPSTREAM_AUDIT.md and THIRD_PARTY.md pin source comparisons. Full license clearance remains open. |
| M1 | PARTIAL, iOS BLOCKED | ios/native, ios/app and IosSelfTest.cs. Portable SDL input/audio and MSL translation passed. Two-color backbuffer probe needs a device. |
| M2 | PARTIAL, ARM64 NOT RUN | CoreCLR 11 Linux host, P/Invoke, dynamic IL, hook and restore passed. iOS runtime pack statically inspected. |
| M3 | BLOCKED | IosGamePreflight.cs and ZIP staging guard official tML and GOG imports. No user PC assets. No Main invocation, menu, world or save results. |
| M4 | PARTIAL | build/fixture/PocketProbe.tmod is a real PC fixture. TmodFile verification, DLL load and hook registration passed on Linux. In-game effect untested. |
| M5 | PARTIAL | Swift staged mod import, metadata, trust warning, explicit profile paths and isolated clean launch implemented, uncompiled here. UI npm build passed. |
| M6 | BLOCKED | .github/workflows/ios-build.yml is artifact-only. Check Actions for the latest package. Device validation pending. |

## Reproduction

Follow [BUILD_IOS.md](BUILD_IOS.md). See [Actions](https://github.com/huyfefe368-source/tml-pocket-ios/actions) for current build status.

## Findings and blockers

- Fixed double dlerror() consumption, post-init mode mismatch, misleading hook PASS, unsupported Modify no-op and mismatched tML save paths. Enabled one verified Cecil binder and incremented the cache version. The initial Linux shared SDL test hid TML symbols via a version script. The test links statically, with separate iOS export checks. SDL warns of unavailable ALSA development files. The audio test only opens a dummy device.
- Initial missing references caused compile errors. Rebuilt from the pinned ZIP and fresh flat references. Concurrent reference extraction once caused a bus error in the desktop mod compiler. build-mod.sh now uses a separate extracted tree and passed on repeat. Never ship build/desktop.
- bash ios/scripts/build-ipa.sh stops at line 16 with xcrun: command not found on Linux x86_64. Next run Verify iOS launcher on authorized macOS or use BUILD_IOS.md locally. Check Swift and device linker diagnostics first. Then run the self-test and preserve logs before attempting the offline game. Do not infer device support from Linux.
- GOG-only baseline. No Steam verification, broad detour coverage, mod dependency resolution, tested profile recovery, or benchmark yet. Existing builds with both userdata roots need manual review before opening worlds. No account secrets required to run the portable suite.

## iPhone 11 Pro Max layout

Build 1 put WKWebView under the status bar and overlaid the JIT button on Show downloads. WebLauncherViewController now reserves a separate diagnostics row inside the UIKit safe area and confines WKWebView to the remaining safe rectangle. Verify portrait, both landscape orientations and rotation on Downloads, Home and Mods. Check the back button, status bar, downloads toggle, JIT sheet and home indicator. The SDL game surface is unchanged. Hardware retest pending.

## iOS local import
Hide unsupported Steam login and mobile conversion in Games. Use GOG PC ZIP and the separate official tModLoader.zip. Steam authentication remains unavailable.

## Steam PC local ZIP
Supersedes the GOG-only UI above. Games > Terraria > Import PC ZIP takes Terraria.exe and Content/ at ZIP root from the same licensed PC install. Swift staging and managed preflight now also accept the three Steam 1.4.5.8 fingerprints from tModLoader v2026.09.3.1 patches/tModLoader/Terraria/ModLoader/Engine/InstallVerifier.cs (DetectPlatform and CheckGoG). Local import does not authenticate Steam or enable Workshop. Unknown builds report EXE MD5 for comparison with official releases. Retest with real PC files on iPhone, including launch and mod loading. Run 3 failed to acquire a hosted macOS runner.

da3994a passed local Linux CoreCLR / PocketProbe. Follow-up narrows the iOS-only file kind before the Android picker after TS2322. Compare the Windows EXE MD5 against 890f5654041f09607d74596d46249000 for Steam 1.4.5.8.

## Version compatibility follow-up
0d98268 (Actions 53162911897) passed local npm run build, Linux host tests and a comparison of all six official 1.4.5.8 fingerprints in both validators. Steam 1.4.6.2 remains unsupported. Checked upstream InstallVerifier in stable v2026.10.3.1 and preview v2026.11.2.1, both specify 1.4.5.8. Recheck official manifests before extending support, then test the matching Content on hardware. Steam sign-in is unavailable on iOS. Do not mix EXE and Content versions.

## IPA build runner
Build 5 passed the Linux tests. GitHub cancelled its macOS job before checkout because it could not allocate a hosted ARM64 runner. Use the macos-15-intel runner for IPA packaging. build-ipa.sh explicitly targets iOS ARM64 in CMake and Swift and validates the packaged Mach-O files.

Build 6 (d2f9c91, Actions run 53165245603) passed both Linux and macOS Intel jobs. Downloaded tMLPocket-ios-unsigned.ipa from Actions. SHA-256 and ZIP checks passed, CFBundleVersion is 6, and the manifest lists 14 ARM64 Mach-O files. VPS artifact 056cd74581474192. Device installation and Steam 1.4.5.8 import remain untested.

## CoreCLR startup crash on iPhone 11 Pro Max
Build 6 imported the Windows Steam 1.4.5.8 files on the device. On iOS 18.6.2, the first call to AppContext.Setup during coreclr_initialize faults with SIGBUS on a 16 KiB read-only mapped file page. Matched the overlay CoreCLR UUID 2c14c887-3348-3c5e-8681-6900050e1e92 and confirmed the indirect branch using ARM64 disassembly. The address is at byte 5616 within the page, aligned to a 24-byte CoreCLR precode slot. CoreCLR's Apple thunk allocator accepts vm_remap success without verifying executable protection. The runtime patch checks that protection and falls back to mapping the signed template from the installed library. The IPA workflow builds and caches the patched runtime from the pinned v11.0.0 source. Device verification is pending.

Build 7 (f849ed8, Actions run 53169090453) passed Linux tests and macOS packaging. The build log shows doublemapping.cpp compiled and the rebuilt overlay applied. IPA ZIP integrity and SHA-256 passed on the VPS, CFBundleVersion is 7, and the manifest verifies 14 ARM64 Mach-O files. CoreCLR UUID is ccdeedc4-e50a-388f-bc80-953d4e4c2768. VPS artifact fb364d9d48d944ef. Retest on the same device and installation method, with the existing Steam ZIP data. Preserve personal crash reports outside the public repository.

## Build 7 device follow-up and persisted diagnostics
The iPhone 11 Pro Max on iOS 18.6.2 still faults inside coreclr_initialize at the first AppContext.Setup call. The crash report matches the rebuilt CoreCLR UUID and shows the same 5616-byte offset in a read-only 16 KiB page. Check actual region protection after vm_remap and signed mmap. Capture the first 16 thunk mapping samples plus failures through the existing launcher callback. Launch and self-test start a bounded Documents/launch.log and rotate the last attempt to launch-previous.log. Reopening the app preserves both, and Diagnostics Share includes their tails. Validate on device with a fresh launch.log and matching crash report. The new patch passes git apply --check on the pinned runtime. Build and device results pending.

## Build 8 follow-up
The device log shows both signed template mapping paths returning success while the actual mapping has current protection 1 and maximum protection 3. The runtime rejects that page and reports 0x8007000E as a consequence of the thunk allocation failure. During debugger-enabled JIT startup, select the existing CoreCLR interleaved heap code generator and verify the committed code page before publishing its address. Keep signed template mapping for no-JIT startup. The next device log should show the JIT allocator selection and a CoreCLR thunk entry labeled JIT heap. Retest CoreCLR initialization and then game startup.

Build 9 passed Linux tests but failed to link the iOS CoreCLR overlay. The runtime CMake config creates coreclrminipal before applying clrdefinitions.cmake, so the feature macro around the iOS function definition was absent. Use the iOS platform guard in minipal for both the function and template selection. The CoreCLR caller still requires dynamic code support and the launcher enables the JIT thunk path only with debugger-enabled JIT. The updated patch applies cleanly to the pinned runtime.

## Build 10 device follow-up
On iOS 18.6.2 the JIT heap reported prot=3 max=7 before code generation. The premature execute check aborted CoreCLR startup with 0x8007000E. Commit the code page RW, generate the immutable thunks, flush the instruction cache, close the writer, then request RX and verify the actual mapping. The adjacent data page stays writable. Patch application passed on the pinned runtime. A Linux probe of the finalizer with a Linux mapping query confirmed RX code, writable adjacent data and rejection of an invalid protection request. Device retest pending. Look for JIT heap RX result=0 and executable=1, then coreclr_initialize succeeded.

## Build 11 device follow-up
The iOS 18.6.2 launch log stops after two successful JIT thunk RX checks (prot=5, executable=1). No return from coreclr_initialize was recorded. The earlier 0x8007000E is absent. The fault location is unknown without a matching crash report.

Auto now detects an interrupted Auto JIT initialization after RX and tries DOTNET_InterpMode=3 on the next debugger-enabled launch. This keeps generated entry thunks while interpreting managed code with limited mod hooks. The recovery marker applies within the same build. Explicit RyuJIT and Interpreter choices remain available. Closing Diagnostics saves preferences without rotating the logs. Linux run-linux.sh passed including missing interpreter handling, host mode reset, loading tModLoader and PocketProbe hook registration. Device test pending. Keep JIT active, run Runtime & Metal Self-Test with Interpreter, and check for getJit resolved then coreclr_initialize succeeded. Collect the matching iOS .ips and launch.log if interrupted.

## Build 12 device follow-up
Both interpreter launches on iOS 18.6.2 initialized CoreCLR and reached managed platform setup. The Self-Test crash report matches the build 12 IPA CoreCLR UUID. The ARM64 return address at offset 0x481c64 follows the indirect managed call in InterpExecMethod, with LR at CallJittedMethodRetU1 + 36. The CPU tried to execute a different RW page at offset 0x70 and raised SIGBUS. The exact target method and whether game startup hits the same fault are unknown. No evidence yet of a Metal or content failure.

Auto and Interpreter now select libcoreclr-interp.dylib built from pinned .NET 11 with dynamic compilation disabled and a matching runtime/interp/CoreLib. The debugger-enabled entry thunks retain the verified write-then-RX path. The original hybrid runtime is available through explicit RyuJIT. New log markers cover bridge setup, game file validation and SDL. Linux tests passed including missing VM/CoreLib, desktop .NET 11, tModLoader, Cecil and PocketProbe. Verified patch application on the pinned sources, shell syntax and workflow YAML. The iOS build and device behavior remain unverified. Retest with JIT attached in Auto or Interpreter, look for dynCodeCompiled=False, then Self-Test and a separate game launch. Capture both logs and the matching .ips on any crash.

## Mobile source comparison after build 13

Based on public 596951a. See UPSTREAM_AUDIT.md for the expanded iOS and Android comparison and release measurements. Replaced eager per-DLL load contexts with lazy metadata lookup, excluded incompatible runtime paths on iOS and scoped the entry assembly to tModLoader. On Linux, bash ios/tests/run-linux.sh passed with desktop .NET 11, release lookup, invalid and reference DLL rejection, entry restoration, 60 Cecil patches, cache reuse, PocketProbe.Load, SDL input/audio and MSL. Local benchmark and device results must be kept separate.

Build 13 was still compiling its device package at the time of the audit. This change is downstream of its new interpreter startup and does not establish that the build 12 SIGBUS is resolved. On device, check Self-Test first with JIT attached and Auto. If it passes, launch a clean game profile and check the managed log through [4/4] and menu rendering. Device game, saves and mod gameplay remain unverified.

## HynisJE review after build 14

Based on fe91459. See UPSTREAM_AUDIT.md for the JVM and Metal comparison. Updated debugger and managed execution diagnostics, FNA3D log forwarding, buffer checks and scaled dimensions. Linux run-linux.sh passed for 12 size cases including the 2688×1242 display at 65% (1748×808), MSL translation, input/audio and desktop .NET 11 mod tests. Device JIT, drawable and presentation remain unverified. Start in Auto with debugger attached and check the driver, drawable, backbuffer and readback log lines. The build 12 instruction fault predates SDL startup.

## Build 15 iPhone follow-up

iOS 18.6.2, Interpreter with CS_DEBUGGED set. The fresh Self-Test passed with zero failures, dynCodeCompiled=False, UIKit/CoreAudio, managed hook chain, FAudio, SDLGPU with Metal requested and successful red/cyan readback. The hidden drawable was 414×896 and the backbuffer 640×360. The unprepared-hook rejection was an intentional negative test. RyuJIT and onscreen gameplay are still unverified.

The separate game attempt entered an already initialized runtime and failed before preflight with an unhandled missing tModLoader selection despite valid-looking native paths. Native environment changes can be stale in the managed process. Added a per-call --ios-game-v1 header for the DLL, content and render settings. The managed host updates its own environment, forwards only game arguments, catches missing selection and unregisters each invocation's compatibility resolver. No import, save or verification rules changed.

Linux bash ios/tests/run-linux.sh passed. The native probe calls the same .NET 11 runtime twice, seeding a stale selection and checking the second invocation with Unicode paths, scale and both save arguments. Release checks, Cecil patching and PocketProbe also passed. On device run Interpreter Self-Test and then Play without restarting. Look for Received game paths from native launch arguments, content checks and the four bootstrap stages.

## Build 16 device reports — 2027-01-02

Two physical iOS 18.6.2 launch logs reached Terraria.MonoLaunch.Main, selected SDLGPU, created the FNA device, and applied Main.LoadContent defaults. Both end around repeated portrait/landscape Device Reset messages. The screenshot shows a black surface and the system keyboard after the landscape transition; no first visible game frame or exception is recorded. This does not establish a keyboard, renderer or orientation root cause. The second run reused the Cecil cache. The runtime reports dynCodeCompiled=False in interpreter mode; the RX thunk logs are not proof of full native JIT.

Next device verification must capture a fresh launch.log and, if the process terminates, its matching .ips. Record whether the first frame actually appears, whether the keyboard dismisses, and then test world/save/reopen and a separate PocketProbe gameplay hook. Do not put personal device logs or game assets in the repository.

### Landscape gate and presentation diagnostics — local candidate, 2027-01-02

- Base: 0b6f39bcad293add29eeb72b54cafca839dc3bf4. Local branch: fix/ios-black-screen-keyboard.
- Request landscape before calling the blocking game host. Require two consecutive UIKit landscape observations, with a five-second timeout and a recoverable launcher message. Apply the orientation mask on the main thread before requesting scene geometry.
- Log UIKit keyboard notifications and SDL text-input start/stop without capturing text. The pinned SDL Metal patch logs first drawable request separately from the drawable's presented callback; neither implies successful gameplay.
- PASS: Linux `bash ios/tests/run-linux.sh`, including native input/audio/MSL, CoreCLR host, warm launch, Cecil and PocketProbe registration. The SDL patch applied twice with identical output in a focused check. `git diff --check` passed.
- NOT RUN: Xcode compilation, new IPA, device launch, visible game frame, world/save/reopen and in-game mod hook. The orientation race is a hypothesis, not a confirmed cause. Build on macOS and compare fresh logs on the device before calling this fixed.

#### Build 17 CI evidence

Commit 1711718 passed portable Linux tests and macOS device packaging in [Actions run 53301816356](https://github.com/huyfefe368-source/tml-pocket-ios/actions/runs/53301816356). The downloaded ad-hoc IPA has CFBundleVersion 17 and SHA-256 c0729145ed87af02d2781c5f4520530ac1de7f750b10ab468c8cae4ca45f1d30; ZIP integrity and checksum verified. Device retest is pending. This is not proof of visible gameplay or native JIT.

### Build 17 device follow-up — local candidate, 2027-01-02

- The new device log reaches `TML_IOS_FIRST_PRESENT displayed` once and reports a UIKit keyboard notification. It does not establish a game menu, sustained frame loop, or the root cause of the black screen.
- Fix SDL's temporary nil Metal drawable path so FNA can skip that frame and retry. Prevent SDL2 compatibility's implicit text registration from making UIKit show the keyboard; explicit text input remains available.
- Instrument the actual tML deferred content and update paths. The upstream Main.Update catch otherwise discards exceptions without logging. Log the first exception in a sequence and surface persistent failures before deferred loading completes. Bump the No-JIT cache version so the new IL is applied.
- Test gates: portable Linux suite and pinned SDL patch contract; macOS packaging and a fresh device launch are required. On device, check deferred-load completion, repeated displayed counts, menu/world entry and save/reopen. A single displayed drawable is not gameplay proof.

### iOS startup after the initial black frame, 2027-01-02

- Based on the build 18 source at 67add13 (fix/ios-black-screen-keyboard), with build 16 logs and the user's report of an unresponsive keyboard, no sound and no logo. Both logs end after Main.LoadContent and display resets. The first DrawSplash can clear to black before the second iteration requests fonts, textures and sounds. Neither the first Metal presentation nor a Device Reset log identifies the stall.
- Stop inheriting the SDL3 text event mask as an IME request at SDL2 window creation. Keep explicit input. Dismiss launcher editing, preserve the existing landscape gate, ignore stale orientation resets in the fixed-landscape SDL2 game and retain display hotplug and resize events. Bound UIKit event draining so FNA can reach Update and Draw. Allow one ready UIKit source between bulk asset requests at most once per 50 ms on the main thread.
- Cecil cache v8. Show real phases on the SDL window until DrawMenu returns. Look for [iOS Launch] and [iOS game load] alongside TML_IOS_FIRST_PRESENT. If one displayed phase lasts 15 seconds a background check logs the phase and tests whether the main dispatch queue replies within two seconds. An unanswered check can also indicate long synchronous work. No forced game termination.
- PASS Linux bash ios/tests/run-linux.sh, 2/2 CTest including repeated pinned SDL3 patch application and missing-drawable recovery, CoreCLR hr=0 code=0, 74 patches and cache hit on v2026.09.3.1, injected call sites verified, PocketProbe registered. Also applied the pinned SDL2 compatibility patch twice and passed cc -std=gnu11 -fsyntax-only against pinned SDL3 headers. git diff --check passed.
- M3 still unverified. Xcode/IPA and physical tests pending. Use Interpreter on iOS 18.6.2, wait 30 seconds if stalled, preserve launch.log before launching again. Check presentation counts, last phase, menu, manual keyboard open/close, world save/reopen and mod behavior. Do not infer successful play from the Linux probes.

### Build 19 package verification and outstanding retest

GitHub Actions run [53304972694](https://github.com/huyfefe368-source/tml-pocket-ios/actions/runs/53304972694) on fix/ios-deferred-loading at 4ffdea7 succeeded. The device IPA passed SHA256SUMS (96095672d5a95684e56e334ce60ffc4038b760931c8efb699c9340420cafcb09), ZIP CRC and Info.plist CFBundleVersion 19 checks. Verified OnStartupAssetRequest in the packaged managed bridge and the main queue response diagnostic in libmain. Both follow-up iOS 18.6.2 logs from 13:19 and 13:48 UTC identify build 17 and end at the first displayed frame. They provide no build 19 device evidence. Confirm the new launch.log begins with Build #19 before diagnosing remaining M3 issues. Preserve the existing Documents folder during upgrade.

### Build 19 device evidence and the font loading change

- Base 91add92 on fix/ios-deferred-loading. iPhone 11 Pro Max, iOS 18.6.2, Interpreter, 100%, recommended. The 13:52 UTC self-test finished with zero failures. The following launch ran 74 patches, First update, First draw, the Metal displayed callback, and reached DrawSplash frame 2, deferred step 2 and Loading fonts. The 15 s phase timeout fired and the main dispatch queue did not reply within 2 s. No exception or OOM was recorded. A displayed black frame is consistent with the initial asset load.
- Inspection of v2026.09.3.1 showed five immediate font requests. The pinned FNA allocates the full expanded XNB on the managed heap. IndiiSkies docs/jit-gameplay-performance.md reports a 124,333,653-byte Death_Text payload on a different device/runtime. This is motivation for reducing peak allocations, not an OOM diagnosis here.
- Cache schema v9. Run the installed FNA LZX decoder sequentially on a background worker for the five compressed base fonts. Write frames to a temporary file, publish the complete uncompressed XNB by source SHA-256 in font-xnb-v1, and substitute only exact original source paths through patched ReLogic. Leave resource packs, game files and saves intact. Delay the second deferred step while the worker runs so SDL keeps presenting. Texture creation stays in the game reader. Per-font request, page, reader error and completion messages use [iOS Fonts].
- PASS Linux bash ios/tests/run-linux.sh, 2/2 CTest, .NET 11 host hr=0 code=0, 83 Cecil patches, PocketProbe. FontCacheProbe uses a compressed release image XNB as a format fixture, verifies the cached payload against FNA's normal reader, tests warm reuse, malformed input and unrelated file fallback, and invokes the patched ReLogic OpenStream. No user font, device render or gameplay test was performed locally.
- Pending M3. Run Interpreter on device and check [iOS Fonts] progress, all five Loaded events, Loading textures, menu, world and save/reopen. If a counter stalls, keep the first launch.log. A cold cache requires additional time and disk space. A cache hit is not evidence of successful font rendering.
