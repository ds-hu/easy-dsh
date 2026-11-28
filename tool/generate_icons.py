#!/usr/bin/env python3
"""Generate every platform app icon from the official DeepSeek Harness mark.

The master image in ``tool/icons/icon-master.png`` is the whale app icon that
DeepSeek Harness ships for macOS (MIT licensed, see NOTICE). Everything else is
derived from it so the app carries one mark everywhere:

* iOS icons must be opaque and square; the system applies the corner mask.
* Android launcher icons are opaque squares that the launcher masks.
* macOS keeps the plate's own rounded shape and shadow.
* Windows and Linux take the mark with transparency.

Run from the repository root:

    python3 tool/generate_icons.py
"""

from __future__ import annotations

import os
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MASTER = os.path.join(ROOT, "tool", "icons", "icon-master.png")

ANDROID = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}

IOS = {
    "Icon-App-20x20@1x.png": 20,
    "Icon-App-20x20@2x.png": 40,
    "Icon-App-20x20@3x.png": 60,
    "Icon-App-29x29@1x.png": 29,
    "Icon-App-29x29@2x.png": 58,
    "Icon-App-29x29@3x.png": 87,
    "Icon-App-40x40@1x.png": 40,
    "Icon-App-40x40@2x.png": 80,
    "Icon-App-40x40@3x.png": 120,
    "Icon-App-60x60@2x.png": 120,
    "Icon-App-60x60@3x.png": 180,
    "Icon-App-76x76@1x.png": 76,
    "Icon-App-76x76@2x.png": 152,
    "Icon-App-83.5x83.5@2x.png": 167,
    "Icon-App-1024x1024@1x.png": 1024,
}

MACOS = {
    "app_icon_16.png": 16,
    "app_icon_32.png": 32,
    "app_icon_64.png": 64,
    "app_icon_128.png": 128,
    "app_icon_256.png": 256,
    "app_icon_512.png": 512,
    "app_icon_1024.png": 1024,
}


def plate_box(master: Image.Image) -> tuple[int, int, int, int]:
    """The opaque plate's bounding box, which excludes the drop shadow."""
    alpha = master.getchannel("A").point(lambda value: 255 if value >= 250 else 0)
    box = alpha.getbbox()
    if box is None:
        raise SystemExit("the master icon has no opaque plate")
    return box


# The plate's base fill, from the official icon's SVG (``fill="#FBFBFB"``).
# Outside the plate's rounded corners the master is transparent; flattening
# onto this colour keeps the corners invisible rather than black.
PLATE_COLOR = (251, 251, 251, 255)


def full_bleed(master: Image.Image, box: tuple[int, int, int, int], size: int) -> Image.Image:
    """The plate cropped square and scaled to fill the canvas, opaque."""
    plate = master.crop(box).convert("RGBA")
    canvas = Image.new("RGBA", (size, size), PLATE_COLOR)
    canvas.alpha_composite(plate.resize((size, size), Image.LANCZOS))
    return canvas.convert("RGB")


def rounded(master: Image.Image, size: int) -> Image.Image:
    """The plate with its own corners and shadow, downscaled."""
    return master.resize((size, size), Image.LANCZOS)


def write(image: Image.Image, path: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    image.save(path)
    print(os.path.relpath(path, ROOT))


def main() -> int:
    if not os.path.exists(MASTER):
        print(f"missing master icon: {MASTER}", file=sys.stderr)
        return 1
    master = Image.open(MASTER).convert("RGBA")
    box = plate_box(master)

    for folder, size in ANDROID.items():
        path = os.path.join(
            ROOT,
            "android",
            "app",
            "src",
            "main",
            "res",
            folder,
            "ic_launcher.png",
        )
        write(full_bleed(master, box, size), path)

    ios_dir = os.path.join(
        ROOT,
        "ios",
        "Runner",
        "Assets.xcassets",
        "AppIcon.appiconset",
    )
    for name, size in IOS.items():
        write(full_bleed(master, box, size), os.path.join(ios_dir, name))

    macos_dir = os.path.join(
        ROOT,
        "macos",
        "Runner",
        "Assets.xcassets",
        "AppIcon.appiconset",
    )
    for name, size in MACOS.items():
        write(rounded(master, size), os.path.join(macos_dir, name))

    ico_sizes = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
    ico = rounded(master, 256)
    ico_path = os.path.join(ROOT, "windows", "runner", "resources", "app_icon.ico")
    os.makedirs(os.path.dirname(ico_path), exist_ok=True)
    ico.save(ico_path, format="ICO", sizes=ico_sizes)
    print(os.path.relpath(ico_path, ROOT))

    linux_dir = os.path.join(ROOT, "linux", "packaging")
    for size in (256, 512):
        name = f"io.github.dshu.easy_dsh-{size}.png"
        write(rounded(master, size), os.path.join(linux_dir, name))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
