"""Prepare files for the Mac-side Core ML predict/bench (the Mac cannot decode the dataset itself).

  python prep_mac.py --out $TURN_HOME/macdata

 - subset.npy   : float32 [500, 80, 800]  (350 random + 150 Chinese clips, seed 0), parity set
 - subset_idx.json : indices into the full test set + their reference probabilities (onnx fp32 / onnx int8 / torch fp32)
 - full16.f16   : float16 [N, 80, 800] (whole test set). Lossless w.r.t. the fp16-compute Core ML models: the
                  first op of those casts the float32 input to float16 anyway.
 - labels.json  : id/language/endpoint_bool/dataset per row
"""
import argparse, json, os, sys
from pathlib import Path
import numpy as np

HOME = Path(os.environ.get("TURN_HOME", "/data60T/anethi-turn")); W = HOME / "work"


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--out", required=True)
    ap.add_argument("--no-full", action="store_true")
    a = ap.parse_args(); out = Path(a.out); out.mkdir(parents=True, exist_ok=True)
    meta = [json.loads(l) for l in open(W / "meta.jsonl")]; n = len(meta)
    fm = np.memmap(W / "feats.f32", dtype=np.float32, mode="r", shape=(n, 80, 800))
    rng = np.random.default_rng(0)
    zho = [i for i, m in enumerate(meta) if m["language"] == "zho"]
    rest = [i for i in range(n) if i not in set(zho_sel := list(rng.choice(zho, 150, replace=False)))]
    sel = sorted(int(i) for i in zho_sel) + sorted(int(i) for i in rng.choice(rest, 350, replace=False))
    np.save(out / "subset.npy", np.ascontiguousarray(fm[sel]))
    refs = {k: np.load(W / f"probs-{k}.npy")[sel].tolist() for k in ("onnx-gpu", "onnx-cpu", "torch-fp32")}
    json.dump({"idx": sel, "ref": refs, "meta": [meta[i] for i in sel]}, open(out / "subset_idx.json", "w"))
    json.dump([{k: m[k] for k in ("id", "language", "endpoint_bool", "dataset")} for m in meta], open(out / "labels.json", "w"))
    if not a.no_full:
        o = np.memmap(out / "full16.f16", dtype=np.float16, mode="w+", shape=(n, 80, 800))
        for i in range(0, n, 2000):
            o[i:i + 2000] = fm[i:i + 2000].astype(np.float16)
        o.flush()
    print("PREP_DONE", n, len(sel))


if __name__ == "__main__":
    main()
