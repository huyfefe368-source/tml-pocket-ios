# Device-first roadmap

1. Finish M1 with the macOS device build. Inspect signing, dylib paths, SDL exports and main-thread UIKit ownership. Run diagnostics before importing files. Add the remaining pixel comparisons in TEST_MATRIX.md only after clear/readback works.
2. Finish M2 on ARM64. Verify dynamic code, native resolution and interpreter separately. Validate W^X and MonoMod before allowing wider hook use. Reject unsupported hooks and record the mod and target. Test a second launch and foreground transitions from a fresh process.
3. M3 requires a legal GOG install, offline menu, real world, interaction and save/reopen. Compare both accepted desktop fingerprints. Inspect first failure before changing any renderer or adapter. Do not assume Steam authentication.
4. M4 requires PocketProbe gameplay and clean disable before third-party mods. Expand only verified hook targets. Add dependency metadata, name/version conflicts and missing-world-mod warnings.
5. M5 covers backups and restore drills, safe-area and input release, controller, Unicode keyboard, memory pressure and redacted export.
6. M6 requires repeatable macOS CI, complete notices, valid device signing and the device performance report. Keep releases private until authorized.
