"""合并 mac_shapes.py 的结果（每个 (variant, units) 一个 json）并渲染 markdown 表。
python shapes_report.py <dir with lat-*.json> [--out shapes.md] [--merged shapes-lat.json]"""
from __future__ import annotations

import argparse
import glob
import json
import os

NOTE = {
    "enum": "EnumeratedShapes [64,128,256] (one package, shape switch at run time)",
    "enumfine": "EnumeratedShapes [32,64,96,128,192,256]",
    "fixed": "three separate static-shape packages (3 x 91 MB on disk)",
    "multi": "ONE package, three static functions L64/L128/L256, weights shared (91 MB)",
    "range": "RangeDim 16..256 (no padding to buckets)",
}
UNITS = ("cpu_only", "cpu_and_gpu", "cpu_and_ne", "all")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dir")
    ap.add_argument("--out")
    ap.add_argument("--merged")
    a = ap.parse_args()
    res = {}
    for f in sorted(glob.glob(os.path.join(a.dir, "lat-*.json"))):
        d = json.load(open(f))
        for k, v in d.items():
            if "/" in k:
                res[k] = v
    if a.merged:
        json.dump(res, open(a.merged, "w"), indent=1)
    L = ["| strategy | units | load s | first call 64 / 128 / 256 (ms) | steady p50 L=64 / 128 / 256 (ms) | mixed lengths p50 / p90 / mean (ms) |", "|---|---|---:|---|---|---|"]
    for v in ("enum", "enumfine", "fixed", "multi", "range"):
        for u in UNITS:
            r = res.get(f"{v}/{u}")
            if r is None:
                continue
            if "error" in r:
                L.append(f"| {v} | {u} | - | - | - | failed: {r['error'][:80]} |")
                continue
            fm = r["first_ms"]
            st = r["steady"]
            mx = r["mixed"]
            L.append(f"| {v} | {u} | {r['load_s']} | {fm['64']} / {fm['128']} / {fm['256']} | {st['64']['p50']} / {st['128']['p50']} / {st['256']['p50']} | {mx['p50']} / {mx['p90']} / {mx['mean']} |")
    txt = "\n".join(L)
    if a.out:
        open(a.out, "w").write(txt + "\n")
    print(txt)


if __name__ == "__main__":
    main()
