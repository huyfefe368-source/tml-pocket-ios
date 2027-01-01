#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
cmake -S ios/tests/native -B build/native-probe
cmake --build build/native-probe --target probe host_probe -j 3
ctest --test-dir build/native-probe -V
root="$(mktemp -d "$PWD/build/host-test.XXXXXX")"
trap 'rm -rf "$root"' EXIT
dotnet publish ios/tests/Runtime -c Release -o "$root/launcher"
pack=build/ios-cache/linux11.zip
mkdir -p build/ios-cache
if [[ ! -f "$pack" ]]; then
    curl -fsSL https://api.nuget.org/v3-flatcontainer/microsoft.netcore.app.runtime.linux-x64/11.0.0/microsoft.netcore.app.runtime.linux-x64.11.0.0.nupkg -o "$pack.tmp"
    mv "$pack.tmp" "$pack"
fi
echo "458f0a7e0de107e4c08b3f375b920cd9427bbb5463870187b5f8afff0eb8664f  $pack" | sha256sum -c -
unzip -qo "$pack" 'runtimes/linux-x64/*' -d "$root"
runtime="$root/runtimes/linux-x64/native"
test -f "$runtime/libcoreclr.so"
mkdir -p "$root/Frameworks" "$root/runtime"
ln -s "$root/runtimes/linux-x64/lib/net11.0" "$root/runtime/bcl"
for lib in "$runtime"/*.so; do ln -s "$lib" "$root/Frameworks/"; done
bash ios/tests/build-mod.sh
build/native-probe/host_probe "$root" "$runtime/libcoreclr.so" "$PWD/build/desktop/tModLoader.dll" "$PWD/build/fixture/PocketProbe.tmod"
