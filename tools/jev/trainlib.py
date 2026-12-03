"""训练/评估共用：JevNet（基座 + 头）、LoRA、训练循环、冻结头训练（缓存隐藏态）。"""
from __future__ import annotations

import math
import time

import torch
import torch.nn as nn
import torch.nn.functional as F

from jevlib import *  # noqa: F401,F403
from jevlib import (DEV, MODES, N_OUT, SL, FAMILY, BACKBONES, JevHead, base_forward, collate, head_loss, head_metrics,
                    length_batches, load_base, load_extra)

LORA_TARGETS = ["q_proj", "k_proj", "v_proj", "o_proj", "gate_proj", "up_proj", "down_proj"]


class JevNet(nn.Module):
    def __init__(self, base, head):
        super().__init__()
        self.base, self.head = base, head

    def forward(self, ids, am, pos):
        with torch.autocast(DEV, dtype=torch.bfloat16):
            h = base_forward(self.base, ids, am, pos)[:, -1]
        return self.head(h.float())


def make_head(bb, device=DEV):
    ex = load_extra(bb)
    off = FAMILY[BACKBONES[bb]["family"]]["norm_offset"]
    return JevHead(ex["norm_w"], ex["label_rows"], ex["eps"], off).to(device)


def make_net(bb, n_layers, lora_r=0, device=DEV):
    base = load_base(bb, n_layers, device=device)
    base.requires_grad_(False)
    if lora_r:
        from peft import LoraConfig, get_peft_model
        base = get_peft_model(base, LoraConfig(r=lora_r, lora_alpha=2 * lora_r, lora_dropout=0.0,
                                               target_modules=LORA_TARGETS))
    return JevNet(base, make_head(bb, device)).to(device)


@torch.no_grad()
def predict_logits(net, ids_list, pad_id, bs=128, device=DEV):
    net.eval()
    out = torch.zeros(len(ids_list), N_OUT)
    order = sorted(range(len(ids_list)), key=lambda i: len(ids_list[i]))
    for s in range(0, len(order), bs):
        idx = order[s:s + bs]
        ii, am, pos = collate([ids_list[i] for i in idx], pad_id, device)
        out[torch.tensor(idx)] = net(ii, am, pos).float().cpu()
    return out


def fit(net, tr_ids, ytr, va_ids, yva, pad_id, epochs=3, lr_lora=3e-4, lr_head=5e-4, bs=32, device=DEV, log=print,
        eval_each=True):
    lora = [p for n, p in net.base.named_parameters() if p.requires_grad]
    groups = [{"params": net.head.parameters(), "lr": lr_head, "weight_decay": 0.01}]
    if lora:
        groups.append({"params": lora, "lr": lr_lora, "weight_decay": 0.0})
    opt = torch.optim.AdamW(groups)
    base_lrs = [g["lr"] for g in opt.param_groups]
    steps_per = math.ceil(len(tr_ids) / bs)
    total = steps_per * epochs
    warm = max(1, int(0.05 * total))
    step = 0
    ytr_d = ytr.to(device)
    t0 = time.time()
    for ep in range(epochs):
        net.train()
        tot, n = 0.0, 0
        for idx in length_batches(tr_ids, bs, True, seed=ep):
            f = (step + 1) / warm if step < warm else 0.5 * (1 + math.cos(math.pi * (step - warm) / max(1, total - warm)))
            for g, b in zip(opt.param_groups, base_lrs):
                g["lr"] = b * f
            ii, am, pos = collate([tr_ids[i] for i in idx], pad_id, device)
            loss = head_loss(net(ii, am, pos), ytr_d[idx])
            opt.zero_grad(set_to_none=True)
            loss.backward()
            torch.nn.utils.clip_grad_norm_([p for g in opt.param_groups for p in g["params"]], 1.0)
            opt.step()
            step += 1
            tot += loss.item() * len(idx)
            n += len(idx)
            if step % 100 == 0:
                log(f"    step {step}/{total} loss {tot/n:.4f} ({time.time()-t0:.0f}s)")
        msg = f"  ep {ep+1}/{epochs} train_loss {tot/n:.4f} ({time.time()-t0:.0f}s)"
        if eval_each or ep == epochs - 1:
            lg = predict_logits(net, va_ids, pad_id, device=device)
            m = head_metrics(lg, yva)
            msg += f" val macroF1 {m['macro_f1']:.4f} acc {m['acc']:.4f}"
        log(msg)
    return predict_logits(net, va_ids, pad_id, device=device)


def val_loss(logits, y):
    return float(head_loss(logits, y))


# ---------------------------------------------------------------- 冻结骨干：缓存隐藏态 + 头训练
@torch.no_grad()
def cache_hidden(bb, cuts, ids_list, pad_id, device=DEV, bs=128):
    """返回 ([N, len(cuts), H] float32 的最后 token 隐藏态（未过 norm）, {cut: 全序列最大绝对值})。"""
    n_layers = max(cuts)
    base = load_base(bb, n_layers, dtype=torch.float32, device=device).eval()
    cap = {}
    maxabs = {c: 0.0 for c in cuts}
    cur_am = {}

    def mk(c):
        def hook(mod, inp, out):
            h = out[0] if isinstance(out, tuple) else out
            cap[c] = h[:, -1].float().cpu()
            m = cur_am["am"].unsqueeze(-1).bool()
            maxabs[c] = max(maxabs[c], float((h.float().abs() * m).max()))
        return hook

    hs = [base.layers[c - 1].register_forward_hook(mk(c)) for c in cuts]
    H = base.config.hidden_size
    X = torch.zeros(len(ids_list), len(cuts), H)
    order = sorted(range(len(ids_list)), key=lambda i: len(ids_list[i]))
    for s in range(0, len(order), bs):
        idx = order[s:s + bs]
        ii, am, pos = collate([ids_list[i] for i in idx], pad_id, device)
        cur_am["am"] = am
        with torch.autocast(DEV, dtype=torch.bfloat16):
            base_forward(base, ii, am, pos)
        for k, c in enumerate(cuts):
            X[torch.tensor(idx), k] = cap[c]
    for h in hs:
        h.remove()
    del base
    if DEV == "cuda":
        torch.cuda.empty_cache()
    return X, maxabs


def train_head_cached(bb, Xtr, ytr, Xva, yva, epochs=40, bs=256, lrs=(2e-4, 1e-3), device=DEV):
    """在缓存的隐藏态上训练 norm + 线性头。返回 (best 头, val logits, 选中的 lr)。"""
    best = None
    Xtr_d, ytr_d = Xtr.to(device), ytr.to(device)
    Xva_d = Xva.to(device)
    for lr in lrs:
        torch.manual_seed(0)
        head = make_head(bb, device)
        opt = torch.optim.AdamW(head.parameters(), lr=lr, weight_decay=0.01)
        n = len(Xtr_d)
        total = epochs * math.ceil(n / bs)
        step = 0
        for ep in range(epochs):
            perm = torch.randperm(n, device=device)
            for s in range(0, n, bs):
                idx = perm[s:s + bs]
                f = 0.5 * (1 + math.cos(math.pi * step / total))
                for g in opt.param_groups:
                    g["lr"] = lr * f
                loss = head_loss(head(Xtr_d[idx]), ytr_d[idx])
                opt.zero_grad()
                loss.backward()
                opt.step()
                step += 1
        with torch.no_grad():
            lg = head(Xva_d).cpu()
        m = head_metrics(lg, yva)
        if best is None or m["macro_f1"] > best[0]:
            best = (m["macro_f1"], head, lg, lr)
    return best[1], best[2], best[3]
