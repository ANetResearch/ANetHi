"""冒烟：不训练，直接用预训练基座 + 初始化的头生成 runs/<name>/{final.pt,val_logits.pt}，用来测 calibrate/export/评估链路。"""
import sys, torch
from jevlib import *
from jevlib import DATA, RUNS, Tok, bb_dir, encode_rows, head_metrics, load_jsonl
from trainlib import make_net, predict_logits
bb, cut, name = sys.argv[1], int(sys.argv[2]), sys.argv[3]
n = int(sys.argv[4]) if len(sys.argv) > 4 else 300
tok = Tok(bb_dir(bb) / "prune")
va = load_jsonl(str(DATA / "split" / "val.jsonl"))[:n]
ids, y = encode_rows(tok, va)
net = make_net(bb, cut).eval()
lg = predict_logits(net, ids, tok.pad_id)
out = RUNS / name; out.mkdir(parents=True, exist_ok=True)
m = head_metrics(lg, y)
torch.save({"bb": bb, "cut": cut, "mode": "frozen", "base_sd": {k: v.detach().cpu().float() for k, v in net.base.state_dict().items()},
            "head_sd": {k: v.detach().cpu().float() for k, v in net.head.state_dict().items()}, "args": {}, "val_metrics": m}, out / "final.pt")
torch.save({"logits": lg, "y": y, "ids": [r["id"] for r in va]}, out / "val_logits.pt")
print("smoke saved", out, m["macro_f1"])
