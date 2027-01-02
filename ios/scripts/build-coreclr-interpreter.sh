#!/usr/bin/env bash
set -euo pipefail

# Use a separate build tree. CMake caches the dynamic-code feature when enabled.
root="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$1"
out="$(cd "$1" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git clone --depth 1 --branch v11.0.0 https://github.com/dotnet/runtime.git "$work/runtime"
cd "$work/runtime"
test "$(git rev-parse HEAD)" = deae2e32bf0e018e09d64597b7c59b62b73bb3ce

# Interpreted methods still need ARM64 entry thunks. Enable the same RX
# finalization in this VM when TML_IOS_USE_JIT_THUNKS is set by the host.
sed 's/^+#if defined(TARGET_IOS) && defined(FEATURE_DYNAMIC_CODE_COMPILED)$/+#ifdef TARGET_IOS/' \
    "$root/ios/patches/coreclr-ios-signed-thunk-mapping.patch" | git apply -
./build.sh --os ios --arch arm64 --configuration Release \
    --subset clr.native+clr.corelib --dynamiccodecompiled false --clrinterpreter

runtime=artifacts/bin/coreclr/ios.arm64.Release
corelib="$(find "$runtime" -maxdepth 3 -name System.Private.CoreLib.dll -print -quit)"
test -s "$corelib"
cp "$corelib" "$out/System.Private.CoreLib.dll"
cp "$runtime/libcoreclr.dylib" "$out/libcoreclr-interp.dylib"
