"""make_bundle.py - builds the server bundle of HiIntent v2 on cmax (where the training run lives).

    /data60T/anethi-jev/venv/bin/python make_bundle.py RUN_DIR TOOLS_DIR OUT_DIR

RUN_DIR   /data60T/anethi-jev/runs/v2-g10 (final.pt + export/)
TOOLS_DIR /data60T/anethi-jev/tools        (handlm.py, serialize.py, jevlib.py, predict.py)
OUT_DIR   the bundle: model.pt (cfg + fp16 base weights + head), jev.json, tokenizer.json, handlm.py,
          serialize.py, intent_svc.py, MANIFEST (sha256). Then a parity check against the fp32 reference
          predictor (predict.Predictor, torch backend) on a fixed set of sentences.
"""
import hashlib
import json
import os
import shutil
import sys

import torch

run, tools, out = sys.argv[1:4]
sys.path.insert(0, tools)
from handlm import cfg_from_hf  # noqa: E402
from jevlib import BACKBONES, hf_path  # noqa: E402

os.makedirs(out, exist_ok=True)
ck = torch.load(os.path.join(run, "final.pt"), map_location="cpu")
cfg = cfg_from_hf(hf_path(ck["bb"]), BACKBONES[ck["bb"]]["family"], ck["cut"])
torch.save({"cfg": cfg, "bb": ck["bb"], "cut": ck["cut"],
            "base_sd": {k: v.half() for k, v in ck["base_sd"].items()},
            "head_sd": {k: v.float() for k, v in ck["head_sd"].items()}}, os.path.join(out, "model.pt"))
shutil.copy(os.path.join(run, "export", "jev-fp16.json"), os.path.join(out, "jev.json"))
shutil.copy(os.path.join(run, "export", "tokenizer.json"), os.path.join(out, "tokenizer.json"))
for f in ("handlm.py", "serialize.py"):
    shutil.copy(os.path.join(tools, f), os.path.join(out, f))
shutil.copy(os.path.join(os.path.dirname(os.path.abspath(__file__)), "intent_svc.py"), os.path.join(out, "intent_svc.py"))

man = {}
for f in sorted(os.listdir(out)):
    p = os.path.join(out, f)
    if os.path.isfile(p) and f != "MANIFEST":
        man[f] = hashlib.sha256(open(p, "rb").read()).hexdigest()
open(os.path.join(out, "MANIFEST"), "w").write("".join(f"{h}  {f}\n" for f, h in man.items()))

# Parity: the bundle (fp16 weights) against the fp32 reference predictor.
sys.path.insert(0, out)
from intent_svc import Model  # noqa: E402
from predict import Predictor, policy  # noqa: E402

ref = Predictor(os.path.join(run, "export"), "torch", "jev-fp16.json", ckpt=os.path.join(run, "final.pt"))
svc = Model(out, "cpu", 4)
texts = ["帮我调研一下康冠科技，形成一份报告", "30s后提醒我一下", "明早八点提醒我交报告", "我上次把护照放哪了",
         "今天好累啊", "把这段话翻译成英文", "打开设置", "记一下：车停在B2 017", "remind me to call mom at 6",
         "what did Anna say about the budget", "write a summary of this repo on my computer", "how are you",
         "turn on dark mode", "好的就这样", "整理我电脑上的下载文件夹"]
worst, agree = 0.0, 0
for t in texts:
    ctx = {"via": "typed", "stage": "none", "stage_age": "old", "last": "none", "last_age": "old", "agents": "phone",
           "att": [], "ocr": "", "scene": [], "link": "", "text": t}
    a = ref.decide(ctx)
    b = svc.classify({"text": t})
    agree += a["mode"] == b["mode"]
    worst = max(worst, max(abs(a["probs"][m] - b["probs"][m]) for m in a["probs"]))
    print(f"{b['mode']:7s} {b['p']:.3f} {b['ms']:6.1f}ms  ref={a['mode']}  {t}")
print(json.dumps({"agree": f"{agree}/{len(texts)}", "max_prob_diff": round(worst, 4)}))
assert agree == len(texts), "mode disagreement with the fp32 reference"
