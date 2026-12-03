"""bakeoff：backbone x 层截断 x {Jev 冻结头, Jev+ LoRA}。

冻结头：一次前向缓存各截断层的最后 token 隐藏态，再在缓存上训练 norm+线性头（秒级）。
LoRA：只前向到截断层，LoRA(r=16, q/k/v/o/gate/up/down) + norm + 头一起训。
结果追加到 runs/<bb>/bakeoff/results.jsonl（已有 (cut,mode) 的跳过），report 由 bakeoff_report.py 汇总。

用法: CUDA_VISIBLE_DEVICES=1 python bakeoff.py --bb qwen3-0.6b [--only frozen|lora] [--lora-epochs 3]
"""
from __future__ import annotations

import argparse
import json
import time

import torch

from jevlib import *  # noqa: F401,F403
from jevlib import (BACKBONES, DATA, Tok, bb_dir, count_params, est_size_mb, encode_rows, head_metrics, load_jsonl)
from trainlib import cache_hidden, fit, make_net, train_head_cached, val_loss


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bb", required=True)
    ap.add_argument("--only", choices=["frozen", "lora"])
    ap.add_argument("--lora-epochs", type=int, default=3)
    ap.add_argument("--lora-r", type=int, default=16)
    ap.add_argument("--cuts", type=int, nargs="*")
    ap.add_argument("--lora-cuts", type=int, nargs="*")
    ap.add_argument("--split", default=str(DATA / "split"))
    ap.add_argument("--tag", default="")
    a = ap.parse_args()
    cfg = BACKBONES[a.bb]
    out = bb_dir(a.bb) / "bakeoff"
    out.mkdir(parents=True, exist_ok=True)
    resf = out / f"results{a.tag}.jsonl"
    done = set()
    if resf.exists():
        for l in open(resf):
            r = json.loads(l)
            done.add((r["cut"], r["mode"]))
    tok = Tok(bb_dir(a.bb) / "prune")
    tr = load_jsonl(f"{a.split}/train.jsonl")
    va = load_jsonl(f"{a.split}/val.jsonl")
    tr_ids, ytr = encode_rows(tok, tr)
    va_ids, yva = encode_rows(tok, va)
    V = tok.meta["V_new"]
    print(f"{a.bb}: train {len(tr)} val {len(va)} V={V}", flush=True)

    def record(cut, mode, m, lg, secs, extra=None):
        p = count_params(a.bb, cut, V)
        r = {"bb": a.bb, "cut": cut, "mode": mode, **m, "val_loss": val_loss(lg, yva),
             "params_M": (p["emb"] + p["linear"] + p["head"]) / 1e6, "emb_M": p["emb"] / 1e6,
             "size_mb": est_size_mb(p), "secs": secs, **(extra or {})}
        with resf.open("a") as f:
            f.write(json.dumps(r) + "\n")
        print(f"[{a.bb} cut={cut} {mode}] macroF1 {m['macro_f1']:.4f} where {m['where_acc']} affirm {m['affirm_acc']} "
              f"size int8 {r['size_mb']['int8']:.0f}MB int4 {r['size_mb']['int4']:.0f}MB ({secs:.0f}s)", flush=True)

    cuts = a.cuts or cfg["cuts"]
    if a.only != "lora":
        todo = [c for c in cuts if (c, "frozen") not in done]
        if todo:
            t0 = time.time()
            Xtr, mx = cache_hidden(a.bb, cuts, tr_ids, tok.pad_id)
            Xva, _ = cache_hidden(a.bb, cuts, va_ids, tok.pad_id)
            print(f"cached hidden states in {time.time()-t0:.0f}s; max |activation| per cut: "
                  + " ".join(f"{c}:{mx[c]:.0f}" for c in cuts), flush=True)
            for k, c in enumerate(cuts):
                if c not in todo:
                    continue
                t1 = time.time()
                head, lg, lr = train_head_cached(a.bb, Xtr[:, k], ytr, Xva[:, k], yva)
                record(c, "frozen", head_metrics(lg, yva), lg, time.time() - t1,
                       {"lr": lr, "max_abs_act": mx[c]})
    if a.only != "frozen":
        for c in (a.lora_cuts or cfg["lora_cuts"]):
            if (c, "lora") in done:
                continue
            t1 = time.time()
            net = make_net(a.bb, c, lora_r=a.lora_r)
            lg = fit(net, tr_ids, ytr, va_ids, yva, tok.pad_id, epochs=a.lora_epochs, log=lambda s: print(s, flush=True))
            record(c, "lora", head_metrics(lg, yva), lg, time.time() - t1, {"lora_r": a.lora_r, "epochs": a.lora_epochs})
            del net


if __name__ == "__main__":
    main()
