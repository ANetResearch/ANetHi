"""最终模型训练：选定 (backbone, cut, frozen|lora) 后在 train 全量上训练，保存合并后的权重。

输出 runs/<name>/: final.pt（base_sd 已合并 LoRA、head_sd、cut、bb）, val_logits.pt（val 的 12 维原始 logits + 标签）,
train.log。val 只用于 epoch 内评估/温度/阈值，不进训练。

用法: CUDA_VISIBLE_DEVICES=1 python train.py --bb qwen3-0.6b --cut 8 --mode lora --epochs 4 --name final
"""
from __future__ import annotations

import argparse
import json
import time

import torch

from jevlib import *  # noqa: F401,F403
from jevlib import DATA, RUNS, Tok, bb_dir, encode_rows, head_metrics, load_base, load_jsonl
from trainlib import cache_hidden, fit, make_head, make_net, predict_logits, train_head_cached


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bb", required=True)
    ap.add_argument("--cut", type=int, required=True)
    ap.add_argument("--mode", choices=["frozen", "lora"], required=True)
    ap.add_argument("--epochs", type=int, default=4)
    ap.add_argument("--lora-r", type=int, default=16)
    ap.add_argument("--lr-lora", type=float, default=3e-4)
    ap.add_argument("--lr-head", type=float, default=5e-4)
    ap.add_argument("--name", default="final")
    ap.add_argument("--split", default=str(DATA / "split"))
    a = ap.parse_args()
    out = RUNS / a.name
    out.mkdir(parents=True, exist_ok=True)
    logf = open(out / "train.log", "a")

    def log(s):
        print(s, flush=True)
        logf.write(s + "\n")
        logf.flush()

    tok = Tok(bb_dir(a.bb) / "prune")
    tr = load_jsonl(f"{a.split}/train.jsonl")
    va = load_jsonl(f"{a.split}/val.jsonl")
    tr_ids, ytr = encode_rows(tok, tr)
    va_ids, yva = encode_rows(tok, va)
    log(f"{a.bb} cut={a.cut} mode={a.mode} train={len(tr)} val={len(va)} args={vars(a)}")
    t0 = time.time()
    if a.mode == "lora":
        torch.manual_seed(0)
        net = make_net(a.bb, a.cut, lora_r=a.lora_r)
        lg = fit(net, tr_ids, ytr, va_ids, yva, tok.pad_id, epochs=a.epochs, lr_lora=a.lr_lora, lr_head=a.lr_head, log=log)
        merged = net.base.merge_and_unload()
        base_sd = {k: v.detach().cpu().float() for k, v in merged.state_dict().items()}
        head_sd = {k: v.detach().cpu().float() for k, v in net.head.state_dict().items()}
    else:
        Xtr, _ = cache_hidden(a.bb, [a.cut], tr_ids, tok.pad_id)
        Xva, _ = cache_hidden(a.bb, [a.cut], va_ids, tok.pad_id)
        head, lg, lr = train_head_cached(a.bb, Xtr[:, 0], ytr, Xva[:, 0], yva, epochs=max(40, a.epochs))
        base = load_base(a.bb, a.cut, device="cpu")
        base_sd = {k: v.detach().cpu().float() for k, v in base.state_dict().items()}
        head_sd = {k: v.detach().cpu().float() for k, v in head.state_dict().items()}
    m = head_metrics(lg, yva)
    log(f"val: macroF1 {m['macro_f1']:.4f} acc {m['acc']:.4f} where {m['where_acc']} affirm {m['affirm_acc']} "
        f"per-class {json.dumps({k: round(v, 3) for k, v in m['per_class_f1'].items()})} ({time.time()-t0:.0f}s)")
    torch.save({"bb": a.bb, "cut": a.cut, "mode": a.mode, "base_sd": base_sd, "head_sd": head_sd,
                "args": vars(a), "val_metrics": m}, out / "final.pt")
    torch.save({"logits": lg, "y": yva, "ids": [r["id"] for r in va]}, out / "val_logits.pt")
    log(f"saved {out/'final.pt'}")


if __name__ == "__main__":
    main()
