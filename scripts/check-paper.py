#!/usr/bin/env python3
"""A11 paper ratio (docs/design/ux-v4/31-cards-spec.md 6.2): the share of "paper" pixels on Home between the top bar and the composer.

Usage: scripts/check-paper.py <png> [--top <px>] [--bottom <px>] [--min 0.60]

Paper = a pixel whose R, G and B are each within 6 of the page background, sampled at the band's top-left corner.
Card pixels count as non-paper (the watercolor paper inside a picture is not the page). Prints the ratio; exits 1 below --min.
Defaults for the band, in screen points scaled to the image: top = safe top + 44 pt top bar, bottom = the composer top
(home indicator 34 + composer rest 56 + chrome 16). The safe top is 47 pt on 428-wide phones and 50 pt on 375 / 390 notch phones.
"""
import argparse
import sys

from PIL import Image


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("png")
    ap.add_argument("--top", type=int, help="band top in pixels")
    ap.add_argument("--bottom", type=int, help="band bottom in pixels")
    ap.add_argument("--min", type=float, default=0.60)
    ap.add_argument("--tolerance", type=int, default=6)
    a = ap.parse_args()

    im = Image.open(a.png).convert("RGB")
    w, h = im.size
    # Screenshot width -> points (the 13 mini renders 1080 px for 375 pt, scale 2.88).
    pts_w = {1284: 428, 1290: 430, 1320: 440, 1206: 402, 1179: 393, 1170: 390, 1125: 375, 1080: 375, 750: 375, 828: 414}.get(w, w / 3)
    scale = w / pts_w
    safe_top = 47 if pts_w >= 420 else (50 if pts_w >= 370 and h / scale >= 800 else 20)
    safe_bottom = 34 if h / scale >= 800 else 0
    top = a.top if a.top is not None else int((safe_top + 44) * scale)
    bottom = a.bottom if a.bottom is not None else int(h - (safe_bottom + 56 + 16) * scale)
    if not 0 <= top < bottom <= h:
        print(f"check-paper: bad band {top}..{bottom} for {w}x{h}")
        return 2

    bg = im.getpixel((0, top))
    t = a.tolerance
    band = im.crop((0, top, w, bottom))
    total = band.width * band.height
    paper = 0
    pixels = band.get_flattened_data() if hasattr(band, "get_flattened_data") else band.getdata()
    for r, g, b in pixels:
        if abs(r - bg[0]) <= t and abs(g - bg[1]) <= t and abs(b - bg[2]) <= t:
            paper += 1
    ratio = paper / total if total else 0
    ok = ratio >= a.min
    name = a.png.rsplit("/", 1)[-1]
    print(f"check-paper: {'ok' if ok else 'FAIL'} {name}  paper={ratio:.1%} (min {a.min:.0%}) band={top}..{bottom}px bg=#{bg[0]:02X}{bg[1]:02X}{bg[2]:02X}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
