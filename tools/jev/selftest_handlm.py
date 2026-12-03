"""自检：HandLM(fp32) 与 HF 前向（JevNet）在左填充批上逐位对拍；可选 --coreml 转换冒烟（Linux 只转换）。
python selftest_handlm.py --bb qwen3-0.6b --cut 4 [--coreml]"""
from __future__ import annotations

import argparse
import json

import numpy as np
import torch

from jevlib import *  # noqa: F401,F403
from jevlib import BACKBONES, DEV, Tok, bb_dir, collate, hf_path, load_jsonl, DATA
from handlm import HandLM, cfg_from_hf
from trainlib import make_net


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bb", required=True)
    ap.add_argument("--cut", type=int, default=4)
    ap.add_argument("--split", default=str(DATA / "split"))
    ap.add_argument("--coreml", action="store_true")
    a = ap.parse_args()
    tok = Tok(bb_dir(a.bb) / "prune")
    net = make_net(a.bb, a.cut).eval()
    # 随机化头，避免全等的平凡对拍
    torch.manual_seed(0)
    with torch.no_grad():
        net.head.fc.weight.add_(0.02 * torch.randn_like(net.head.fc.weight))
    rows = load_jsonl(f"{a.split}/val.jsonl")[:24]
    ids = [tok.encode_ctx(r["ctx"]) for r in rows]
    ii, am, pos = collate(ids, tok.pad_id, DEV)
    with torch.no_grad():
        from jevlib import base_forward
        ref = net.head(base_forward(net.base, ii, am, pos)[:, -1].float())  # 纯 fp32（不走 autocast）
    cfg = cfg_from_hf(hf_path(a.bb), BACKBONES[a.bb]["family"], a.cut)
    hs = {k: v.detach().float() for k, v in net.base.state_dict().items()}
    hd = {k: v.detach().float() for k, v in net.head.state_dict().items()}
    hm = HandLM(cfg, hs, hd, tok.meta["norm_eps"]).eval()
    outs = []
    with torch.no_grad():
        for x in ids:
            L = next(s for s in (64, 128, 256) if s >= len(x))
            a_ = torch.full((1, L), tok.pad_id, dtype=torch.int32)
            m_ = torch.zeros((1, L), dtype=torch.int32)
            a_[0, L - len(x):] = torch.tensor(x, dtype=torch.int32)
            m_[0, L - len(x):] = 1
            o = hm(a_, m_)
            outs.append(torch.cat(o, 1)[0])
    got = torch.stack(outs)
    d = (got - ref).abs()
    print(f"{a.bb} cut={a.cut}: max|diff| {d.max():.2e} mean {d.mean():.2e}; ref scale {ref.abs().mean():.3f}")
    if a.coreml:
        import coremltools as ct
        ids256 = torch.zeros((1, 256), dtype=torch.int32)
        m256 = torch.zeros((1, 256), dtype=torch.int32)
        x = ids[0]
        ids256[0, 256 - len(x):] = torch.tensor(x, dtype=torch.int32)
        m256[0, 256 - len(x):] = 1
        tr = torch.jit.trace(hm, (ids256, m256), check_trace=False)
        es = lambda: ct.EnumeratedShapes(shapes=[[1, s] for s in (64, 128, 256)], default=[1, 128])
        ml = ct.convert(tr, inputs=[ct.TensorType(name="input_ids", shape=es(), dtype=np.int32),
                                    ct.TensorType(name="attention_mask", shape=es(), dtype=np.int32)],
                        outputs=[ct.TensorType(name="mode"), ct.TensorType(name="where"), ct.TensorType(name="affirm")],
                        minimum_deployment_target=ct.target.iOS18, compute_precision=ct.precision.FLOAT16, convert_to="mlprogram")
        out = f"/data60T/anethi-jev/work/selftest-{a.bb}-{a.cut}.mlpackage"
        ml.save(out)
        print("coreml saved", out)


if __name__ == "__main__":
    main()
