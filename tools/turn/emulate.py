"""Weights-exact emulation of the Core ML variants on Linux (coremltools cannot predict here).

For every .mlpackage: decompress the quantised/palettised weights with coremltools (exactly what the Core ML runtime
reconstructs), pull the constants out of the MIL program, load them into model.SmartTurn and save a torch state dict
`<name>.pt`. eval_ref.py --torch <name>.pt then scores the whole 31,527-clip test set.

This reproduces the *weight* approximation of each variant. It does NOT reproduce fp16 activations/accumulation; that is
what the real Core ML predictions on the Mac (parity on 500 clips) measure.

  python emulate.py --coreml art/coreml --out art/emu
"""
import argparse, sys
from pathlib import Path
import numpy as np, torch

sys.path.insert(0, str(Path(__file__).parent))
from model import SmartTurn


def mil_consts(pkg):
    import coremltools as ct, coremltools.optimize.coreml as cto
    from coremltools.converters.mil.frontend.milproto import load as mload
    ml = ct.models.MLModel(str(pkg), skip_model_load=True)
    d = cto.decompress_weights(ml)
    spec = d.get_spec()
    prog = mload.load(spec, specification_version=spec.specificationVersion, file_weights_dir=d.weights_dir)
    out = {}
    for o in prog.functions["main"].operations:
        if o.op_type == "const":
            v = o.outputs[0].val
            if isinstance(v, np.ndarray) and v.ndim >= 1:
                out[o.name] = v
    return out


def to_state_dict(consts):
    net = SmartTurn()
    sd = {}
    for k, p in net.state_dict().items():
        key = k.replace(".", "_")
        hits = [n for n in consts if n in (key + "_to_fp16", key + "_to_fp16_quantized", key)
                or n.startswith(key + "_to_fp16")]
        assert len(hits) == 1, (k, hits)
        v = consts[hits[0]].astype(np.float32)
        assert tuple(v.shape) == tuple(p.shape), (k, v.shape, p.shape)
        sd[k] = torch.from_numpy(v.copy())
    return sd


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--coreml", required=True); ap.add_argument("--out", required=True)
    a = ap.parse_args(); out = Path(a.out); out.mkdir(parents=True, exist_ok=True)
    ref = torch.load(Path(a.coreml).parent / "smartturn_v3.2_fp32.pt")
    for pkg in sorted(Path(a.coreml).glob("*.mlpackage")):
        v = pkg.stem.replace("SmartTurn-", "")
        sd = to_state_dict(mil_consts(pkg))
        err = {k: float((sd[k] - ref[k]).abs().max()) for k in sd}
        w = max(err, key=err.get)
        torch.save(sd, out / f"{v}.pt")
        print(v, "worst weight deviation vs fp32:", f"{err[w]:.4g}", w, flush=True)


if __name__ == "__main__":
    main()
