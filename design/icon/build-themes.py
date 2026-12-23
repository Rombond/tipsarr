#!/usr/bin/env python3
"""Builds the themed app icons of both apps from design/icon/themes (one SVG per id in themes.json).

Needs rsvg-convert and ImageMagick. Run from anywhere: python3 design/icon/build-themes.py
Adding an icon also needs: its strings (locales/*/mobile.json, m.icon.theme.<id>), its case in AppIconPicker.swift and its name in
ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES, its entry in SettingsPickers.kt and its activity-alias in AndroidManifest.xml.
"""
import json
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
THEMES = ROOT / "design/icon/themes"
CATALOG = ROOT / "ios/Tipsarr/Tipsarr/Assets.xcassets"
RES = ROOT / "android/app/src/main/res"

ICONSET = """{
  "images" : [ { "filename" : "%s", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" } ],
  "info" : { "author" : "xcode", "version" : 1 }
}
"""
IMAGESET = """{
  "images" : [ { "filename" : "%s", "idiom" : "universal" } ],
  "info" : { "author" : "xcode", "version" : 1 }
}
"""
ADAPTIVE = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_icon_%s" />
    <foreground android:drawable="@android:color/transparent" />
</adaptive-icon>
"""


def run(*args, data=None):
    return subprocess.run([str(a) for a in args], input=data, stdout=subprocess.PIPE, check=True).stdout


def build(icon):
    suffix = "".join(part.capitalize() for part in icon.split("_"))
    svg = THEMES / f"{icon}.svg"
    full = run("rsvg-convert", "-w", 1024, "-h", 1024, svg)

    iconset = CATALOG / f"AppIcon{suffix}.appiconset"
    iconset.mkdir(exist_ok=True)
    # The App Store refuses an icon with an alpha channel.
    run("magick", "png:-", "-alpha", "off", "-strip", "-define", "png:compression-level=9", f"png24:{iconset / f'{icon}.png'}", data=full)
    (iconset / "Contents.json").write_text(ICONSET % f"{icon}.png")

    imageset = CATALOG / f"IconPreview{suffix}.imageset"
    imageset.mkdir(exist_ok=True)
    run("magick", "png:-", "-alpha", "off", "-resize", "192x192", "-strip", f"png24:{imageset / f'{icon}.png'}", data=full)
    (imageset / "Contents.json").write_text(IMAGESET % f"{icon}.png")

    # Launchers show the middle 72 dp of the 108 dp layer: the drawing fills exactly that and its edge colours the rest.
    drawables = RES / "drawable-nodpi"
    run("magick", "png:-", "-alpha", "off", "-resize", "432x432", "-virtual-pixel", "edge", "-set", "option:distort:viewport", "648x648-108-108",
        "-distort", "SRT", "0", "+repage", "-strip", "-quality", "90", drawables / f"ic_icon_{icon}.webp", data=full)
    run("magick", "png:-", "-alpha", "off", "-resize", "192x192", "-strip", "-quality", "88", drawables / f"ic_iconpreview_{icon}.webp", data=full)
    (RES / "mipmap-anydpi-v26" / f"ic_launcher_{icon}.xml").write_text(ADAPTIVE % icon)


if __name__ == "__main__":
    icons = [theme["id"] for theme in json.loads((THEMES / "themes.json").read_text())]
    with ThreadPoolExecutor(6) as pool:
        list(pool.map(build, icons))
    print(f"{len(icons)} icons built")
