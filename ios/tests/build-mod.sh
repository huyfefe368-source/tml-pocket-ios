#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
stage="$(mktemp -d "$root/build/modtest.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/home" "$stage/save" "$root/build/fixture"
cp -R ios/tests/PocketProbe "$stage/"
zip=build/ios-cache/tModLoader.zip
echo "5aaed81b245044286c3ade200f8bac9162ef932ee8ff11a31e05da49a186c07b  $zip" | shasum -a 256 -c -
unzip -q "$zip" -d "$stage/desktop"
cd "$stage/desktop"
XDG_RUNTIME_DIR="$stage" HOME="$stage/home" XDG_DATA_HOME="$stage/home" "${DOTNET8:-dotnet}" tModLoader.dll -savedirectory "$stage/save" -build "$stage/PocketProbe"
mod="$(find "$stage" -name PocketProbe.tmod -type f -print -quit)"
test -s "$mod"
cp "$mod" "$root/build/fixture/"
