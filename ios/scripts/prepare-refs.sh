#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build/ios-cache
zip=build/ios-cache/tModLoader.zip
if [[ ! -f "$zip" ]]; then
    curl -fsSL --retry 3 https://github.com/tModLoader/tModLoader/releases/download/v2026.09.3.1/tModLoader.zip -o "$zip.tmp"
    mv "$zip.tmp" "$zip"
fi
echo "5aaed81b245044286c3ade200f8bac9162ef932ee8ff11a31e05da49a186c07b  $zip" | shasum -a 256 -c -
# Compute a deterministic, compile-only set. Do not ship the release in the app.
python3 - "$zip" <<'PY'
from pathlib import Path
import sys, zipfile, shutil
root = Path("build/desktop")
flat = Path("build/game-references")
root.mkdir(exist_ok=True)
flat.mkdir(exist_ok=True)
with zipfile.ZipFile(sys.argv[1]) as z:
    for name in sorted(z.namelist()):
        z.extract(name, root)
        if (not name.endswith(".dll") or "/ref/" in name or "/runtimes/" in name
                or "/Native/" in name or "Analyzer" in name or "CodeAssist" in name
                or Path(name).name.startswith(("MonoMod", "Mono.Cecil"))):
            continue
        shutil.copyfile(root / name, flat / Path(name).name)
PY
