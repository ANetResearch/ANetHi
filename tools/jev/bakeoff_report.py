"""汇总 runs/<bb>/bakeoff/results*.jsonl -> runs/bakeoff/report.md，并按规则挑选配置。

规则（任务书）：在满足体积目标（int8 <= 130 MB 或 int4 <= 80 MB）的配置里，取与最佳 macro-F1 相差 <= 1.5 点的
最小者；Apache-2.0/MIT 许可在相差 <= 0.5 点内优先。Qwen3-1.7B 只作上限（不满足体积）。
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from jevlib import BACKBONES, MODES, RUNS


def load(tag):
    rows = []
    for bb in BACKBONES:
        p = RUNS / bb / "bakeoff" / f"results{tag}.jsonl"
        if p.exists():
            rows += [json.loads(l) for l in open(p)]
    return rows


def fits(r):
    return r["size_mb"]["int8"] <= 130 or r["size_mb"]["int4"] <= 80


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tag", default="")
    ap.add_argument("--out", default=str(RUNS / "bakeoff" / "report.md"))
    a = ap.parse_args()
    rows = load(a.tag)
    rows.sort(key=lambda r: (r["bb"], r["mode"], r["cut"]))
    L = ["# bake-off", "", "val = 10% grouped hold-out of the generated data (never the gold set). size = estimated package size with the pruned vocabulary "
         "(embedding + transformer linear weights + heads; int8 per-channel, int4 block 32 with fp16 scales).", "",
         "| backbone | cut | mode | macro-F1 | where | affirm | " + " | ".join(MODES) + " | params M | int8 MB | int4 MB | fits | max act |",
         "|---|---:|---|---:|---:|---:|" + "---:|" * len(MODES) + "---:|---:|---:|---|---:|"]
    for r in rows:
        pc = r["per_class_f1"]
        wa = "-" if r["where_acc"] is None else f"{r['where_acc']:.3f}"
        aa = "-" if r["affirm_acc"] is None else f"{r['affirm_acc']:.3f}"
        L.append(f"| {r['bb']} | {r['cut']} | {r['mode']} | {r['macro_f1']:.4f} | {wa} | {aa} | " + " | ".join(f"{pc[m]:.3f}" for m in MODES)
                 + f" | {r['params_M']:.0f} | {r['size_mb']['int8']:.0f} | {r['size_mb']['int4']:.0f} | {'yes' if fits(r) else 'no'} | {r.get('max_abs_act', 0):.0f} |")
    ok = [r for r in rows if fits(r) and r["bb"] != "qwen3-1.7b"]
    L += [""]
    if ok:
        best = max(r["macro_f1"] for r in ok)
        within = [r for r in ok if r["macro_f1"] >= best - 0.015]
        within.sort(key=lambda r: (r["size_mb"]["int4"], -r["macro_f1"]))
        L += [f"Best size-feasible macro-F1: {best:.4f}. Within 1.5 points of it (smallest first):", ""]
        for r in within[:8]:
            L.append(f"- {r['bb']} cut={r['cut']} {r['mode']}: F1 {r['macro_f1']:.4f}, int8 {r['size_mb']['int8']:.0f} MB, int4 {r['size_mb']['int4']:.0f} MB")
    best_all = max(rows, key=lambda r: r["macro_f1"]) if rows else None
    if best_all:
        L += ["", f"Best overall (upper bound, any size): {best_all['bb']} cut={best_all['cut']} {best_all['mode']} F1 {best_all['macro_f1']:.4f}"]
    Path(a.out).parent.mkdir(parents=True, exist_ok=True)
    Path(a.out).write_text("\n".join(L) + "\n")
    print("\n".join(L))


if __name__ == "__main__":
    main()
