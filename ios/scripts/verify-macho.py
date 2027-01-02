"""Check thin iPhoneOS ARM64 load commands on Linux or macOS."""
import hashlib
import json
import struct
import sys
from pathlib import Path


def inspect(path, executable=False):
    data = path.read_bytes()
    magic, cpu, subtype, kind, count, size = struct.unpack_from("<6I", data)
    if (magic, cpu, subtype & 0xffffff, kind) != (0xfeedfacf, 0x100000c, 0, 2 if executable else 6):
        raise ValueError(f"{path}: expected thin arm64 Mach-O")
    offset = 32
    minimum = None
    dependencies = []
    for _ in range(count):
        cmd, length = struct.unpack_from("<II", data, offset)
        if length < 8 or offset + length > 32 + size:
            raise ValueError(f"{path}: invalid load command")
        if cmd == 0x32:  # LC_BUILD_VERSION
            platform, minimum = struct.unpack_from("<II", data, offset + 8)
            if platform != 2:
                raise ValueError(f"{path}: not an iOS device binary")
        if cmd in (0xc, 0x80000018, 0x8000001f, 0x80000023):
            start = offset + struct.unpack_from("<I", data, offset + 8)[0]
            dependencies.append(data[start:offset + length].split(b"\0")[0].decode())
        offset += length
    if offset != 32 + size or not minimum or minimum > (15 << 16):
        raise ValueError(f"{path}: missing or incompatible deployment target {minimum}")
    return dict(sha256=hashlib.sha256(data).hexdigest(), minOS=minimum >> 16, loads=dependencies)


def main(root):
    app = root.suffix == ".app"
    libs = root / "Frameworks" if app else root
    files = sorted(libs.glob("*.dylib"))
    for name in ("libcoreclr", "libclrjit", "libclrinterpreter", "libSystem.Native"):
        if libs / (name + ".dylib") not in files:
            raise ValueError(f"missing {name}")
    if app:
        interp = libs / "libcoreclr-interp.dylib"
        if not interp.is_file() or interp.read_bytes() == (libs / "libcoreclr.dylib").read_bytes():
            raise ValueError("missing distinct interpreter-only CoreCLR")
        for variant in ("interp", "bcl"):
            if not (root / "runtime" / variant / "System.Private.CoreLib.dll").is_file():
                raise ValueError(f"missing CoreLib for {variant}")
        files.append(root / "tMLPocket")
        for name in ("Host", "Bootstrap", "Ios", "Gameplay", "Patches"):
            if not (root / "launcher" / f"MobileLauncher.{name}.dll").is_file():
                raise ValueError(f"missing {name}")
        for file in root.rglob("*"):
            if file.name.lower() in ("terraria.exe", "tmodloader.dll") or file.suffix.lower() in (".xnb", ".tmod", ".so"):
                raise ValueError(f"unexpected game or platform payload {file}")
    report = {p.name: inspect(p, p.name == "tMLPocket") for p in files}
    if app:
        for name, info in report.items():
            for dep in info["loads"]:
                if dep.startswith(("/usr/lib/", "/System/Library/")):
                    continue
                if not dep.startswith(("@rpath/", "@loader_path/", "@executable_path/Frameworks/")) or Path(dep).name not in report:
                    raise ValueError(f"{name}: unresolved dependency {dep}")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main(Path(sys.argv[1]))
