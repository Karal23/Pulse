"""Check the actual Pulse bundle as read by iOS and IPA importers."""

import plistlib
import struct
import sys
import zipfile
from pathlib import Path


def check_png(app, name, pixels):
    icon = app / name
    if not icon.is_file():
        raise SystemExit(f"Missing icon: {name}")
    data = icon.read_bytes()
    header = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR" + struct.pack(">IIBB", pixels, pixels, 8, 2)
    if not data.startswith(header):
        raise SystemExit(f"Expected a {pixels}x{pixels} RGB PNG: {name}")


def check_icons(app):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    primary = info.get("CFBundleIcons", {}).get("CFBundlePrimaryIcon", {})
    names = primary.get("CFBundleIconFiles", [])
    sizes = (20, 29, 40, 60)
    if names != [f"AppIcon{size}x{size}" for size in sizes]:
        raise SystemExit(f"Missing or incorrect primary icons: {names}")
    for name, size in zip(names, sizes):
        for scale in (2, 3):
            check_png(app, f"{name}@{scale}x.png", size * scale)

    # Some IPA readers use literal filenames instead of resolving display scales.
    if info.get("CFBundleIconFiles") != ["AppIcon60x60@2x.png", "AppIcon60x60@3x.png"]:
        raise SystemExit("Missing explicit Home Screen filenames")
    if info.get("CFBundleIconFile") != "AppIcon.png":
        raise SystemExit("Missing AppIcon.png declaration")
    check_png(app, "AppIcon.png", 1024)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python3 Scripts/check-icons.py <Pulse.ipa|Pulse.app>")
    path = Path(sys.argv[1])
    if path.is_dir():
        check_icons(path)
    else:
        with zipfile.ZipFile(path) as ipa:
            check_icons(zipfile.Path(ipa, "Payload/Pulse.app/"))
    print(f"{path.name}: iPhone icons OK")
