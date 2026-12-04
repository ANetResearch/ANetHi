"""Linux 端：为 Mac 生成输入（val 500 行 / gold 全部），以及读回 Mac logits 后的评估（对拍 torch、gold 指标）。

  python evaltools.py inputs --name final --split <split> --gold <a.jsonl> [<b.jsonl> ...] [--gold-name gold goldb ...] --out <dir>
  python evaltools.py parity --name final --mac <dir>/mac-<variant>-<units>.jsonl --tag int8
  python evaltools.py gold   --name final --mac <dir>/gold-<variant>.jsonl --gold <gold.jsonl> --tag int8
"""
from __future__ import annotations

import argparse
import json
import random
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np
import torch

from jevlib import *  # noqa: F401,F403
from jevlib import AFFIRM, HEADS, MODES, RUNS, SL, WHERE, Tok, bb_dir, confusion, ece_bins, head_metrics, load_jsonl, macro_f1, row_targets
from predict import policy, softmax


def cmd_inputs(a):
    ck = torch.load(RUNS / a.name / "final.pt", map_location="cpu")
    tok = Tok(bb_dir(ck["bb"]) / "prune")
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    va = load_jsonl(f"{a.split}/val.jsonl")
    vl = torch.load(RUNS / a.name / "val_logits.pt")
    pick = sorted(random.Random(5).sample(range(len(va)), 500))
    from serialize import serialize
    with open(out / "val500.jsonl", "w") as f:
        for i in pick:
            f.write(json.dumps({"id": va[i]["id"], "ids": tok.encode_ctx(va[i]["ctx"])}) + "\n")
    torch.save({"pick": pick, "logits": vl["logits"][pick], "y": vl["y"][pick]}, out / "val500-torch.pt")
    for gp, gn in zip(a.gold, a.gold_name):
        g = load_jsonl(gp)
        with open(out / f"{gn}.jsonl", "w") as f:
            for r in g:
                f.write(json.dumps({"id": r["id"], "ids": tok.encode_ctx(r["ctx"])}) + "\n")
    print("inputs written", out)


def read_mac(p):
    d = {}
    for l in open(p):
        r = json.loads(l)
        d[r["id"]] = torch.tensor(r["mode"] + r["where"] + r["affirm"])
    return d


def cmd_parity(a):
    base = Path(a.base)
    t = torch.load(base / "val500-torch.pt")
    ids = [json.loads(l)["id"] for l in open(base / "val500.jsonl")]
    mac = read_mac(a.mac)
    M = torch.stack([mac[i] for i in ids])
    T = t["logits"]
    cal = json.load(open(RUNS / a.name / "calibration.json"))
    res = {"n": len(ids)}
    for h, labels in HEADS:
        pm, pt = M[:, SL[h]], T[:, SL[h]]
        prm = torch.softmax(pm / cal["temperatures"][h], 1)
        prt = torch.softmax(pt / cal["temperatures"][h], 1)
        res[h] = {"argmax_agree": float((pm.argmax(1) == pt.argmax(1)).float().mean()),
                  "max_abs_prob_diff": float((prm - prt).abs().max()), "mean_abs_prob_diff": float((prm - prt).abs().mean()),
                  "max_abs_logit_diff": float((pm - pt).abs().max())}
    # 在 val500 上，Core ML 的 mode 宏 F1 vs torch
    y = t["y"]
    res["val500_macro_f1_coreml"] = head_metrics(M, y)["macro_f1"]
    res["val500_macro_f1_torch"] = head_metrics(T, y)["macro_f1"]
    print(json.dumps(res, indent=1))
    json.dump(res, open(a.mac + ".parity.json", "w"), indent=1)


def cmd_gold(a):
    from serialize import serialize
    g = load_jsonl(a.gold)
    cal = json.load(open(RUNS / a.name / "calibration.json"))
    mac = read_mac(a.mac)
    M = torch.stack([mac[r["id"]] for r in g])
    y = torch.tensor([row_targets(r) for r in g])
    m = head_metrics(M, y)
    pm = M[:, SL["mode"]].argmax(1).numpy()
    gold_m = y[:, 0].numpy()
    cm = confusion(pm, gold_m)
    res = {"n": len(g), "macro_f1": m["macro_f1"], "acc": m["acc"], "per_class_f1": m["per_class_f1"],
           "where_acc": m["where_acc"], "affirm_acc": m["affirm_acc"], "confusion": cm.tolist()}
    # ECE（温度来自 val，不在 gold 上调整，仅作信息）
    for h, labels in HEADS:
        col = {"mode": 0, "where": 1, "affirm": 2}[h]
        msk = y[:, col] >= 0
        if msk.any():
            p = torch.softmax(M[msk][:, SL[h]] / cal["temperatures"][h], 1)
            res[f"ece_{h}"] = ece_bins(p, y[msk][:, col])[1]
    # 带策略（阈值 + 安全回退 + reply 约束）的最终动作
    thr = cal["thresholds"]
    acted = []
    fallback = 0
    for r, row in zip(g, M):
        pr = dict(zip(MODES, softmax(row[SL["mode"]].numpy(), cal["temperatures"]["mode"]).tolist()))
        d = policy(pr, thr, r["ctx"]["stage"])
        acted.append(MODES.index(d["mode"]))
        fallback += d["acted_on"] == "safer"
    acted = np.array(acted)
    pf, pcl = macro_f1(acted, gold_m)
    res["policy"] = {"macro_f1": pf, "per_class_f1": dict(zip(MODES, pcl)), "fallback_rate": fallback / len(g),
                     "task_precision": float((gold_m[acted == 4] == 4).mean()) if (acted == 4).any() else None,
                     "task_started": int((acted == 4).sum()),
                     "task_started_wrongly": int(((acted == 4) & (gold_m != 4)).sum())}
    # 最坏混淆（样例）
    pairs = Counter()
    ex = defaultdict(list)
    for r, p_, g_ in zip(g, pm, gold_m):
        if p_ != g_:
            k = (MODES[g_], MODES[p_])
            pairs[k] += 1
            if len(ex[k]) < 3:
                ex[k].append({"id": r["id"], "stage": r["ctx"]["stage"], "text": r["ctx"]["text"][:90], "ocr": r["ctx"]["ocr"][:40]})
    res["top_confusions"] = [{"gold": k[0], "pred": k[1], "n": n, "examples": ex[k]} for k, n in pairs.most_common(10)]
    # 分语言/分 via/分 stage
    for key in ("lang", "via", "stage"):
        grp = defaultdict(list)
        for i, r in enumerate(g):
            grp[r.get(key) if key == "lang" else r["ctx"][key]].append(i)
        res[f"by_{key}"] = {k: {"n": len(ix), "acc": float((pm[ix] == gold_m[ix]).mean())} for k, ix in sorted(grp.items())}
    print(json.dumps({k: v for k, v in res.items() if k not in ("top_confusions",)}, indent=1)[:3000])
    json.dump(res, open(a.mac + ".gold.json", "w"), indent=1, ensure_ascii=False)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["inputs", "parity", "gold"])
    ap.add_argument("--name", default="final")
    ap.add_argument("--split")
    ap.add_argument("--gold", nargs="+", help="inputs: one or more labelled jsonl files (written as <gold-name>.jsonl); gold: the labelled file")
    ap.add_argument("--gold-name", nargs="+", help="inputs: output names for --gold files (default: gold)")
    ap.add_argument("--out")
    ap.add_argument("--base")
    ap.add_argument("--mac")
    ap.add_argument("--tag")
    a = ap.parse_args()
    if a.cmd == "inputs":
        a.gold = a.gold or []
        a.gold_name = a.gold_name or ["gold"] * len(a.gold)
        assert len(a.gold) == len(a.gold_name)
    else:
        a.gold = a.gold[0] if a.gold else None
    {"inputs": cmd_inputs, "parity": cmd_parity, "gold": cmd_gold}[a.cmd](a)
