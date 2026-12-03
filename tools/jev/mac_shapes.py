"""Mac 上比较 Core ML 形状策略的延迟（MODEL-V2：调查 cpuAndGPU 在枚举形状下 85 ms 的异常）。

  python mac_shapes.py --dir <shapes dir with enum/fixedN/range/multi/enumfine .mlpackage> --ids gold.jsonl --pad-id 0 --out shapes-lat.json
                       [--variants enum fixed range multi enumfine] [--units cpu_only cpu_and_gpu cpu_and_ne all] [--n 200]

每个 (变体, 计算单元) 报告:
  load_s        MLModel(...) 构造耗时
  first_ms      每个形状的第一次 predict（编译/特化成本）
  steady[L]     单一形状反复预测的 p50/p90（40 次，预热 5 次）
  mixed         真实长度分布（gold 的 ids，随机顺序，相邻请求形状常常不同）的 p50/p90/mean，另按桶分列
"""
from __future__ import annotations

import argparse
import json
import random
import statistics
import time
from pathlib import Path

import numpy as np
import coremltools as ct

UNITS = {"cpu_only": ct.ComputeUnit.CPU_ONLY, "cpu_and_ne": ct.ComputeUnit.CPU_AND_NE,
         "cpu_and_gpu": ct.ComputeUnit.CPU_AND_GPU, "all": ct.ComputeUnit.ALL}
BUCKETS = [64, 128, 256]


def bucket(n, buckets):
    return next(b for b in buckets if b >= n)


def feed(ids, L, pad_id):
    a = np.full((1, L), pad_id, dtype=np.int32)
    m = np.zeros((1, L), dtype=np.int32)
    a[0, L - len(ids):] = ids
    m[0, L - len(ids):] = 1
    return {"input_ids": a, "attention_mask": m}


class Variant:
    """name -> 一个 predict(ids) 可调用对象；负责把 ids 按该策略填充/分发。"""

    def __init__(self, name, d, units, pad_id):
        self.name, self.pad_id = name, pad_id
        cu = UNITS[units]
        t0 = time.perf_counter()
        if name == "fixed":
            self.models = {L: ct.models.MLModel(str(d / f"fixed{L}.mlpackage"), compute_units=cu) for L in BUCKETS}
        elif name == "multi":
            self.models = {L: ct.models.MLModel(str(d / "multi.mlpackage"), compute_units=cu, function_name=f"L{L}") for L in BUCKETS}
        elif name == "enum":
            self.m = ct.models.MLModel(str(d / "enum.mlpackage"), compute_units=cu)
            self.buckets = BUCKETS
        elif name == "enumfine":
            self.m = ct.models.MLModel(str(d / "enumfine.mlpackage"), compute_units=cu)
            self.buckets = [32, 64, 96, 128, 192, 256]
        elif name == "range":
            self.m = ct.models.MLModel(str(d / "range.mlpackage"), compute_units=cu)
        else:
            raise ValueError(name)
        self.load_s = time.perf_counter() - t0

    def shape_for(self, n):
        if self.name in ("fixed", "multi"):
            return bucket(n, BUCKETS)
        if self.name == "range":
            return max(16, n)
        return bucket(n, self.buckets)

    def predict(self, ids, L=None):
        L = L or self.shape_for(len(ids))
        x = feed(ids, L, self.pad_id)
        m = self.models[L] if self.name in ("fixed", "multi") else self.m
        return m.predict(x)


def pct(xs, p):
    s = sorted(xs)
    return s[min(len(s) - 1, int(p * (len(s) - 1)))]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", required=True)
    ap.add_argument("--ids", required=True)
    ap.add_argument("--pad-id", type=int, default=0)
    ap.add_argument("--out", required=True)
    ap.add_argument("--variants", nargs="+", default=["enum", "fixed", "range", "multi", "enumfine"])
    ap.add_argument("--units", nargs="+", default=["cpu_only", "cpu_and_gpu", "cpu_and_ne"])
    ap.add_argument("--n", type=int, default=200)
    a = ap.parse_args()
    d = Path(a.dir)
    rows = [json.loads(l)["ids"] for l in open(a.ids)]
    rows = [r[:256] for r in rows]
    rng = random.Random(7)
    seq = [rng.choice(rows) for _ in range(a.n)]
    res = {"n_rows": len(rows), "len_p50": statistics.median(len(r) for r in rows), "len_p90": pct([len(r) for r in rows], 0.9)}
    for v in a.variants:
        if v == "fixed" and not (d / "fixed64.mlpackage").exists():
            continue
        if v != "fixed" and not (d / f"{v}.mlpackage").exists():
            continue
        for u in a.units:
            key = f"{v}/{u}"
            try:
                var = Variant(v, d, u, a.pad_id)
                r = {"load_s": round(var.load_s, 2), "first_ms": {}, "steady": {}}
                # 第一次调用（每个形状）
                for L in BUCKETS:
                    ids = list(range(100, 100 + L - 4))
                    Ls = var.shape_for(len(ids))
                    t0 = time.perf_counter()
                    var.predict(ids, Ls)
                    r["first_ms"][str(L)] = round((time.perf_counter() - t0) * 1000, 1)
                for L in BUCKETS:
                    ids = [int(x) for x in np.random.RandomState(L).randint(100, 5000, L - 4)]
                    Ls = var.shape_for(len(ids))
                    for _ in range(5):
                        var.predict(ids, Ls)
                    ts = []
                    for _ in range(40):
                        t0 = time.perf_counter()
                        var.predict(ids, Ls)
                        ts.append((time.perf_counter() - t0) * 1000)
                    r["steady"][str(L)] = {"p50": round(statistics.median(ts), 2), "p90": round(pct(ts, 0.9), 2)}
                for ids in seq[:8]:
                    var.predict(ids)
                ts, by = [], {}
                for ids in seq:
                    Ls = var.shape_for(len(ids))
                    t0 = time.perf_counter()
                    var.predict(ids)
                    dt = (time.perf_counter() - t0) * 1000
                    ts.append(dt)
                    by.setdefault(Ls, []).append(dt)
                r["mixed"] = {"p50": round(statistics.median(ts), 2), "p90": round(pct(ts, 0.9), 2), "mean": round(statistics.mean(ts), 2),
                              "max": round(max(ts), 1), "by_shape": {str(k): {"n": len(x), "p50": round(statistics.median(x), 2)} for k, x in sorted(by.items())}}
                res[key] = r
                print(key, json.dumps(r), flush=True)
            except Exception as e:  # noqa: BLE001
                res[key] = {"error": f"{type(e).__name__}: {str(e)[:300]}"}
                print(key, res[key], flush=True)
            json.dump(res, open(a.out, "w"), indent=1)


if __name__ == "__main__":
    main()
