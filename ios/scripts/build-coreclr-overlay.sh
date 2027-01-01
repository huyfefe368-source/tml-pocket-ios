#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
output="${1:?Usage: build-coreclr-overlay.sh /absolute/path/to/overlay.tar.gz}"
runtime_commit=deae2e32bf0e018e09d64597b7c59b62b73bb3ce
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cd "$work_dir"
git clone --depth 1 --branch v11.0.0 https://github.com/dotnet/runtime.git runtime-src
test "$(git -C runtime-src rev-parse HEAD)" = "$runtime_commit"
git -C runtime-src apply "$repo_root/ios/patches/coreclr-ios-signed-thunk-mapping.patch"

# Keep static RyuJIT and the dynamic interpreter in one iOS build.
python3 - <<'PY'
import pathlib
p = pathlib.Path("runtime-src/src/coreclr/dlls/mscoree/coreclr/CMakeLists.txt")
src = p.read_text()
old_exact = (
    "if (FEATURE_STATICALLY_LINKED)\n"
    "    if (FEATURE_DYNAMIC_CODE_COMPILED)\n"
    "        set(CLRJIT_STATIC clrjit_static gcinfo)\n"
    "    endif(FEATURE_DYNAMIC_CODE_COMPILED)\n"
    "    if (FEATURE_INTERPRETER)\n"
    "        set(CLRINTERPRETER_STATIC clrinterpreter_objects dn-containers gcinfo)\n"
    "    endif(FEATURE_INTERPRETER)\n"
    "endif(FEATURE_STATICALLY_LINKED)"
)
new_exact = (
    "if (FEATURE_STATICALLY_LINKED)\n"
    "    if (FEATURE_DYNAMIC_CODE_COMPILED)\n"
    "        set(CLRJIT_STATIC clrjit_static gcinfo)\n"
    "    elseif (FEATURE_INTERPRETER)\n"
    "        set(CLRINTERPRETER_STATIC clrinterpreter_objects dn-containers gcinfo)\n"
    "    endif()\n"
    "endif(FEATURE_STATICALLY_LINKED)"
)
assert old_exact in src, "Expected FEATURE_STATICALLY_LINKED block not found in coreclr/CMakeLists.txt"
p.write_text(src.replace(old_exact, new_exact, 1))
print("Patched coreclr/CMakeLists.txt successfully.")
PY

(
    cd runtime-src
    ./build.sh --os ios --arch arm64 --configuration Release \
        --subset clr.native+clr.corelib --dynamiccodecompiled true --clrinterpreter
)

runtime_output=runtime-src/artifacts/bin/coreclr/ios.arm64.Release
stage="$work_dir/overlay"
mkdir -p "$stage/native" "$stage/bcl" "$(dirname "$output")"
cp "$runtime_output"/{libcoreclr,libclrjit,libclrinterpreter}.dylib "$stage/native/"
corelib="$(find "$runtime_output" -maxdepth 3 -name System.Private.CoreLib.dll -print -quit)"
test -n "$corelib"
cp "$corelib" "$stage/bcl/"
tar -czf "$output" -C "$stage" native bcl
shasum -a 256 "$output"
