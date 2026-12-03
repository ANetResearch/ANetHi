"""fp16 溢出排查：HandLM fp32 前向，统计每层各处的最大绝对值（对 val 若干行）。
python actscan.py --bb gemma3-270m --cut 18 [--ckpt runs/final/final.pt]"""
import argparse, json, sys
import torch
from jevlib import *
from jevlib import BACKBONES, DATA, Tok, bb_dir, hf_path, load_jsonl, RUNS
from handlm import HandLM, cfg_from_hf
from trainlib import make_net
from export import pad_to_shape
ap = argparse.ArgumentParser()
ap.add_argument("--bb", required=True); ap.add_argument("--cut", type=int, required=True)
ap.add_argument("--ckpt"); ap.add_argument("--n", type=int, default=150); ap.add_argument("--alpha", type=float, default=1.0)
a = ap.parse_args()
tok = Tok(bb_dir(a.bb) / "prune")
if a.ckpt:
    ck = torch.load(a.ckpt, map_location="cpu"); hs, hd = ck["base_sd"], ck["head_sd"]
else:
    net = make_net(a.bb, a.cut, device="cpu"); hs = {k: v.detach().float() for k, v in net.base.state_dict().items()}; hd = {k: v.detach().float() for k, v in net.head.state_dict().items()}
cfg = cfg_from_hf(hf_path(a.bb), BACKBONES[a.bb]["family"], a.cut)
cfg["alpha"] = a.alpha
hm = HandLM(cfg, hs, hd, tok.meta["norm_eps"]).eval()
hm.probe = {}
rows = load_jsonl(str(DATA / "split" / "val.jsonl"))[: a.n]
with torch.no_grad():
    for r in rows:
        x, m = pad_to_shape(tok.encode_ctx(r["ctx"]), tok.pad_id)
        hm(torch.from_numpy(x), torch.from_numpy(m))
top = sorted(hm.probe.items(), key=lambda kv: -kv[1])[:14]
print(a.bb, a.cut, "alpha", a.alpha, "global max", max(hm.probe.values()))
for k, v in top: print(f"  {k:18s} {v:12.1f}")
by = {}
for k, v in hm.probe.items(): by[k.split('.', 1)[1]] = max(by.get(k.split('.', 1)[1], 0), v)
print("  by kind:", {k: round(v) for k, v in sorted(by.items(), key=lambda kv: -kv[1])})
