"""Decode the official test set once and cache official features.

  python extract.py [--limit N] [--procs 32]

Writes $TURN_HOME/work/feats.f32 (N x 80 x 800 float32 memmap, official HF extractor output), meta.jsonl
(id/language/endpoint_bool/midfiller/endfiller/synthetic/dataset, same order), and audio8.i16 (N x 128000
int16: the 8 s windows before normalisation, for goldens). Row order = sorted parquet shards, row order.
"""
import argparse, glob, io, json, os, sys
from multiprocessing import Pool
from pathlib import Path
import numpy as np

HOME = Path(os.environ.get("TURN_HOME", "/data60T/anethi-turn"))
sys.path.insert(0, str(Path(__file__).parent))
import pins

W = HOME / "work"


def data_dir():
    fam = pins.DATA_REPO.replace("/", "--")
    g = glob.glob(str(HOME / "hf/hub" / f"datasets--{fam}" / "snapshots" / pins.DATA_REV / "data"))
    return Path(g[0])


def job(a):
    path, rg, off, n_total = a
    import pyarrow.parquet as pq, soundfile as sf
    os.environ["OMP_NUM_THREADS"] = "1"
    import torch; torch.set_num_threads(1)
    import features
    f = pq.ParquetFile(path)
    t = f.read_row_group(rg).to_pylist()
    fm = np.memmap(W / "feats.f32", dtype=np.float32, mode="r+", shape=(n_total, 80, 800))
    am = np.memmap(W / "audio8.i16", dtype=np.int16, mode="r+", shape=(n_total, 128000))
    metas = []
    for i, r in enumerate(t):
        d, sr = sf.read(io.BytesIO(r["audio"]["bytes"]), dtype="float32", always_2d=True)
        d = d.mean(axis=1)
        if sr != 16000:
            import librosa
            d = librosa.resample(d, orig_sr=sr, target_sr=16000).astype(np.float32)
        fm[off + i] = features.hf_features(d)
        am[off + i] = np.clip(np.round(features.window8(d) * 32767), -32768, 32767).astype(np.int16)
        metas.append({k: r[k] for k in ("id", "language", "endpoint_bool", "midfiller", "endfiller", "synthetic", "dataset")}
                     | {"orig_len": len(d), "orig_sr": sr})
    fm.flush(); am.flush()
    return off, metas


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--procs", type=int, default=32)
    ap.add_argument("--limit", type=int, default=0)
    a = ap.parse_args()
    import pyarrow.parquet as pq
    W.mkdir(parents=True, exist_ok=True)
    jobs, off = [], 0
    for p in sorted(glob.glob(str(data_dir() / "*.parquet"))):
        f = pq.ParquetFile(p)
        for rg in range(f.metadata.num_row_groups):
            jobs.append([p, rg, off, 0]); off += f.metadata.row_group(rg).num_rows
    if a.limit:
        jobs = [j for j in jobs if j[2] < a.limit]; off = max(j[2] for j in jobs) + 1
        off = None
    total = sum(pq.ParquetFile(j[0]).metadata.row_group(j[1]).num_rows for j in jobs)
    N = max(j[2] for j in jobs) + pq.ParquetFile(jobs[-1][0]).metadata.row_group(jobs[-1][1]).num_rows
    for j in jobs: j[3] = N
    np.memmap(W / "feats.f32", dtype=np.float32, mode="w+", shape=(N, 80, 800)).flush()
    np.memmap(W / "audio8.i16", dtype=np.int16, mode="w+", shape=(N, 128000)).flush()
    print("rows", N, "jobs", len(jobs), flush=True)
    res = {}
    with Pool(a.procs) as pool:
        for k, (o, m) in enumerate(pool.imap_unordered(job, jobs)):
            res[o] = m
            if k % 20 == 0: print("done", k, "/", len(jobs), flush=True)
    with open(W / "meta.jsonl", "w") as fo:
        for o in sorted(res):
            for m in res[o]: fo.write(json.dumps(m, ensure_ascii=False) + "\n")
    print("EXTRACT_DONE", N)


if __name__ == "__main__":
    main()
