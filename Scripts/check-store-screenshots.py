#!/usr/bin/env python3
"""Check App Store screenshots against App Store Connect's rules.

Sizes, formats and limits: https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/
"""

from __future__ import annotations

import argparse
import struct
import sys
from pathlib import Path

SIZES = {
    "iphone_6_9": {(1320, 2868)},
    "iphone_6_3": {(1206, 2622)},
    "ipad_13": {(2752, 2064), (2064, 2752)},
    "iphone_duo": {(2853, 2007), (2007, 2853), (1398, 2034), (2034, 1398)},
}
LIMIT = 10


def is_transparent(png: bytes) -> bool:
    """Whether a PNG has an alpha channel, or a tRNS chunk, which makes some of its colors clear."""
    if png[25] in (4, 6):
        return True
    position = 8
    while position + 8 <= len(png):
        length, kind = struct.unpack(">I4s", png[position:position + 8])
        if kind == b"tRNS":
            return True
        if kind == b"IDAT":  # tRNS has to come before the pixels.
            return False
        position += length + 12
    return False


def problems(folder: Path, required: list[str]) -> list[str]:
    """Check every PNG in the folder, and that each required device has at least one."""
    found = []
    counts = dict.fromkeys(SIZES, 0)
    for path in sorted(folder.glob("*.png")):
        device = next((name for name in SIZES if path.stem.endswith(name)), None)
        if device is None:
            found.append(f"{path.name}: the name doesn't end in {', '.join(SIZES)}")
            continue
        counts[device] += 1
        png = path.read_bytes()
        if png[:8] != b"\x89PNG\r\n\x1a\n" or len(png) < 26:
            found.append(f"{path.name}: not a PNG")
            continue
        width, height, depth = struct.unpack(">IIB", png[16:25])
        if (width, height) not in SIZES[device]:
            found.append(f"{path.name}: {width} x {height} isn't an accepted size")
        if is_transparent(png):
            found.append(f"{path.name}: has transparency")
        if depth != 8:
            found.append(f"{path.name}: {depth} bits per channel")
    for device, count in counts.items():
        if count > LIMIT or (count == 0 and device in required):
            found.append(f"{device}: {count} screenshots, but it needs 1 to {LIMIT}")
    if not any(counts.values()) and not found:
        found.append(f"{folder} has no screenshots")
    if not found:
        print("App Store sizes OK: " + ", ".join(f"{count} {name}" for name, count in counts.items() if count))
    return found


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Check App Store screenshots. By default, every device needs some.")
    parser.add_argument("folder", type=Path)
    parser.add_argument("--device", action="append", choices=list(SIZES), help="require only this device (repeatable)")
    parser.add_argument("--partial", action="store_true", help="don't require any particular device")
    options = parser.parse_args()
    issues = problems(options.folder, [] if options.partial else options.device or list(SIZES))
    print("\n".join(issues), file=sys.stderr, end="\n" if issues else "")
    sys.exit(1 if issues else 0)
