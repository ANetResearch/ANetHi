"""在 CPU 上用 torch half 粗略模拟 Core ML fp16：HandLM 转 half，对比 fp32 的 logits（按 alpha 扫描）。
python fp16sim.py --bb gemma3-270m --cut 18 [--ckpt final.pt] --alphas 1 0.0625 0.015625"""
import argparse, copy, json
import torch
from jevlib import *
from jevlib import BACKBONES, DATA, Tok, bb_dir, hf_path, load_jsonl
from handlm import HandLM, cfg_from_hf
from trainlib import make_net
from export import pad_to_shape
ap = argparse.ArgumentParser()
ap.add_argument("--bb", required=True); ap.add_argument("--cut", type=int, required=True)
ap.add_argument("--ckpt"); ap.add_argument("--n", type=int, default=100)
ap.add_argument("--alphas", type=float, nargs="+", default=[1.0, 0.0625, 0.015625])
a = ap.parse_args()
tok = Tok(bb_dir(a.bb) / "prune")
if a.ckpt:
    ck = torch.load(a.ckpt, map_location="cpu"); hs, hd = ck["base_sd"], ck["head_sd"]
else:
    net = make_net(a.bb, a.cut, device="cpu"); hs = {k: v.detach().float() for k, v in net.base.state_dict().items()}; hd = {k: v.detach().float() for k, v in net.head.state_dict().items()}
rows = load_jsonl(str(DATA / "split" / "val.jsonl"))[: a.n]
inp = [pad_to_shape(tok.encode_ctx(r["ctx"]), tok.pad_id) for r in rows]
def run(model, half):
    out = []
    with torch.no_grad():
        for x, m in inp:
            o = model(torch.from_numpy(x), torch.from_numpy(m))
            out.append(torch.cat(o, 1)[0].float())
    return torch.stack(out)
ref = None
for al in a.alphas:
    cfg = cfg_from_hf(hf_path(a.bb), BACKBONES[a.bb]["family"], a.cut); cfg["alpha"] = al
    m = HandLM(cfg, hs, hd, tok.meta["norm_eps"]).eval()
    r32 = run(m, False)
    if ref is None: ref = r32
    mh = m.half()
    mh.emb = mh.emb  # buffers already half
    try:
        r16 = run(mh, True)
        d = (r16 - ref).abs()
        agree = (r16[:, :7].argmax(1) == ref[:, :7].argmax(1)).float().mean().item()
        print(f"alpha={al}: fp32 self-diff {float((r32-ref).abs().max()):.4f}; half max|diff| {float(d.max()):.3f} mean {float(d.mean()):.4f} mode-argmax agree {agree:.3f} nan={bool(torch.isnan(r16).any())}")
    except Exception as e:
        print(f"alpha={al}: half failed: {e!r}")
