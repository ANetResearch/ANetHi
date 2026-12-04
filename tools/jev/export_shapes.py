"""Core ML 形状策略对比导出（MODEL-V2 延迟调查）。

同一个 final.pt、同一份 int8 量化，只改输入形状的声明方式，导出到 runs/<name>/shapes/：

  enum      EnumeratedShapes [64,128,256]（现有发货形态）
  fixed64 / fixed128 / fixed256    三个静态形状模型（各自独立的包）
  range     RangeDim(16..256, default 128)（一个包，任意长度，无需填充到 64/128/256）
  multi     一个包里三个静态函数 L64/L128/L256（ct.utils.MultiFunctionDescriptor，权重去重；iOS 18 起可按 functionName 加载）
  enumfine  EnumeratedShapes [32,64,96,128,192,256]（更细的桶，看填充是否有关）

用法（cmax，只转换不 predict）:
  CUDA_VISIBLE_DEVICES= python export_shapes.py --name final-g10 --variants enum fixed64 fixed128 fixed256 range multi enumfine
"""
from __future__ import annotations

import argparse
import json
import shutil
from pathlib import Path

import numpy as np
import torch

from jevlib import RUNS, Tok, bb_dir, hf_path
from handlm import HandLM, cfg_from_hf
from jevlib import BACKBONES  # noqa: F401


def build(name: str):
    ck = torch.load(RUNS / name / "final.pt", map_location="cpu")
    bb, cut = ck["bb"], ck["cut"]
    tok = Tok(bb_dir(bb) / "prune")
    cfg = cfg_from_hf(hf_path(bb), BACKBONES[bb]["family"], cut)
    ex = json.load(open(RUNS / name / "export" / "jev-int8.json"))
    cfg["alpha"] = ex["residual_scale"]
    model = HandLM(cfg, ck["base_sd"], ck["head_sd"], tok.meta["norm_eps"]).eval()
    return model, tok


def trace(model, L: int, pad_id: int):
    ids = torch.from_numpy(np.full((1, L), pad_id, dtype=np.int32))
    m = np.zeros((1, L), dtype=np.int32)
    m[0, L // 2:] = 1
    ids[0, L // 2:] = 100
    return torch.jit.trace(model, (ids, torch.from_numpy(m)), check_trace=False)


def convert(traced, shape_spec, ct):
    return ct.convert(
        traced,
        inputs=[ct.TensorType(name="input_ids", shape=shape_spec(), dtype=np.int32),
                ct.TensorType(name="attention_mask", shape=shape_spec(), dtype=np.int32)],
        outputs=[ct.TensorType(name="mode"), ct.TensorType(name="where"), ct.TensorType(name="affirm")],
        minimum_deployment_target=ct.target.iOS18, compute_precision=ct.precision.FLOAT16, convert_to="mlprogram")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", required=True)
    ap.add_argument("--variants", nargs="+", default=["enum", "fixed64", "fixed128", "fixed256", "range", "multi", "enumfine"])
    a = ap.parse_args()
    import coremltools as ct
    import coremltools.optimize.coreml as cto

    model, tok = build(a.name)
    out = RUNS / a.name / "shapes"
    out.mkdir(parents=True, exist_ok=True)
    q8 = cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel"))

    def save(ml, nm):
        p = out / f"{nm}.mlpackage"
        if p.exists():
            shutil.rmtree(p)
        cto.linear_quantize_weights(ml, q8).save(str(p))
        sz = sum(f.stat().st_size for f in p.rglob("*") if f.is_file()) / 1e6
        print(f"{nm}: {sz:.1f} MB", flush=True)
        return p

    t256 = trace(model, 256, tok.pad_id)
    for v in a.variants:
        if v == "enum":
            save(convert(t256, lambda: ct.EnumeratedShapes(shapes=[[1, s] for s in (64, 128, 256)], default=[1, 128]), ct), "enum")
        elif v == "enumfine":
            save(convert(t256, lambda: ct.EnumeratedShapes(shapes=[[1, s] for s in (32, 64, 96, 128, 192, 256)], default=[1, 128]), ct), "enumfine")
        elif v == "range":
            save(convert(t256, lambda: ct.Shape(shape=(1, ct.RangeDim(lower_bound=16, upper_bound=256, default=128))), ct), "range")
        elif v.startswith("fixed"):
            L = int(v[5:])
            save(convert(trace(model, L, tok.pad_id), lambda L=L: ct.Shape(shape=(1, L)), ct), v)
        elif v == "multi":
            parts = {}
            for L in (64, 128, 256):
                p = out / f"multi-part{L}.mlpackage"
                if not p.exists():
                    save(convert(trace(model, L, tok.pad_id), lambda L=L: ct.Shape(shape=(1, L)), ct), f"multi-part{L}")
                parts[L] = p
            desc = ct.utils.MultiFunctionDescriptor()
            for L, p in parts.items():
                desc.add_function(str(p), src_function_name="main", target_function_name=f"L{L}")
            desc.default_function_name = "L128"
            dst = out / "multi.mlpackage"
            if dst.exists():
                shutil.rmtree(dst)
            ct.utils.save_multifunction(desc, str(dst))
            sz = sum(f.stat().st_size for f in dst.rglob("*") if f.is_file()) / 1e6
            print(f"multi: {sz:.1f} MB", flush=True)
    print("done", flush=True)


if __name__ == "__main__":
    main()
