#!/usr/bin/env python3
"""Regenerates every app icon from assets/logo.svg (the single source).

Run from the repo root:  python3 assets/generate_icons.py
Requires:  pip install cairosvg pillow

The pipeline follows the one of the sibling app CERETAU (lki1354/lubrain,
assets/generate_icons.py), so the whole app family shares one geometry; see
docs/brand.md. logo.svg is the full app icon: a solid tile with the `#mark`
layer on top. Launcher icons reuse that layer alone, re-centred on their own
canvas, so each platform can apply its own background and corner treatment.

Outputs:
  assets/logo.png                                   1600 px master raster
  assets/logo-mark.svg                              derived: the mark on its own tile
  app/android/app/src/main/res/mipmap-*/ic_launcher.png
  app/android/app/src/main/res/mipmap-*/ic_launcher_{foreground,background}.png
  app/ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png   (square, opaque)
  app/macos/Runner/Assets.xcassets/AppIcon.appiconset/*.png (rounded, inset)
  app/windows/runner/resources/app_icon.ico
  app/linux/packaging/icons/hicolor/<n>x<n>/apps/jouleon.png  (AppImage, desktop entry)
"""
import io
import json
import math
import pathlib
import re

import cairosvg
from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parent.parent
SVG = ROOT / "assets" / "logo.svg"
MARK_SVG = ROOT / "assets" / "logo-mark.svg"
APP = ROOT / "app"

PNG_SIZE = 1600

ANDROID_SIZES = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
# Adaptive icons (API 26+) are 108dp of artwork for 48dp of visible icon.
ADAPTIVE_SIZES = {d: round(s * 108 / 48) for d, s in ANDROID_SIZES.items()}
ICO_SIZES = [16, 24, 32, 48, 64, 128, 256]
# Linux hicolor icon theme sizes (AppImage .DirIcon and desktop entry use the 256 px one).
LINUX_SIZES = [16, 32, 48, 64, 128, 256, 512]

# Geometry of the `#mark` layer within logo.svg's 512x512 viewBox, measured off
# a 4096 px render of the group on its own: its bounding box, and the smallest
# circle enclosing it. Re-measure both whenever the artwork changes.
MARK_BOX = (77.88, 126.12, 430.62, 419.12)  # x0, y0, x1, y1
MARK_CIRCLE = (259.80, 263.46, 209.79)  # cx, cy, r
ARTBOARD = 512.0

# Share of the canvas the mark fills on logo.svg itself; every launcher icon
# reproduces the logo at the proportions it was drawn at.
SQUARE_FILL = max(MARK_BOX[2] - MARK_BOX[0], MARK_BOX[3] - MARK_BOX[1]) / ARTBOARD
# Of an adaptive icon's 108dp only the centre 72dp survive every launcher mask.
ADAPTIVE_SAFE = 72 / 108
ADAPTIVE_FILL = ADAPTIVE_SAFE * SQUARE_FILL
# macOS icons are not masked by the system: the rounded tile is drawn into the
# image at 824 of 1024 px (Apple's macOS icon grid), centred.
MACOS_TILE = 824 / 1024


def _source() -> str:
    return SVG.read_text()


def _layer(svg: str, layer_id: str) -> str:
    """The whole `<g id="...">` element, its own transform included."""
    open_tag = re.search(rf'<g id="{layer_id}"[^>]*>', svg)
    if open_tag is None:
        raise ValueError(f'logo.svg has no <g id="{layer_id}"> layer')
    depth, end = 1, open_tag.end()
    for m in re.finditer(r"<(/?)g\b", svg[open_tag.end():]):
        depth += -1 if m.group(1) else 1
        if depth == 0:
            end = svg.index(">", open_tag.end() + m.end()) + 1
            break
    return svg[open_tag.start():end]


def _tile_fill(svg: str) -> str:
    rect = re.search(r'<rect width="[\d.]+"[^>]*\bfill="([^"]+)"', svg)
    if rect is None:
        raise ValueError("logo.svg has no filled background rect")
    return rect.group(1)


def _corner_radius(svg: str) -> float:
    """logo.svg's corner rounding as a share of its width (21.9 % in the family)."""
    rect = re.search(r'<rect width="([\d.]+)"[^>]*\brx="([\d.]+)"', svg)
    return float(rect.group(2)) / float(rect.group(1))


def _scale(canvas: float, fill: float) -> float:
    x0, y0, x1, y1 = MARK_BOX
    return canvas * fill / max(x1 - x0, y1 - y0)


def _fit(canvas: float, fill: float, offset: float = 0.0) -> str:
    """An SVG transform placing the mark centred in a `canvas`-sized square."""
    x0, y0, x1, y1 = MARK_BOX
    scale = _scale(canvas, fill)
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    return (f"translate({offset + canvas / 2 - scale * cx:.4f} "
            f"{offset + canvas / 2 - scale * cy:.4f}) scale({scale:.6f})")


def _check_adaptive_fit() -> None:
    """The mark has to survive a circular launcher mask (72dp of 108dp)."""
    x0, y0, x1, y1 = MARK_BOX
    cx, cy, r = MARK_CIRCLE
    scale = _scale(108, ADAPTIVE_FILL)
    drift = math.hypot(cx - (x0 + x1) / 2, cy - (y0 + y1) / 2) * scale
    reach = drift + r * scale
    assert reach <= 36, f"mark reaches {reach:.2f}dp of the 36dp the mask keeps"


def mark_svg(canvas: float, fill: float, background: str, tile_share: float = 1.0,
             with_mark: bool = True) -> str:
    """The mark alone, re-centred on its own canvas.

    `background`: "rounded" for a standalone icon, "bleed" for a square opaque
    tile (iOS, Android adaptive background), or "none" (adaptive foreground).
    `tile_share` < 1 draws a smaller rounded tile centred on a transparent
    canvas (macOS). `with_mark=False` leaves the tile alone (the adaptive
    background layer, which must not move the mark when the launcher applies
    parallax to the two layers).
    """
    svg = _source()
    tile = _tile_fill(svg)
    size = canvas * tile_share
    offset = (canvas - size) / 2
    rect = {
        "rounded": f'\n  <rect x="{offset:g}" y="{offset:g}" width="{size:g}" '
                   f'height="{size:g}" rx="{size * _corner_radius(svg):g}" fill="{tile}"/>',
        "bleed": f'\n  <rect width="{canvas:g}" height="{canvas:g}" fill="{tile}"/>',
        "none": "",
    }[background]
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {canvas:g} '
        f'{canvas:g}" width="{canvas:g}" height="{canvas:g}">\n'
        "  <!-- Generated by assets/generate_icons.py from assets/logo.svg."
        " Do not edit. -->"
        f"{rect}\n"
        + (f'  <g transform="{_fit(size, fill, offset)}">'
           f"{_layer(svg, 'mark')}</g>\n" if with_mark else "")
        + "</svg>\n"
    )


def render(source: str | pathlib.Path, size: int) -> Image.Image:
    kwargs = ({"url": str(source)} if isinstance(source, pathlib.Path)
              else {"bytestring": source.encode()})
    png = cairosvg.svg2png(output_width=size, output_height=size, **kwargs)
    return Image.open(io.BytesIO(png)).convert("RGBA")


def _save(image: Image.Image, out: pathlib.Path) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    image.save(out, optimize=True)
    print(out.relative_to(ROOT))


def _appiconset(folder: pathlib.Path, source: str, opaque: bool) -> None:
    """Every image an Xcode AppIcon.appiconset lists, at its pixel size."""
    contents = json.loads((folder / "Contents.json").read_text())
    for entry in contents["images"]:
        name = entry.get("filename")
        if not name:
            continue
        points = float(entry["size"].split("x")[0])
        pixels = round(points * float(entry["scale"].rstrip("x")))
        image = render(source, pixels)
        # The App Store rejects iOS icons with an alpha channel.
        _save(image.convert("RGB") if opaque else image, folder / name)


def main() -> None:
    _save(render(SVG, PNG_SIZE), ROOT / "assets" / "logo.png")

    _check_adaptive_fit()
    MARK_SVG.write_text(mark_svg(500, SQUARE_FILL, "rounded"))
    print(MARK_SVG.relative_to(ROOT))

    foreground = mark_svg(108, ADAPTIVE_FILL, "none")
    background = mark_svg(108, ADAPTIVE_FILL, "bleed", with_mark=False)
    res = APP / "android" / "app" / "src" / "main" / "res"
    for density, size in ANDROID_SIZES.items():
        _save(render(MARK_SVG, size), res / f"mipmap-{density}" / "ic_launcher.png")
        for name, source in (("foreground", foreground), ("background", background)):
            _save(render(source, ADAPTIVE_SIZES[density]),
                  res / f"mipmap-{density}" / f"ic_launcher_{name}.png")

    # iOS masks the corners itself and needs an opaque, full-bleed square.
    ios = mark_svg(1024, SQUARE_FILL, "bleed")
    _appiconset(APP / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset", ios, True)

    macos = mark_svg(1024, SQUARE_FILL, "rounded", MACOS_TILE)
    _appiconset(APP / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset", macos, False)

    ico = APP / "windows" / "runner" / "resources" / "app_icon.ico"
    render(MARK_SVG, 256).save(ico, sizes=[(s, s) for s in ICO_SIZES])
    print(ico.relative_to(ROOT))

    # Linux (freedesktop hicolor theme): the same rounded mark as the Windows icon.
    hicolor = APP / "linux" / "packaging" / "icons" / "hicolor"
    for size in LINUX_SIZES:
        _save(render(MARK_SVG, size), hicolor / f"{size}x{size}" / "apps" / "jouleon.png")


if __name__ == "__main__":
    main()
