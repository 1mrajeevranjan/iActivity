#!/usr/bin/env python3
"""Draws the DMG installer window background from the MishoraStudio mark.

    python3 Packaging/make_dmg_background.py [app name]   (default: Chaotic Fingers)

Writes dmg-background.png (1x) and dmg-background@2x.png next to this file;
script/package.sh combines them into one HiDPI TIFF. The design and the mark come
from shiftOS. The window size below must match script/package.sh. Needs numpy and
Pillow; the PNGs are committed, so packaging itself does not.
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
W, H = 640, 400                 # Finder window content, points
S = 2                           # draw at 2x, downsample for 1x

# The mark's own colours, top to bottom along the glow.
BRAND_STOPS = [(0.00, (25, 200, 255)), (0.30, (47, 107, 255)), (0.55, (155, 59, 255)),
               (0.78, (255, 61, 154)), (1.00, (255, 138, 61))]


def gradient(t: np.ndarray) -> np.ndarray:
    """Brand colour at positions t in 0...1, shape (..., 3) in 0...1."""
    stops = np.array([s for s, _ in BRAND_STOPS])
    colours = np.array([c for _, c in BRAND_STOPS], dtype=np.float32) / 255
    return np.stack([np.interp(t, stops, colours[:, i]) for i in range(3)], axis=-1)


def font(size: int, weight: str) -> ImageFont.FreeTypeFont:
    face = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", size)
    try:
        face.set_variation_by_name(weight)
    except (OSError, ValueError):
        pass  # the default weight still reads fine
    return face


def background(mark: Image.Image, app_name: str) -> Image.Image:
    w, h = W * S, H * S
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    t = y / h
    # The white panel's left edge bulges toward the middle, like a page
    # turning toward Applications.
    edge = (280 + 70 * np.sin(np.pi * t) - 20 * t) * S
    d = (w - x) - edge
    inside = np.clip(d / (1.5 * S) + 0.5, 0, 1)          # antialiased edge
    glow = inside * (0.50 * np.exp(-d / (46 * S)) + 0.07 * np.exp(-d / (320 * S)))
    tint = gradient(np.clip(t * 0.9 + 0.05, 0, 1))
    pixels = 1 - glow[..., None] * (1 - tint)            # white blended toward the brand
    canvas = Image.fromarray((pixels * 255).astype(np.uint8), "RGB").convert("RGBA")
    draw = ImageDraw.Draw(canvas)

    # Brand lockup, top right.
    logo = mark.resize((round(mark.width * 26 * S / mark.height), 26 * S), Image.LANCZOS)
    brand, brand_font = "MishoraStudio", font(15 * S, "Semibold")
    text_x = w - 24 * S - round(draw.textlength(brand, font=brand_font))
    canvas.alpha_composite(logo, (text_x - 9 * S - logo.width, 22 * S))
    draw.text((text_x, 22 * S + 13 * S), brand, font=brand_font, fill=(60, 60, 67, 255), anchor="lm")

    draw.text((W * S // 2, 352 * S), f"Drag {app_name} to Applications to install",
              font=font(13 * S, "Regular"), fill=(110, 110, 115, 255), anchor="mm")
    return canvas.convert("RGB")


def main() -> None:
    app_name = sys.argv[1] if len(sys.argv) > 1 else "Chaotic Fingers"
    mark = Image.open(HERE / "mishora-mark.png").convert("RGBA")
    art = background(mark, app_name)
    art.save(HERE / "dmg-background@2x.png", dpi=(144, 144))
    art.resize((W, H), Image.LANCZOS).save(HERE / "dmg-background.png", dpi=(72, 72))


if __name__ == "__main__":
    main()
