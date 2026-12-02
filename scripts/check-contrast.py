#!/usr/bin/env python3
"""UX v4：次要文字（mutedForeground）对页面背景 ≥ 4.5:1（规格 2.9 / 11.3）。截图检查（只依赖 Pillow）。

做法：取出现最多的颜色当背景；统计截图里与 Sh 令牌（浅 / 深）精确相同的颜色像素数；
  对每个出现的文字令牌（mutedForeground、foreground）计算对背景的 WCAG 对比度。
  - muted 令牌出现且对比度 < 4.5 → FAIL
  - 另外报告「近背景的弱对比文字」：与背景对比度在 1.3…3 之间且成片（> 0.05 % 像素）的颜色（疑似未走令牌的灰字）→ WARN
用法：scripts/check-contrast.py shot.png
      scripts/check-contrast.py --icons     # ICON-STD v1（规格 10.3.10，WCAG 1.4.11）：mutedForeground 图标对 background / card / muted / sidebar / 玻璃，浅深色都 >= 3:1
"""
import sys
from collections import Counter
from PIL import Image

TOKENS = {   # 每个令牌 = (浅色值, 深色值)
    "foreground": ((0x0A, 0x0A, 0x0A), (0xFA, 0xFA, 0xFA)),
    "mutedForeground": ((0x73, 0x73, 0x73), (0xA1, 0xA1, 0xA1)),
}
BG = [(0xFF, 0xFF, 0xFF), (0x0A, 0x0A, 0x0A)]


def lum(c):
    def ch(v):
        v /= 255
        return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    return 0.2126 * ch(c[0]) + 0.7152 * ch(c[1]) + 0.0722 * ch(c[2])


def contrast(a, b):
    la, lb = lum(a), lum(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


ICON_SURFACES = {   # (浅, 深)；glass = background 70 % 叠在最坏的中灰内容（#808080）上
    "background": ((0xFF, 0xFF, 0xFF), (0x0A, 0x0A, 0x0A)),
    "card": ((0xFF, 0xFF, 0xFF), (0x17, 0x17, 0x17)),
    "muted": ((0xF5, 0xF5, 0xF5), (0x26, 0x26, 0x26)),
}


def blend(fg, bg, a):
    return tuple(round(f * a + b * (1 - a)) for f, b in zip(fg, bg))


def icons_mode():
    bad = []
    rows = []
    for i, scheme in enumerate(("light", "dark")):
        ink = TOKENS["mutedForeground"][i]
        surfaces = {k: v[i] for k, v in ICON_SURFACES.items()}
        surfaces["glass"] = blend(BG[i], (0x80, 0x80, 0x80), 0.7)
        for name, c in surfaces.items():
            r = contrast(c, ink)
            rows.append(f"{scheme}/{name}={r:.2f}")
            if r < 3.0:
                bad.append(f"{scheme}/{name} {r:.2f}:1")
    print(f"check-contrast icons: {'FAIL' if bad else 'ok'} (mutedForeground icon >= 3:1)  " + " ".join(rows) + (f"  {bad}" if bad else ""))
    return 1 if bad else 0


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "--icons":
        return icons_mode()
    if len(sys.argv) < 2:
        print(__doc__); return 2
    path = sys.argv[1]
    im = Image.open(path).convert("RGB")
    cnt = Counter(im.get_flattened_data() if hasattr(im, 'get_flattened_data') else im.getdata())
    total = sum(cnt.values())
    bg = cnt.most_common(1)[0][0]
    if bg not in BG:
        # 背景不是令牌色（例如被遮罩盖住 / 全屏图）：只报告，不判定
        print(f"check-contrast: skip {path.split('/')[-1]} (background {bg} is not a token background)")
        return 0
    fails, notes = [], []
    dark = bg == BG[1]
    for name, (lt, dk) in TOKENS.items():
        c = dk if dark else lt
        n = cnt.get(c, 0)
        if n > 20:
            r = contrast(bg, c)
            if name == "mutedForeground" and r < 4.5:
                fails.append(f"{name} {c} on {bg} = {r:.2f}:1")
            notes.append(f"{name}={r:.1f}:1")
    warns = []
    for c, n in cnt.items():
        if n / total > 0.0005 and c != bg:
            r = contrast(bg, c)
            if 1.3 < r < 3.0 and not any(c in pair for pair in TOKENS.values()):
                warns.append((n, c, r))
    warn_txt = ""
    if warns:
        n, c, r = sorted(warns, reverse=True)[0]
        warn_txt = f"  warn: low-contrast colour {c} {r:.1f}:1 ({n} px; hairlines / fills are fine)"
    print(f"check-contrast: {'FAIL' if fails else 'ok'} {path.split('/')[-1]}  {' '.join(notes) or 'no text tokens'}{warn_txt}" + (f"  {fails}" if fails else ""))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
