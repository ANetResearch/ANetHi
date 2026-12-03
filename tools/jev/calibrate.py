"""温度标定 + 阈值（build-your-own-jev calibrate-lm-head.py 的多头版）。

每个头一个标量温度，LBFGS 优化 log T 的 NLL，在 val 上拟合（where 只用 task 行，affirm 只用 reply 行）。
输出 ECE 前后、可靠性表；再在标定后的 mode 概率上为每个 mode 选阈值。
阈值规则：对 mode m，取最小的 t（步长 0.01，范围 [0.30, 0.95]），使 val 上
“预测为 m 且 p>=t”的精确率 >= 目标精确率（task 0.95，其余 0.90），且至少 20 条支持；再与 spec 默认阈值取 max
（val 与训练同分布，偏乐观，所以不低于 spec 默认值）。

用法: python calibrate.py --name final   ->  runs/<name>/calibration.json, calibration.md
"""
from __future__ import annotations

import argparse
import json

import numpy as np
import torch
import torch.nn as nn

from jevlib import *  # noqa: F401,F403
from jevlib import AFFIRM, HEADS, MODES, RUNS, SL, WHERE, ece_bins, load_jsonl

SPEC_THRESH = {"note": 0.6, "remind": 0.6, "recall": 0.6, "chat": 0.5, "task": 0.8, "reply": 0.6, "app": 0.75}
TARGET_PREC = {"task": 0.95}
DEFAULT_PREC = 0.90


def fit_temperature(logits: torch.Tensor, labels: torch.Tensor) -> float:
    lt = torch.zeros(1, requires_grad=True)
    opt = torch.optim.LBFGS([lt], lr=0.1, max_iter=200)
    loss_fn = nn.CrossEntropyLoss()

    def closure():
        opt.zero_grad()
        loss = loss_fn(logits / lt.exp(), labels)
        loss.backward()
        return loss

    opt.step(closure)
    return float(lt.exp().item())


def head_data(logits, y, h):
    col = {"mode": 0, "where": 1, "affirm": 2}[h]
    msk = y[:, col] >= 0
    return logits[msk][:, SL[h]].float(), y[msk][:, col]


def choose_thresholds(prob_mode: torch.Tensor, y_mode: torch.Tensor):
    conf, pred = prob_mode.max(1)
    out, detail = {}, {}
    for i, m in enumerate(MODES):
        sel = pred == i
        found = None
        for t in np.arange(0.30, 0.951, 0.01):
            s = sel & (conf >= t)
            n = int(s.sum())
            if n >= 20:
                prec = float((y_mode[s] == i).float().mean())
                if prec >= TARGET_PREC.get(m, DEFAULT_PREC):
                    found = round(float(t), 2)
                    break
        thr = max(found if found is not None else 0.95, SPEC_THRESH[m])
        s = sel & (conf >= thr)
        out[m] = round(thr, 2)
        detail[m] = {"found": found, "shipped": out[m], "n_pred": int(sel.sum()), "n_acted": int(s.sum()),
                     "precision_at_thr": float((y_mode[s] == i).float().mean()) if s.any() else None,
                     "coverage": float(s.sum() / max(1, int((y_mode == i).sum())))}
    return out, detail


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", default="final")
    a = ap.parse_args()
    d = RUNS / a.name
    v = torch.load(d / "val_logits.pt")
    lg, y = v["logits"], v["y"]
    res = {"temperatures": {}, "ece_before": {}, "ece_after": {}, "nll_before": {}, "nll_after": {}, "n": {}}
    md = ["# calibration", ""]
    probs_mode = None
    for h, labels in HEADS:
        L, Y = head_data(lg, y, h)
        T = fit_temperature(L, Y)
        res["temperatures"][h] = T
        res["n"][h] = int(len(Y))
        for name, t in (("before", 1.0), ("after", T)):
            p = torch.softmax(L / t, 1)
            rows, ece = ece_bins(p, Y)
            nll = float(nn.functional.cross_entropy(L / t, Y))
            res[f"ece_{name}"][h] = ece
            res[f"nll_{name}"][h] = nll
            md += [f"## {h} ({name}): T={t:.4f} n={len(Y)} ECE={ece:.4f} NLL={nll:.4f}", "",
                   "| bin | count | confidence | accuracy |", "|---|---:|---:|---:|"]
            md += [f"| ({lo:.1f}, {hi:.1f}] | {c} | {cf:.4f} | {ac:.4f} |" for lo, hi, c, cf, ac in rows]
            md.append("")
        if h == "mode":
            probs_mode = torch.softmax(L / T, 1)
            ymode = Y
    thr, detail = choose_thresholds(probs_mode, ymode)
    res["thresholds"] = thr
    res["threshold_detail"] = detail
    md += ["## thresholds (val, calibrated)", "", "| mode | found | shipped | predicted | acted | precision@thr | coverage |",
           "|---|---:|---:|---:|---:|---:|---:|"]
    for m in MODES:
        x = detail[m]
        pr = "-" if x["precision_at_thr"] is None else f"{x['precision_at_thr']:.3f}"
        md.append(f"| {m} | {x['found']} | {x['shipped']} | {x['n_pred']} | {x['n_acted']} | {pr} | {x['coverage']:.3f} |")
    json.dump(res, open(d / "calibration.json", "w"), indent=1)
    (d / "calibration.md").write_text("\n".join(md) + "\n")
    print("\n".join(md))


if __name__ == "__main__":
    main()
