"""Mac-side Core ML runner (predict + latency only). Few, short-lived processes.

  python mac_predict.py parity --pkg SmartTurn-int8.mlpackage --units CPU_ONLY --data macdata --out out/
  python mac_predict.py full   --pkg ... --units CPU_AND_NE   --data macdata --out out/
  python mac_predict.py bench  --pkg ... --data macdata --out out/ [--units CPU_ONLY,CPU_AND_NE,CPU_AND_GPU]

parity: 500-clip subset (subset16.npy float16 or subset.npy float32) -> out/parity-<variant>-<units>.npy
full  : whole test set (float16 features, cast to float32) -> out/full-<variant>-<units>.npy (resumable)
bench : per compute unit: load time (first MLModel() in this process), first predict, then 10 warm-up and 100 timed
        runs on the same input -> out/bench-<variant>.json
"""
import argparse, json, os, sys, time
from pathlib import Path
import numpy as np
import coremltools as ct

UNITS = {"CPU_ONLY": ct.ComputeUnit.CPU_ONLY, "CPU_AND_NE": ct.ComputeUnit.CPU_AND_NE,
         "CPU_AND_GPU": ct.ComputeUnit.CPU_AND_GPU, "ALL": ct.ComputeUnit.ALL}


def subset(data):
    """500-clip parity subset; the float16 file is lossless for the fp16-compute models (cast happens inside)."""
    f = data / "subset16.npy"
    return np.load(f).astype(np.float32) if f.exists() else np.load(data / "subset.npy")


def variant(p):
    return Path(p).stem.replace("SmartTurn-", "")


def load(pkg, units):
    t = time.perf_counter()
    m = ct.models.MLModel(str(pkg), compute_units=UNITS[units])
    return m, time.perf_counter() - t


def predict(m, x):
    return float(np.asarray(m.predict({"input_features": x})["probability"]).reshape(-1)[0])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["parity", "full", "bench"])
    ap.add_argument("--pkg", required=True); ap.add_argument("--units", default="CPU_ONLY")
    ap.add_argument("--data", required=True); ap.add_argument("--out", required=True)
    ap.add_argument("--runs", type=int, default=100)
    a = ap.parse_args()
    out = Path(a.out); out.mkdir(parents=True, exist_ok=True); data = Path(a.data); v = variant(a.pkg)
    if a.mode == "parity":
        X = subset(data)
        m, lt = load(a.pkg, a.units)
        p = np.array([predict(m, X[i:i + 1]) for i in range(len(X))], np.float32)
        np.save(out / f"parity-{v}-{a.units}.npy", p); print("parity", v, a.units, "load_s", round(lt, 2), "n", len(p))
    elif a.mode == "full":
        labels = json.load(open(data / "labels.json")); n = len(labels)
        F = np.memmap(data / "full16.f16", dtype=np.float16, mode="r", shape=(n, 80, 800))
        fn = out / f"full-{v}-{a.units}.npy"
        part = out / f"full-{v}-{a.units}.part.npy"
        P = np.load(part) if part.exists() else np.full(n, np.nan, np.float32)
        m, lt = load(a.pkg, a.units)
        t0 = time.time()
        for i in range(n):
            if not np.isnan(P[i]): continue
            P[i] = predict(m, F[i:i + 1].astype(np.float32))
            if i % 2000 == 1999: np.save(part, P); print("full", v, a.units, i + 1, n, round(time.time() - t0), "s", flush=True)
        np.save(fn, P); print("FULL_DONE", v, a.units)
    else:
        X = (np.random.default_rng(0).standard_normal((1, 80, 800)) * 0.4 - 0.2).astype(np.float32)  # latency is data independent
        res = {"variant": v, "size_mb": sum(f.stat().st_size for f in Path(a.pkg).rglob("*") if f.is_file()) / 1e6, "units": {}}
        for u in a.units.split(","):
            m, lt = load(a.pkg, u)
            t = time.perf_counter(); predict(m, X); first = time.perf_counter() - t
            for _ in range(10): predict(m, X)
            ts = []
            for _ in range(a.runs):
                t = time.perf_counter(); predict(m, X); ts.append((time.perf_counter() - t) * 1000)
            ts = np.array(ts)
            res["units"][u] = {"load_s": lt, "first_predict_ms": first * 1000, "p50_ms": float(np.percentile(ts, 50)),
                               "p90_ms": float(np.percentile(ts, 90)), "mean_ms": float(ts.mean()), "min_ms": float(ts.min())}
            print(v, u, res["units"][u], flush=True)
        json.dump(res, open(out / f"bench-{v}.json", "w"), indent=1)


if __name__ == "__main__":
    main()
