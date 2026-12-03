"""Two probes on the cached 8 s windows (audio8.i16), fp32 ONNX:

 1. spec parity: probability from the numpy spec features (features.mel_numpy, what Swift reproduces) vs the official
    HF extractor features, on 1000 clips -> max abs prob diff / decision flips.
 2. trailing-silence sweep: append s in {0.3, 0.6, 1.0, 2.0} s of digital silence (drop the same amount from the
    start of the window) and re-score. Shows how much of the decision is "the silence got longer".

  python probes.py --out work/probes.json
"""
import argparse, json, os, sys
from multiprocessing import Pool
from pathlib import Path
import numpy as np

HOME = Path(os.environ.get("TURN_HOME", "/data60T/anethi-turn")); W = HOME / "work"
sys.path.insert(0, str(Path(__file__).parent))
SIL = [0.0, 0.3, 0.6, 1.0, 2.0]


def job(idxs):
    import onnxruntime as ort, features
    so = ort.SessionOptions(); so.intra_op_num_threads = 1; so.inter_op_num_threads = 1
    s = ort.InferenceSession(str(HOME / "art/smart-turn-v3.2-gpu.onnx"), so, providers=["CPUExecutionProvider"])
    n = len(json.load(open(W / "n.json")))
    A = np.memmap(W / "audio8.i16", dtype=np.int16, mode="r", shape=(n, 128000))
    F = np.memmap(W / "feats.f32", dtype=np.float32, mode="r", shape=(n, 80, 800))
    flt = features.mel_filters()
    out = []
    for i in idxs:
        a = A[i].astype(np.float32) / 32768
        pr = lambda f: float(s.run(None, {"input_features": f[None].astype(np.float32)})[0][0, 0])
        r = {"i": int(i), "hf": pr(F[i]), "spec": pr(features.mel_numpy(a, flt))}
        for sec in SIL[1:]:
            k = int(sec * 16000)
            b = np.concatenate([a[k:], np.zeros(k, np.float32)])
            r[f"sil{sec}"] = pr(features.hf_features(b))
        out.append(r)
    return out


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--out", required=True)
    a = ap.parse_args()
    meta = [json.loads(l) for l in open(W / "meta.jsonl")]
    json.dump([0] * len(meta), open(W / "n.json", "w"))
    rng = np.random.default_rng(3)
    zho = [i for i, m in enumerate(meta) if m["language"] == "zho"]
    eng = [i for i, m in enumerate(meta) if m["language"] == "eng"]
    sel = sorted(zho[:]) + sorted(int(x) for x in rng.choice(eng, 1000, replace=False))
    chunks = [sel[i::48] for i in range(48)]
    rows = []
    with Pool(48) as p:
        for o in p.imap_unordered(job, chunks): rows += o
    rows.sort(key=lambda r: r["i"])
    for r in rows: r["language"] = meta[r["i"]]["language"]; r["label"] = meta[r["i"]]["endpoint_bool"]
    res = {"spec_parity": {}, "silence": {}}
    hf = np.array([r["hf"] for r in rows]); sp = np.array([r["spec"] for r in rows])
    res["spec_parity"] = {"n": len(rows), "max_abs_prob_diff": float(np.abs(hf - sp).max()),
                          "decision_flips": int(((hf > .5) != (sp > .5)).sum())}
    for lang in ("zho", "eng"):
        for lab in (True, False):
            rr = [r for r in rows if r["language"] == lang and r["label"] == lab]
            d = {"n": len(rr)}
            for key in ["hf"] + [f"sil{s}" for s in SIL[1:]]:
                p = np.array([r[key] for r in rr])
                d[key] = {"mean_prob": float(p.mean()), "frac_complete": float((p > .5).mean())}
            res["silence"][f"{lang}-{'complete' if lab else 'incomplete'}"] = d
    json.dump(res, open(a.out, "w"), indent=1); print(json.dumps(res, indent=1))


if __name__ == "__main__":
    main()
