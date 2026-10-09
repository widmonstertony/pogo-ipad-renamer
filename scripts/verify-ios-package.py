"""Inspect a rootless iPad DEB without installing or extracting it on a device."""

from __future__ import annotations

import argparse
import hashlib
import io
from pathlib import Path, PurePosixPath
import tarfile


EXPECTED_FILES = {
    "var/jb/Applications/PokemonGOOrganizer.app/Info.plist",
    "var/jb/Applications/PokemonGOOrganizer.app/PokemonGOOrganizer",
    "var/jb/Applications/PokemonGOOrganizer.app/AppIcon76x76@2x.png",
    "var/jb/Applications/PokemonGOOrganizer.app/AppIcon83.5x83.5@2x.png",
    "var/jb/Library/LaunchDaemons/com.tonytan.pogo-organizerd.plist",
    "var/jb/usr/libexec/pogo-organizerd",
    "var/jb/usr/libexec/pogo-memory-budget",
    "var/jb/usr/share/pogo-organizer/species-zh-Hant.txt",
}


def ar_members(data: bytes) -> dict[str, bytes]:
    if not data.startswith(b"!<arch>\n"):
        raise ValueError("not a Debian ar archive")
    offset = 8
    members: dict[str, bytes] = {}
    while offset < len(data):
        header = data[offset : offset + 60]
        if len(header) != 60 or header[58:] != b"`\n":
            raise ValueError("invalid ar member header")
        name = header[:16].decode("ascii").strip().removesuffix("/")
        size = int(header[48:58].decode("ascii").strip())
        start = offset + 60
        end = start + size
        if end > len(data) or name in members:
            raise ValueError("truncated or duplicate ar member")
        members[name] = data[start:end]
        offset = end + size % 2
    if offset != len(data):
        raise ValueError("trailing ar bytes")
    return members


def inspect_package(path: Path) -> dict[str, str]:
    raw = path.read_bytes()
    members = ar_members(raw)
    if set(members) != {"debian-binary", "control.tar.gz", "data.tar.gz"}:
        raise ValueError(f"unexpected DEB members: {sorted(members)}")
    if members["debian-binary"] != b"2.0\n":
        raise ValueError("unsupported Debian archive version")

    with tarfile.open(fileobj=io.BytesIO(members["control.tar.gz"]), mode="r:gz") as control_tar:
        entries = {item.name.removeprefix("./"): item for item in control_tar}
        control = control_tar.extractfile(entries["control"]).read().decode("utf-8")
        for required in ("Package: com.tonytan.pogo-organizer", "Architecture: iphoneos-arm64"):
            if required not in control:
                raise ValueError(f"missing control field: {required}")
        if "Depends: mobilesubstrate" in control.lower():
            raise ValueError("unexpected MobileSubstrate dependency")
        for script in ("postinst", "prerm", "postrm"):
            entry = entries.get(script)
            if not entry or not entry.isfile() or not entry.mode & 0o111:
                raise ValueError(f"missing executable maintainer script: {script}")

    files: set[str] = set()
    with tarfile.open(fileobj=io.BytesIO(members["data.tar.gz"]), mode="r:gz") as data_tar:
        for item in data_tar:
            name = item.name.removeprefix("./").rstrip("/")
            parts = PurePosixPath(name).parts
            if item.pax_headers or not (item.isfile() or item.isdir()):
                raise ValueError(f"unexpected tar entry type or extended headers: {name}")
            if name.startswith("/") or ".." in parts or any(part.startswith("._") for part in parts):
                raise ValueError(f"unsafe or AppleDouble tar entry: {name}")
            if name not in {"", ".", "var", "var/jb"} and not name.startswith("var/jb/"):
                raise ValueError(f"payload outside rootless prefix: {name}")
            if item.isfile():
                files.add(name)
                if name.endswith("species-zh-Hant.txt"):
                    species = data_tar.extractfile(item).read().decode("utf-8").splitlines()
                    if len(species) < 1000 or len(set(species)) != len(species):
                        raise ValueError("invalid Traditional Chinese species table")
                if name in EXPECTED_FILES and name.endswith(".png"):
                    if not data_tar.extractfile(item).read(8) == b"\x89PNG\r\n\x1a\n":
                        raise ValueError(f"invalid icon PNG: {name}")
    missing = EXPECTED_FILES - files
    if missing:
        raise ValueError(f"missing required payloads: {sorted(missing)}")
    return {"sha256": hashlib.sha256(raw).hexdigest(), "files": str(len(files))}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path)
    args = parser.parse_args()
    report = inspect_package(args.package)
    print(f"Verified rootless gzip DEB: {args.package}")
    print(f"Payload files: {report['files']}")
    print(f"SHA-256: {report['sha256']}")


if __name__ == "__main__":
    main()
