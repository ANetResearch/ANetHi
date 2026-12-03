"""用 HandLM fp32 为 evalin/gold.jsonl 生成 logits（与 mac_eval.py acc 同格式），供 evaltools gold 使用（信息性对比用，不替代 Core ML 结果）。
python torch_eval.py --name final-g10 --inp runs/final-g10/evalin/gold.jsonl --out runs/final-g10/macout/gold-torch.jsonl"""
import argparse, json
import torch
from jevlib import *
from jevlib import BACKBONES, Tok, bb_dir, hf_path
from handlm import HandLM, cfg_from_hf
from export import pad_to_shape
ap = argparse.ArgumentParser()
ap.add_argument("--name", required=True); ap.add_argument("--inp", required=True); ap.add_argument("--out", required=True)
ap.add_argument("--alpha", type=float, default=1.0)
a = ap.parse_args()
ck = torch.load(RUNS / a.name / "final.pt", map_location="cpu")
tok = Tok(bb_dir(ck["bb"]) / "prune")
cfg = cfg_from_hf(hf_path(ck["bb"]), BACKBONES[ck["bb"]]["family"], ck["cut"]); cfg["alpha"] = a.alpha
hm = HandLM(cfg, ck["base_sd"], ck["head_sd"], tok.meta["norm_eps"]).eval()
with open(a.out, "w") as f, torch.no_grad():
    for l in open(a.inp):
        r = json.loads(l)
        x, m = pad_to_shape(r["ids"], tok.pad_id)
        mo, wh, af = hm(torch.from_numpy(x), torch.from_numpy(m))
        f.write(json.dumps({"id": r["id"], "mode": mo[0].tolist(), "where": wh[0].tolist(), "affirm": af[0].tolist()}) + "\n")
print("written", a.out)
