# Test evidence and acceptance gates

| Scope | Status | Evidence or required check |
|---|---|---|
| PC v2026.09.3.1 | PASS Linux | Official ZIP SHA-256, DLL/FNA pins, assembly 1.4.4.9 and Main, rejected wrong build, missing executable, damaged XNB header. Synthetic valid header checks layout only. |
| SDL and MojoShader | PASS Linux | SDL dummy video/audio open, injected space press/release, centered pointer and mouse button. Truncated MOV rejected. ps_2_0 translated to 355 bytes of fragment MSL. No Metal compilation. |
| C++ host | PASS Linux | Missing runtime, explicit JIT refusal and mode switch rejection, then actual host contract and execute_assembly on Linux CoreCLR 11 x64. Platform callbacks simulated. |
| Managed probes | PASS Linux | Native getpid, temporary IO, DynamicMethod, MonoMod hook, ILHook and restoration. Cecil cache created with 60 edits and reused. Real patched MonoModHooks.Add with a test delegate returned 37 then removed. |
| PocketProbe 0.1 | PASS Linux, limited | Desktop -build, native TMOD metadata, truncated and short buffer rejection, TmodFile.Open and VerifyHash, embedded DLL load and Load() registered the hook. No world, game loop, complete mod lifecycle or device. |
| ARM64 payload | PASS static only | 8 thin iOS dylibs, LC_BUILD_VERSION iOS 13, 181 BCL DLLs. ELF negative test. |
| iOS device compile and install | PARTIAL | Build 16 CI run 53295679847 produced an ad-hoc IPA; device logs reach game device creation but no visible frame is proven. New local changes still need Xcode build and physical retest. |
| Device diagnostics | NOT RUN | Verify display, thermal and footprint, actual audio output and input, self-test red and cyan 64-pixel rows. Record skipped probes. Check JIT and interpreter in separate processes. |
| Graphics regression | NOT RUN | Compare clear, sprite atlas, alpha, render target, scissor, full-screen effect, failed custom shader and resize against identical desktop fixtures. Record max per-channel differences and screenshots. |
| No-mod game | BLOCKED | Need legal PC content and device. Enter world, move, use item, suspend/resume, save and close, relaunch and verify persistent changes. |
| Fixture gameplay | NOT RUN | On a fresh profile verify Probe Wand absent before enabling. Enable PocketProbe, craft with one dirt block, check log PocketProbe.GetManaCost original=9 result=1 without mana modifiers. Observe mana spent, save, reload and re-test. Disable and confirm hook removal on a separate world. |
| Other mods | NOT RUN | Lightweight mod, Recipe Browser, Magic Storage, Calamity with dependencies and optional music, then Fargo's Souls / Infernum. Record missing hooks, dependencies, mod UI, keybinds, shaders, generation, lighting, bosses and save round trip individually. |

For each device run record model, OS, build SHA, signing method, runtime, JIT signal and probe, backend and driver log, content fingerprint, mods and versions. Collect cold load time, frame-time percentiles, RAM, thermal and memory pressure, audio interruptions, touch release on suspension and keyboard/controller behavior. Redact logs before sharing. Multiplayer is outside this baseline.
