# Verified baseline build

Use 95b4588539a7c7c7340cb49eb32fbea0e552aaa2 plus this branch's changes. From the checkout root run:

```sh
git submodule update --init --recursive
bash ios/scripts/prepare-refs.sh
bash ios/scripts/fetch-ios-runtime.sh build/test-runtime
```

The verified release stages under build/desktop and build/game-references. Use a fresh checkout or dedicated build directory. Keep both out of the app. Never concurrently replace files in a running desktop install.

## Linux x86_64

Install .NET SDK 10.0.101 plus .NET runtime 8 (tested 8.0.22 for the official mod compiler), GCC/G++, CMake 3.22+, make or Ninja, Python 3, curl, shasum and unzip. Set DOTNET8 to the absolute dotnet executable if separately installed. The test script verifies and unpacks Linux CoreCLR 11.0.0 to a temporary test directory.

```sh
bash ios/tests/run-linux.sh
dotnet build external/tML-Pocket-Patches/MobileLauncher.Patches.csproj -c Release -p:DirectoryBuildPropsPath="$PWD/managed/Directory.Build.props" -o build/patches
dotnet build managed/MobileLauncher.Gameplay -c Release -o build/gameplay
```

The negative dlopen and mode-change logs are deliberate. Test under an isolated account and only use the in-tree fixture. The harness executes managed code. Do not point it at downloaded mods.

## Device only

macOS 15 runner, Xcode with iphoneos SDK, CMake, .NET SDK 10.0.101, Node 22, Python 3. Select Xcode via xcode-select. This fork uses swiftc and CMake directly, without an Xcode project.

```sh
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-path
npm --prefix ui/launcher ci
npm --prefix ui/launcher run build
bash ios/scripts/build-ipa.sh
(cd build/ios && shasum -a 256 -c SHA256SUMS)
```

Verify iOS launcher in Actions runs portable tests first. It uploads the fixture separately and retains build.log, manifest.json, SHA256SUMS and tMLPocket-ios-unsigned.ipa as CI artifacts on success. It performs no release upload. See the Actions tab for the latest run. The old ios-poc.md feed and runtime advice are historical.

The IPA is ad-hoc signed only. Use an authorized development profile and compatible device installer such as AltStore or SideStore to re-sign the app and nested code. Verify team, profile and permitted entitlements. Do not assume a sideload enables dynamic code. Use a supported Xcode debugger when available, run diagnostics, then restart for the game. iOS 15 is a compile target only. No simulator slice is built.

Import official unmodified v2026.09.3.1 ZIP and a licensed GOG PC ZIP containing Terraria.exe beside Content/ (not just Images). The executable is read as data. Keep Steam and proprietary files out of source and builds. See TEST_MATRIX.md for the device gates.
