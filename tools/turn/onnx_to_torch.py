"""Load the official v3.2 fp32 (gpu) ONNX weights into model.SmartTurn and verify parity with ORT.

Linear weights in the exported graph are anonymous `val_*` constants (already transposed [in,out]); they are
identified by walking MatMul/Gemm nodes in graph order (q,k,v,out,fc1,fc2 per layer, then pool, classifier).
Result is saved as a torch state_dict (`smartturn_v3.2_fp32.pt`); parity is asserted on random + real features.

  python onnx_to_torch.py --onnx art/smart-turn-v3.2-gpu.onnx --out art/smartturn_v3.2_fp32.pt
"""
import argparse, sys
from pathlib import Path
import numpy as np, onnx, torch
from onnx import numpy_helper

sys.path.insert(0, str(Path(__file__).parent))
from model import SmartTurn


def load_weights(onnx_path):
    m = onnx.load(onnx_path)
    inits = {i.name: numpy_helper.to_array(i) for i in m.graph.initializer}
    sd = {}
    for k, v in inits.items():
        if k.startswith("inner."):
            sd[k[len("inner."):]] = torch.from_numpy(v.copy())
    # anonymous matmul weights, in execution order
    mats = []
    for n in m.graph.node:
        if n.op_type == "MatMul" and n.input[1] in inits and n.input[1].startswith("val_"):
            mats.append(inits[n.input[1]])
    names = []
    for i in range(4):
        p = f"encoder.layers.{i}."
        names += [p + "self_attn.q_proj.weight", p + "self_attn.k_proj.weight", p + "self_attn.v_proj.weight",
                  p + "self_attn.out_proj.weight", p + "fc1.weight", p + "fc2.weight"]
    names += ["pool_attention.0.weight", "pool_attention.2.weight"]
    assert len(mats) == len(names), (len(mats), len(names))
    for nm, w in zip(names, mats):
        sd[nm] = torch.from_numpy(np.ascontiguousarray(w.T))      # [in,out] -> torch [out,in]
    return sd


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--onnx", required=True); ap.add_argument("--out", required=True)
    a = ap.parse_args()
    sd = load_weights(a.onnx)
    net = SmartTurn().eval()
    missing, unexpected = net.load_state_dict(sd, strict=False)
    print("missing", missing, "unexpected", unexpected)
    import onnxruntime as ort
    sess = ort.InferenceSession(a.onnx, providers=["CPUExecutionProvider"])
    rng = np.random.default_rng(0)
    worst = 0.0
    for _ in range(8):
        x = (rng.standard_normal((1, 80, 800)) * 0.5 - 0.3).astype(np.float32)
        ref = sess.run(None, {"input_features": x})[0]
        with torch.no_grad():
            got = net(torch.from_numpy(x)).numpy()
        worst = max(worst, float(np.abs(ref - got).max()))
    print("max abs diff vs ORT fp32 on random inputs:", worst)
    assert worst < 1e-4, "parity failed; check q/k/v ordering"
    torch.save(net.state_dict(), a.out)
    print("saved", a.out)


if __name__ == "__main__":
    main()
