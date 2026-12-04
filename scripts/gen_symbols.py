#!/usr/bin/env python3
"""Lucide SVG -> SF Symbols template (.symbolset) for ControlWidget icons (design ux-v2 D1).

SF Symbols templates need filled outlines, not strokes, so each stroked primitive is
flattened to a polyline and every segment becomes a round-capped "capsule" polygon (all
wound the same way so the nonzero fill unions them). Weights are real: Ultralight / Regular /
Black use different stroke widths.  Usage: scripts/gen_symbols.py
Output: Extensions/Widgets/Symbols.xcassets/<name>.symbolset/{Contents.json,<name>.svg}
"""
import json, math, os, re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Extensions/Widgets/Symbols.xcassets")
SRC = [os.path.join(ROOT, "Assets/icons/lucide"), os.path.join(ROOT, "Extensions/Widgets/SymbolSources")]
SYMBOLS = {"hi.mic": "mic", "hi.stop": "square", "hi.monitor-play": "monitor-play", "hi.pen-line": "pen-line", "hi.lock": "lock", "hi.lock-open": "lock-open", "hi.audio-lines": "audio-lines"}

def find(name):
    for d in SRC:
        p = os.path.join(d, name + ".svg")
        if os.path.exists(p): return p
    raise SystemExit("missing " + name)

def num(s): return [float(x) for x in re.findall(r"-?\d*\.?\d+(?:e-?\d+)?", s)]

def arc_pts(x1, y1, rx, ry, phi, fa, fs, x2, y2, n=14):
    if rx == 0 or ry == 0: return [(x2, y2)]
    rx, ry = abs(rx), abs(ry); p = math.radians(phi); c, s = math.cos(p), math.sin(p)
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    x1p, y1p = c * dx + s * dy, -s * dx + c * dy
    lam = x1p**2 / rx**2 + y1p**2 / ry**2
    if lam > 1: rx *= math.sqrt(lam); ry *= math.sqrt(lam)
    num_ = rx**2 * ry**2 - rx**2 * y1p**2 - ry**2 * x1p**2
    den = rx**2 * y1p**2 + ry**2 * x1p**2
    k = math.sqrt(max(0, num_ / den)) * (-1 if fa == fs else 1)
    cxp, cyp = k * rx * y1p / ry, -k * ry * x1p / rx
    cx, cy = c * cxp - s * cyp + (x1 + x2) / 2, s * cxp + c * cyp + (y1 + y2) / 2
    ang = lambda ux, uy, vx, vy: math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
    t1 = ang(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
    dt = ang((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
    if not fs and dt > 0: dt -= 2 * math.pi
    if fs and dt < 0: dt += 2 * math.pi
    out = []
    for i in range(1, n + 1):
        t = t1 + dt * i / n
        out.append((c * rx * math.cos(t) - s * ry * math.sin(t) + cx, s * rx * math.cos(t) + c * ry * math.sin(t) + cy))
    return out

def bez(p0, p1, p2, p3, n=12):
    return [tuple((1-t)**3*a + 3*(1-t)**2*t*b + 3*(1-t)*t*t*c + t**3*d for a, b, c, d in zip(p0, p1, p2, p3))
            for t in [i / n for i in range(1, n + 1)]]

def path_polys(d):
    toks = re.findall(r"[MmLlHhVvCcSsQqAaZz]|-?\d*\.?\d+(?:e-?\d+)?", d)
    i = 0; cur = (0, 0); start = (0, 0); polys = []; pl = []; cmd = None; lastc = None
    def rd(n):
        nonlocal i
        v = [float(t) for t in toks[i:i + n]]; i += n; return v
    while i < len(toks):
        if re.match(r"[A-Za-z]", toks[i]): cmd = toks[i]; i += 1
        elif cmd in "Mm": cmd = "L" if cmd == "M" else "l"
        rel = cmd.islower(); C = cmd.upper(); ox, oy = cur if rel else (0, 0)
        if C == "Z":
            if pl: pl.append(start); polys.append((pl, True)); pl = []
            cur = start; lastc = None; continue
        if C == "M":
            if pl: polys.append((pl, False))
            x, y = rd(2); cur = (x + ox, y + oy); start = cur; pl = [cur]; lastc = None
        elif C == "L": x, y = rd(2); cur = (x + ox, y + oy); pl.append(cur); lastc = None
        elif C == "H": x, = rd(1); cur = (x + ox, cur[1]); pl.append(cur); lastc = None
        elif C == "V": y, = rd(1); cur = (cur[0], y + oy); pl.append(cur); lastc = None
        elif C == "C":
            a = rd(6); p1 = (a[0]+ox, a[1]+oy); p2 = (a[2]+ox, a[3]+oy); p3 = (a[4]+ox, a[5]+oy)
            pl += bez(cur, p1, p2, p3); cur = p3; lastc = p2
        elif C == "S":
            a = rd(4); p1 = (2*cur[0]-lastc[0], 2*cur[1]-lastc[1]) if lastc else cur
            p2 = (a[0]+ox, a[1]+oy); p3 = (a[2]+ox, a[3]+oy)
            pl += bez(cur, p1, p2, p3); cur = p3; lastc = p2
        elif C == "A":
            rx, ry, ph, fa, fs, x, y = rd(7); e = (x + ox, y + oy)
            pl += arc_pts(cur[0], cur[1], rx, ry, ph, int(fa), int(fs), e[0], e[1]); cur = e; lastc = None
        else: raise SystemExit("unsupported " + cmd)
    if pl: polys.append((pl, False))
    return polys

def rect_poly(x, y, w, h, rx, ry):
    rx = min(rx or ry or 0, w / 2); ry = min(ry or rx or 0, h / 2)
    if rx == 0: return [(x, y), (x + w, y), (x + w, y + h), (x, y + h), (x, y)]
    pts = []
    for cx, cy, a0 in [(x + w - rx, y + ry, -90), (x + w - rx, y + h - ry, 0), (x + rx, y + h - ry, 90), (x + rx, y + ry, 180)]:
        for k in range(0, 9):
            a = math.radians(a0 + 90 * k / 8); pts.append((cx + rx * math.cos(a), cy + ry * math.sin(a)))
    pts.append(pts[0]); return pts

def load(name):
    s = open(find(name)).read(); polys = []
    for m in re.finditer(r"<path[^>]*?\sd=\"([^\"]+)\"", s): polys += path_polys(m.group(1))
    for m in re.finditer(r"<rect([^>]*)/>", s):
        a = dict(re.findall(r"(\w+)=\"([^\"]+)\"", m.group(1)))
        g = lambda k: float(a.get(k, 0))
        polys.append((rect_poly(g("x"), g("y"), g("width"), g("height"), g("rx"), g("ry")), True))
    return polys

def capsule(p, q, r, k=8):
    # CCW (in y-down screen coords, consistent sign) polygon around segment p-q with round caps.
    ang = math.atan2(q[1] - p[1], q[0] - p[0]); pts = []
    for j in range(k + 1): a = ang - math.pi / 2 + math.pi * j / k; pts.append((q[0] + r * math.cos(a), q[1] + r * math.sin(a)))
    for j in range(k + 1): a = ang + math.pi / 2 + math.pi * j / k; pts.append((p[0] + r * math.cos(a), p[1] + r * math.sin(a)))
    return pts

def outline(polys, scale, ox, oy, sw):
    d = []
    for pl, _ in polys:
        for a, b in zip(pl, pl[1:]):
            if abs(a[0]-b[0]) + abs(a[1]-b[1]) < 1e-6: continue
            c = capsule((a[0]*scale, a[1]*scale), (b[0]*scale, b[1]*scale), sw / 2)
            d.append("M" + " L".join(f"{x+ox:.2f} {y+oy:.2f}" for x, y in c) + " Z")
    return " ".join(d)

# glyph box ~ 80 units for the 24 grid (Small, between Capline 1055.5 and Baseline 1126)
WEIGHTS = [("Ultralight-M", 578.0, 2.4), ("Regular-M", 1424.0, 6.4), ("Black-M", 2270.0, 11.5)]
def make(name, lucide):
    polys = load(lucide); scale = 80 / 24; out = []
    for wname, x0, sw in WEIGHTS:
        # group origin = (x0, 1126) is the baseline-left; glyph centred in 80-unit box above the baseline
        out.append(f'  <g id="{wname}" transform="matrix(1 0 0 1 {x0} 1126)">\n   <path d="{outline(polys, scale, 0, -76, sw)}"/>\n  </g>')
    guides = "".join(
        f'  <line id="left-margin-{w}" x1="{x0 - 4}" y1="1000" x2="{x0 - 4}" y2="1130" stroke="#00AEEF" stroke-width="0.5"/>\n'
        f'  <line id="right-margin-{w}" x1="{x0 + 84}" y1="1000" x2="{x0 + 84}" y2="1130" stroke="#00AEEF" stroke-width="0.5"/>\n'
        for w, x0, _ in WEIGHTS)
    svg = f'''<?xml version="1.0" encoding="UTF-8"?>
<!--Generated by scripts/gen_symbols.py from Lucide (ISC). {lucide}-->
<svg version="1.1" xmlns="http://www.w3.org/2000/svg" width="3300" height="2200">
 <g id="Notes">
  <rect height="2200" width="3300" fill="none"/>
  <line id="Baseline-S" x1="263" x2="3036" y1="696" y2="696" stroke="#27AAE1" stroke-width="0.5"/>
  <line id="Capline-S" x1="263" x2="3036" y1="625.54" y2="625.54" stroke="#27AAE1" stroke-width="0.5"/>
  <line id="Baseline-M" x1="263" x2="3036" y1="1126" y2="1126" stroke="#27AAE1" stroke-width="0.5"/>
  <line id="Capline-M" x1="263" x2="3036" y1="1055.54" y2="1055.54" stroke="#27AAE1" stroke-width="0.5"/>
  <line id="Baseline-L" x1="263" x2="3036" y1="1556" y2="1556" stroke="#27AAE1" stroke-width="0.5"/>
  <line id="Capline-L" x1="263" x2="3036" y1="1485.54" y2="1485.54" stroke="#27AAE1" stroke-width="0.5"/>
 </g>
 <g id="Guides">
{guides} </g>
 <g id="Symbols">
{chr(10).join(out)}
 </g>
</svg>
'''
    d = os.path.join(OUT, name + ".symbolset"); os.makedirs(d, exist_ok=True)
    open(os.path.join(d, name + ".svg"), "w").write(svg)
    json.dump({"info": {"author": "xcode", "version": 1}, "symbols": [{"filename": name + ".svg", "idiom": "universal"}]},
              open(os.path.join(d, "Contents.json"), "w"), indent=2)

os.makedirs(OUT, exist_ok=True)
json.dump({"info": {"author": "xcode", "version": 1}}, open(os.path.join(OUT, "Contents.json"), "w"), indent=2)
for n, l in SYMBOLS.items(): make(n, l)
print("ok", len(SYMBOLS))
