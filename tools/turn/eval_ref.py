"""Reference evaluation of the official ONNX models on the cached official features.

  python eval_ref.py --name onnx-cpu --onnx art/smart-turn-v3.2-cpu.onnx
  python eval_ref.py --name torch-fp32 --torch art/smartturn_v3.2_fp32.pt

Writes work/probs-<name>.npy (N,) and work/metrics-<name>.json. Sharded over processes, 1 thread each.
"""
import argparse, json, os, sys
from multiprocessing import Pool
from pathlib import Path
import numpy as np

HOME = Path(os.environ.get("TURN_HOME", "/data60T/anethi-turn"))
W = HOME / "work"
sys.path.insert(0, str(Path(__file__).parent))


def load_meta():
    return [json.loads(l) for l in open(W / "meta.jsonl")]


def shard(a):
    kind, path, lo, hi, n = a
    fm = np.memmap(W / "feats.f32", dtype=np.float32, mode="r", shape=(n, 80, 800))
    out = np.zeros(hi - lo, np.float32)
    if kind == "onnx":
        import onnxruntime as ort
        so = ort.SessionOptions(); so.intra_op_num_threads = 1; so.inter_op_num_threads = 1
        so.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
        so.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
        s = ort.InferenceSession(path, so, providers=["CPUExecutionProvider"])
        for i in range(lo, hi):
            out[i - lo] = s.run(None, {"input_features": np.ascontiguousarray(fm[i:i + 1])})[0][0, 0]
    else:
        import torch; torch.set_num_threads(1)
        from model import SmartTurn
        net = SmartTurn().eval(); net.load_state_dict(torch.load(path))
        with torch.no_grad():
            for i in range(lo, hi, 8):
                j = min(i + 8, hi)
                out[i - lo:j - lo] = net(torch.from_numpy(np.ascontiguousarray(fm[i:j]))).numpy()[:, 0]
    return lo, out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", required=True)
    g = ap.add_mutually_exclusive_group(required=True)
    g.add_argument("--onnx"); g.add_argument("--torch")
    ap.add_argument("--procs", type=int, default=64)
    a = ap.parse_args()
    import metrics
    meta = load_meta(); n = len(meta)
    kind, path = ("onnx", a.onnx) if a.onnx else ("torch", a.torch)
    edges = np.linspace(0, n, a.procs * 4 + 1).astype(int)
    jobs = [(kind, str(HOME / path) if not path.startswith("/") else path, int(edges[i]), int(edges[i + 1]), n)
            for i in range(len(edges) - 1)]
    probs = np.zeros(n, np.float32)
    with Pool(a.procs) as p:
        for lo, o in p.imap_unordered(shard, jobs):
            probs[lo:lo + len(o)] = o
    np.save(W / f"probs-{a.name}.npy", probs)
    res = {"language": metrics.table(meta, probs, "language"), "dataset": metrics.table(meta, probs, "dataset")}
    json.dump(res, open(W / f"metrics-{a.name}.json", "w"), indent=1)
    r = res["language"]["ALL"]
    print(a.name, f"n={r['n']} acc={r['acc']:.2f} P={r['precision']:.3f} R={r['recall']:.3f} F1={r['f1']:.3f}")
    for k in ("zho", "eng"):
        r = res["language"][k]; print(" ", k, f"n={r['n']} acc={r['acc']:.2f} P={r['precision']:.3f} R={r['recall']:.3f} F1={r['f1']:.3f}")


if __name__ == "__main__":
    main()
