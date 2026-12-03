"""参考预测器（Python）：ctx -> body -> 裁剪分词 -> 模型 -> 校准概率 -> 策略（spec 8.2 的纯函数部分）。

两种后端：
  coreml  需要 macOS（coremltools predict），读 HiIntent 包目录（jev.json + tokenizer.json + HiIntent.mlpackage）
  torch   读 runs/<name>/final.pt（HandLM fp32，--ckpt），用于 Linux 上对拍

  python predict.py --pkg /path/HiIntent --backend coreml --text "明早八点提醒我交报告" [--stage approval --agents both]
"""
from __future__ import annotations

import argparse
import json
import math
from pathlib import Path

import numpy as np

SAFER = ["recall", "chat", "note", "remind", "reply", "app", "task"]  # spec 8.2 第 3 条：越靠前越安全
MODES = ["note", "remind", "recall", "chat", "task", "reply", "app"]


def softmax(x, t=1.0):
    x = np.asarray(x, dtype=np.float64) / t
    e = np.exp(x - x.max())
    return e / e.sum()


def policy(probs_mode: dict, thresholds: dict, stage: str = "none", bias: dict | None = None) -> dict:
    """returns {"mode":..., "p":..., "acted_on": "top"|"safer", "top": [...]} 。bias 加在 logit（log p）上。"""
    lp = {m: math.log(max(probs_mode[m], 1e-12)) + (bias or {}).get(m, 0.0) for m in MODES}
    if stage == "none":
        lp["reply"] = -1e9
    z = softmax([lp[m] for m in MODES])
    p = dict(zip(MODES, z))
    order = sorted(MODES, key=lambda m: -p[m])
    top, second = order[0], order[1]
    if p[top] >= thresholds[top]:
        return {"mode": top, "p": p[top], "acted_on": "top", "probs": p}
    pick = min((top, second), key=SAFER.index)
    return {"mode": pick, "p": p[pick], "acted_on": "safer", "probs": p}


class Predictor:
    def __init__(self, pkg: str, backend: str = "coreml", variant: str = "jev.json", ckpt: str | None = None,
                 compute_units: str = "cpu_only"):
        from tokenizers import Tokenizer
        self.dir = Path(pkg)
        self.j = json.load(open(self.dir / variant))
        self.t = Tokenizer.from_file(str(self.dir / "tokenizer.json"))
        self.backend = backend
        self.temps = {h["name"]: h["temperature"] for h in self.j["heads"]}
        if backend == "coreml":
            import coremltools as ct
            units = {"cpu_only": ct.ComputeUnit.CPU_ONLY, "cpu_and_ne": ct.ComputeUnit.CPU_AND_NE,
                     "cpu_and_gpu": ct.ComputeUnit.CPU_AND_GPU, "all": ct.ComputeUnit.ALL}[compute_units]
            self.m = ct.models.MLModel(str(self.dir / "HiIntent.mlpackage"), compute_units=units)
        else:
            import torch
            from handlm import HandLM, cfg_from_hf
            from jevlib import BACKBONES, hf_path
            ck = torch.load(ckpt, map_location="cpu")
            cfg = cfg_from_hf(hf_path(ck["bb"]), BACKBONES[ck["bb"]]["family"], ck["cut"])
            cfg["alpha"] = self.j.get("residual_scale", 1.0)
            self.hm = HandLM(cfg, ck["base_sd"], ck["head_sd"], self.j["norm_eps"]).eval()
            self.torch = torch

    def encode(self, body: str) -> list[int]:
        j = self.j
        ids = self.t.encode(body, add_special_tokens=False).ids
        room = j["max_len"] - len(j["prefix_ids"]) - len(j["suffix_ids"])
        if len(ids) > room:
            ids = ids[:64] + ids[-(room - 64):]
        return j["prefix_ids"] + ids + j["suffix_ids"]

    def logits(self, ids: list[int]):
        L = next(s for s in self.j["shapes"] if s >= len(ids))
        a = np.full((1, L), self.j["pad_id"], dtype=np.int32)
        m = np.zeros((1, L), dtype=np.int32)
        a[0, L - len(ids):] = ids
        m[0, L - len(ids):] = 1
        if self.backend == "torch":
            with self.torch.no_grad():
                o = dict(zip(("mode", "where", "affirm"), self.hm(self.torch.from_numpy(a), self.torch.from_numpy(m))))
            return {k: v.numpy().reshape(-1) for k, v in o.items()}
        o = self.m.predict({"input_ids": a, "attention_mask": m})
        return {k: np.asarray(o[k], dtype=np.float32).reshape(-1) for k in ("mode", "where", "affirm")}

    def predict(self, ctx: dict) -> dict:
        from serialize import serialize
        lg = self.logits(self.encode(serialize(ctx)))
        out = {}
        for h in self.j["heads"]:
            p = softmax(lg[h["name"]], h["temperature"])
            out[h["name"]] = dict(zip(h["labels"], p.tolist()))
        return out

    def decide(self, ctx: dict, bias: dict | None = None) -> dict:
        pr = self.predict(ctx)
        d = policy(pr["mode"], self.j["thresholds"], ctx.get("stage", "none"), bias)
        d["where"] = max(pr["where"], key=pr["where"].get)
        d["affirm"] = max(pr["affirm"], key=pr["affirm"].get)
        return d


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--pkg", required=True)
    ap.add_argument("--backend", default="coreml")
    ap.add_argument("--variant", default="jev.json")
    ap.add_argument("--text", required=True)
    ap.add_argument("--via", default="typed")
    ap.add_argument("--stage", default="none")
    ap.add_argument("--stage-age", default="old")
    ap.add_argument("--agents", default="phone")
    ap.add_argument("--units", default="cpu_only")
    ap.add_argument("--ckpt")
    a = ap.parse_args()
    import sys
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    ctx = {"via": a.via, "stage": a.stage, "stage_age": a.stage_age if a.stage != "none" else "old", "last": "none",
           "last_age": "old", "agents": a.agents, "att": [], "ocr": "", "scene": [], "link": "", "text": a.text}
    P = Predictor(a.pkg, a.backend, a.variant, ckpt=a.ckpt, compute_units=a.units)
    d = P.decide(ctx)
    print(json.dumps({k: (v if k != "probs" else {m: round(x, 4) for m, x in v.items()}) for k, v in d.items()}, ensure_ascii=False))
