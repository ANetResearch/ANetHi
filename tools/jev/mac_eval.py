"""在 Mac 上用 coremltools predict（macOS 才有 libcoremlpython）。输入 jsonl 每行 {"id","ids":[...]}，
输出 jsonl 每行 {"id","mode":[7],"where":[2],"affirm":[3]}（原始 logits，未除温度）。

  python mac_eval.py acc  --pkg HiIntent-int8.mlpackage --pad-id N --inp rows.jsonl --out out.jsonl [--units cpu_only] [--multi]
  python mac_eval.py lat  --pkg ... --pad-id N --out lat.json     # 每个计算单元 x 每个形状：p50/p90 毫秒
"""
from __future__ import annotations

import argparse
import json
import statistics
import time

import numpy as np
import coremltools as ct

SHAPES = [64, 128, 256]
UNITS = {"cpu_only": ct.ComputeUnit.CPU_ONLY, "cpu_and_ne": ct.ComputeUnit.CPU_AND_NE,
         "cpu_and_gpu": ct.ComputeUnit.CPU_AND_GPU, "all": ct.ComputeUnit.ALL}


def pad(ids, pad_id):
    L = next(s for s in SHAPES if s >= len(ids))
    a = np.full((1, L), pad_id, dtype=np.int32)
    m = np.zeros((1, L), dtype=np.int32)
    a[0, L - len(ids):] = ids
    m[0, L - len(ids):] = 1
    return a, m


class Multi:
    """多函数包（export_shapes.py multi）：每个形状一个静态函数 L64 / L128 / L256，权重共享。predict 时按输入形状分发。"""

    def __init__(self, pkg, units):
        self.m = {L: ct.models.MLModel(pkg, compute_units=UNITS[units], function_name=f"L{L}") for L in SHAPES}

    def predict(self, x):
        return self.m[x["input_ids"].shape[1]].predict(x)


def load(pkg, units, multi):
    return Multi(pkg, units) if multi else ct.models.MLModel(pkg, compute_units=UNITS[units])


def run(model, ids, pad_id):
    a, m = pad(ids, pad_id)
    o = model.predict({"input_ids": a, "attention_mask": m})
    return {k: np.asarray(o[k], dtype=np.float32).reshape(-1).tolist() for k in ("mode", "where", "affirm")}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["acc", "lat"])
    ap.add_argument("--pkg", required=True)
    ap.add_argument("--pad-id", type=int, required=True)
    ap.add_argument("--inp")
    ap.add_argument("--out", required=True)
    ap.add_argument("--units", default="cpu_only")
    ap.add_argument("--iters", type=int, default=40)
    ap.add_argument("--multi", action="store_true", help="package has one static function per shape (L64/L128/L256)")
    a = ap.parse_args()
    if a.cmd == "acc":
        m = load(a.pkg, a.units, a.multi)
        with open(a.inp) as f, open(a.out, "w") as o:
            for l in f:
                r = json.loads(l)
                o.write(json.dumps({"id": r["id"], **run(m, r["ids"], a.pad_id)}) + "\n")
        return
    res = {}
    for u in ("cpu_only", "cpu_and_ne", "cpu_and_gpu"):
        t_load = time.time()
        m = load(a.pkg, u, a.multi)
        t_load = time.time() - t_load
        res[u] = {"load_s": t_load}
        for L in SHAPES:
            ids = list(range(100, 100 + L - 3))  # 填满该形状（长度 L-3 -> 进该形状的最小桶需 > 前一档）
            ids = ids[: L] if L > 64 else ids
            # 保证落在该形状：长度在 (前一档, L] 内
            n = L - 2
            x = {"input_ids": np.random.randint(100, 5000, (1, L)).astype(np.int32), "attention_mask": np.ones((1, L), dtype=np.int32)}
            x["attention_mask"][0, : L - n] = 0
            for _ in range(5):
                m.predict(x)
            ts = []
            for _ in range(a.iters):
                t0 = time.perf_counter()
                m.predict(x)
                ts.append((time.perf_counter() - t0) * 1000)
            ts.sort()
            res[u][str(L)] = {"p50_ms": statistics.median(ts), "p90_ms": ts[int(0.9 * (len(ts) - 1))], "min_ms": ts[0]}
            print(a.pkg, u, L, res[u][str(L)], flush=True)
    json.dump(res, open(a.out, "w"), indent=1)


if __name__ == "__main__":
    main()
