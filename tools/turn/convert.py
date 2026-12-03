"""PyTorch (official v3.2 fp32 weights) -> Core ML mlprogram, iOS 18.

  python convert.py --weights art/smartturn_v3.2_fp32.pt --out art/coreml [--variants fp16,int8,int4b32,pal6]
  python convert.py --from-fp16 SmartTurn-fp16.mlpackage --out out --variants int8,int4b32,pal6

Input  `input_features` float32 [1, 80, 800]  (official log-mel, see features.py / features-spec.json)
Output `probability`    float32 [1, 1]        (P(turn complete); decision = p > 0.5 as upstream)
Variants (all with FLOAT16 compute precision, except `fp32` which is for diagnostics):
  fp32   : compute_precision FLOAT32 (diagnostic, 32 MB)
  fp16   : fp16 weights (16 MB)
  int8   : linear symmetric int8, per-channel weights
  int4b32: linear symmetric int4, per-block (32)
  pal6   : k-means palettisation 6 bit, per-grouped-channel (group 8)
Runs on Linux (convert + weight optimisation only); predict happens on the Mac.
"""
import argparse, json, os, sys
from pathlib import Path
import numpy as np

sys.path.insert(0, str(Path(__file__).parent))


def build(weights, precision):
    import coremltools as ct, torch
    from model import SmartTurn
    net = SmartTurn().eval(); net.load_state_dict(torch.load(weights, map_location="cpu"))
    ex = torch.zeros(1, 80, 800)
    with torch.no_grad():
        tr = torch.jit.trace(net, ex, check_trace=False)
    ml = ct.convert(
        tr, convert_to="mlprogram", minimum_deployment_target=ct.target.iOS18,
        inputs=[ct.TensorType(name="input_features", shape=(1, 80, 800), dtype=np.float32)],
        outputs=[ct.TensorType(name="probability", dtype=np.float32)],
        compute_precision=precision)
    ml.short_description = ("Smart Turn v3.2 (pipecat-ai, BSD-2-Clause): P(speaker finished their turn) from the last 8 s "
                            "of 16 kHz audio as Whisper log-mel [1,80,800]. Weights from smart-turn-v3.2-gpu.onnx.")
    ml.author = "Weights/code: Daily (pipecat-ai/smart-turn), BSD-2-Clause. Core ML conversion: ANet Hi."
    ml.license = "BSD-2-Clause (see NOTICE)"
    ml.user_defined_metadata["input_spec"] = "log-mel [1,80,800] Whisper chunk_length=8; see features-spec.json"
    ml.user_defined_metadata["decision"] = "probability > 0.5 => turn complete"
    return ml


def compress(base, v):
    """Weight-only compression of the fp16 mlprogram `base` (an MLModel). Deterministic, runs on Linux and macOS."""
    import coremltools.optimize.coreml as cto
    if v == "int8":
        c = cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(
            mode="linear_symmetric", dtype="int8", granularity="per_channel"))
        return cto.linear_quantize_weights(base, c)
    if v == "int4b32":
        c = cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(
            mode="linear_symmetric", dtype="int4", granularity="per_block", block_size=32))
        return cto.linear_quantize_weights(base, c)
    if v == "pal6":
        c = cto.OptimizationConfig(global_config=cto.OpPalettizerConfig(
            mode="kmeans", nbits=6, granularity="per_grouped_channel", group_size=8))
        return cto.palettize_weights(base, c)
    raise ValueError(v)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--weights"); ap.add_argument("--out", required=True)
    ap.add_argument("--variants", default="fp16,int8,int4b32,pal6")
    ap.add_argument("--from-fp16", help="derive the compressed variants from an existing fp16 .mlpackage "
                    "(used on the Mac to avoid shipping every variant over a slow link)")
    a = ap.parse_args()
    import coremltools as ct
    out = Path(a.out); out.mkdir(parents=True, exist_ok=True)
    want = a.variants.split(",")
    if a.from_fp16:
        base = ct.models.MLModel(a.from_fp16, skip_model_load=True)
    else:
        if "fp32" in want:
            build(a.weights, ct.precision.FLOAT32).save(str(out / "SmartTurn-fp32.mlpackage"))
        base = build(a.weights, ct.precision.FLOAT16)
        if "fp16" in want:
            base.save(str(out / "SmartTurn-fp16.mlpackage"))
    for v in want:
        if v in ("fp16", "fp32"):
            continue
        compress(base, v).save(str(out / f"SmartTurn-{v}.mlpackage"))
    print("CONVERT_DONE", sorted(p.name for p in out.glob("*.mlpackage")))


if __name__ == "__main__":
    main()
