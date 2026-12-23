#!/usr/bin/env python3
"""UX v4：红色只许出现在 logo 与录音点（A10；ia-spec 3.10：未读、等待与就绪点改为中性色）。截图检查（只依赖 Pillow）。

用法：scripts/check-red.py shot.png [--allow-logo] [--max-blob PX] [--max-blobs N]
判定：把「品牌红」像素（R 高、G/B 低）按 8 邻域聚成斑点；
  - 每个斑点的外框不得超过 --max-blob（默认 3x 屏幕下 14 pt 的点 + 抗锯齿 = 60 px；--allow-logo 放宽到 130 px，对应 24 pt 的 logo）；
  - 斑点总数不得超过 --max-blobs（默认 2：logo、录音点各一；ia-spec 3.10 之前为 4）。
输出一行；违规时退出码 1。shots.sh 在图存在时自动调用（失败不阻断，只提示）。
"""
import sys
from PIL import Image


def is_red(p):
    # 品牌红：浅色 #F52717 (245,39,23)，深色 #FF3B2B (255,59,43)。destructive（#E7000B / #FF6467）刻意不命中：它是允许的破坏性按钮色。
    r, g, b = p[0], p[1], p[2]
    return r >= 235 and 25 <= g <= 75 and 8 <= b <= 65


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__); return 2
    path = args[0]
    allow_logo = "--allow-logo" in args
    def opt(name, default):
        return int(args[args.index(name) + 1]) if name in args else default
    max_blob = opt("--max-blob", 130 if allow_logo else 80)   # 80 px = 24 pt logo @3x
    max_blobs = opt("--max-blobs", 2)
    im = Image.open(path).convert("RGB")
    w, h = im.size
    px = im.load()
    red = set()
    for y in range(h):
        for x in range(w):
            if is_red(px[x, y]):
                red.add((x, y))
    seen, blobs = set(), []
    for start in red:
        if start in seen:
            continue
        stack = [start]; seen.add(start)
        x0 = x1 = start[0]; y0 = y1 = start[1]; n = 0
        while stack:
            x, y = stack.pop(); n += 1
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    q = (x + dx, y + dy)
                    if q in red and q not in seen:
                        seen.add(q); stack.append(q)
        if n >= 6 and max(x1 - x0, y1 - y0) >= 7:   # 忽略抗锯齿零星点与 logo 里的细小红点
            blobs.append((x1 - x0 + 1, y1 - y0 + 1, n, x0, y0))
    bad = [b for b in blobs if max(b[0], b[1]) > max_blob]
    ok = not bad and len(blobs) <= max_blobs
    desc = ", ".join(f"{b[0]}x{b[1]}@({b[3]},{b[4]})" for b in sorted(blobs, key=lambda b: -b[2])[:6]) or "none"
    print(f"check-red: {'ok' if ok else 'FAIL'} {path.split('/')[-1]}  blobs={len(blobs)} [{desc}]")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
