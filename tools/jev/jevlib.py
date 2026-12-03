"""TRAIN 阶段共用库：backbone 配置、prompt 包装、分词、批处理、指标、模型（JevNet）。

约定（见 docs/design/intent/00-spec.md 第 1、5、6 节）：
- 一个 prompt = prefix + body + suffix，一次前向，取最后一个 token（左填充，所以就是 [-1]）的隐藏状态，
  过（可训练、由 backbone 末层 norm 初始化的）RMSNorm，再接三个头，合并成一个 Linear(H, 12)：
  mode 7 行 [0:7]，where 2 行 [7:9]，affirm 3 行 [9:12]。每个头的行用 backbone LM head 中
  “每个标签一个候选 token”的行初始化。
- where 只在 task 行上算损失，affirm 只在 reply 行上算损失（其它行 mask）。
- position_ids 由 attention_mask 的 cumsum 得出（左填充时真实 token 的位置与不填充时一致）。
"""
from __future__ import annotations

import json
import math
import os
import random
import sys
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

ROOT = Path(os.environ.get("JEV_ROOT", "/data60T/anethi-jev"))
DATA = Path(os.environ.get("JEV_DATA", ROOT / "data"))
RUNS = Path(os.environ.get("JEV_RUNS", ROOT / "runs"))

# 设备：cmax 上 GPU 1 坏了（nvidia-smi: "GPU requires reset"，cuInit 失败），GPU 0 不属于我们，
# 所以全部在 CPU 上用 AMX bf16 训练。需要 GPU 时显式 JEV_DEVICE=cuda。
DEV = os.environ.get("JEV_DEVICE", "cpu")
torch.set_num_threads(int(os.environ.get("JEV_THREADS", "96")))

MODES = ("note", "remind", "recall", "chat", "task", "reply", "app")
WHERE = ("phone", "computer")
AFFIRM = ("yes", "no", "other")
HEADS = (("mode", MODES), ("where", WHERE), ("affirm", AFFIRM))
N_OUT = len(MODES) + len(WHERE) + len(AFFIRM)  # 12
SL = {"mode": slice(0, 7), "where": slice(7, 9), "affirm": slice(9, 12)}
MAX_LEN = 256
BODY_HEAD = 64  # 超长时保留 body 前 64 个 token + 尽可能多的尾部 token

# ---------------------------------------------------------------- backbones
FAMILY = {
    "qwen": dict(
        prefix="<|im_start|>user\nClassify the intent of this message.\n",
        suffix="\n<|im_end|>\n<|im_start|>assistant\nmode:",
        pad="<|endoftext|>",
        keep_specials=["<|endoftext|>", "<|im_start|>", "<|im_end|>"],
        norm_offset=0.0,
    ),
    "gemma": dict(
        prefix="<bos><start_of_turn>user\nClassify the intent of this message.\n",
        suffix="\n<end_of_turn>\n<start_of_turn>model\nmode:",
        pad="<pad>",
        keep_specials=["<pad>", "<eos>", "<bos>", "<unk>", "<start_of_turn>", "<end_of_turn>"],
        norm_offset=1.0,
    ),
}

BACKBONES = {
    "qwen3-0.6b": dict(hf="Qwen/Qwen3-0.6B", family="qwen", licence="Apache-2.0",
                       cuts=[4, 6, 8, 10, 12, 14, 16, 20, 24, 28], lora_cuts=[6, 8, 12, 16, 28]),
    "gemma3-270m": dict(hf="unsloth/gemma-3-270m-it", family="gemma",
                        licence="Gemma Terms of Use (not OSI; mirror of google/gemma-3-270m-it)",
                        cuts=[4, 6, 8, 10, 12, 14, 16, 18], lora_cuts=[6, 10, 14, 18]),
    "qwen3-1.7b": dict(hf="Qwen/Qwen3-1.7B", family="qwen", licence="Apache-2.0",
                       cuts=[8, 12, 16, 20, 24, 28], lora_cuts=[12, 28]),
}

# 标签词候选（按顺序取第一个在 backbone 词表里是单 token 的）
LABEL_CANDIDATES = {
    "note": [" note", " Note", "note"], "remind": [" remind", " Remind", " reminder"],
    "recall": [" recall", " Recall", " search"], "chat": [" chat", " Chat", " talk"],
    "task": [" task", " Task", " do"], "reply": [" reply", " Reply", " respond"],
    "app": [" app", " App", " command"],
    "phone": [" phone", " Phone", " mobile"], "computer": [" computer", " Computer", " desktop"],
    "yes": [" yes", " Yes", "yes"], "no": [" no", " No", "no"], "other": [" other", " Other", " else"],
}


def bb_dir(bb: str) -> Path:
    return RUNS / bb


def hf_path(bb: str) -> Path:
    """本地模型目录（在 Ink93 下载后 rsync 到 cmax；cmax 到 huggingface.co 太慢）。"""
    return ROOT / "hf" / "models" / BACKBONES[bb]["hf"].replace("/", "_")


def hf_revision(bb: str) -> str:
    try:
        r = json.load(open(hf_path(bb) / "REVISION.json"))
        return f'{r["repo"]}@{r["sha"]}'
    except Exception:
        return BACKBONES[bb]["hf"]


# ---------------------------------------------------------------- rows / tokenizer
def load_jsonl(p) -> list[dict]:
    return [json.loads(l) for l in open(p, encoding="utf-8") if l.strip()]


def row_targets(r: dict):
    m = MODES.index(r["mode"])
    w = WHERE.index(r["where"]) if r.get("where") else -100
    a = AFFIRM.index(r["affirm"]) if r.get("affirm") else -100
    return m, w, a


class Tok:
    """裁剪后的分词器（tokenizer.json）+ prefix/suffix ids。body 里的特殊 token 文本不会被解析
    （裁剪后的 tokenizer.json 没有 added_tokens），prefix/suffix 的 id 是固定的。"""

    def __init__(self, d: Path):
        from tokenizers import Tokenizer
        self.dir = Path(d)
        self.t = Tokenizer.from_file(str(self.dir / "tokenizer.json"))
        self.meta = json.load(open(self.dir / "meta.json"))
        self.prefix_ids = self.meta["prefix_ids"]
        self.suffix_ids = self.meta["suffix_ids"]
        self.pad_id = self.meta["pad_id"]

    def body_ids(self, body: str) -> list[int]:
        return self.t.encode(body, add_special_tokens=False).ids

    def assemble(self, body_ids: list[int]) -> list[int]:
        room = MAX_LEN - len(self.prefix_ids) - len(self.suffix_ids)
        if len(body_ids) > room:
            tail = room - BODY_HEAD
            body_ids = body_ids[:BODY_HEAD] + body_ids[-tail:]
        return self.prefix_ids + body_ids + self.suffix_ids

    def encode_body(self, body: str) -> list[int]:
        return self.assemble(self.body_ids(body))

    def encode_ctx(self, ctx: dict) -> list[int]:
        from serialize import serialize
        return self.encode_body(serialize(ctx))

    def encode_many(self, bodies: list[str]) -> list[list[int]]:
        encs = self.t.encode_batch(bodies, add_special_tokens=False)
        return [self.assemble(e.ids) for e in encs]


def encode_rows(tok: Tok, rows: list[dict]):
    from serialize import serialize
    ids = tok.encode_many([serialize(r["ctx"]) for r in rows])
    y = torch.tensor([row_targets(r) for r in rows], dtype=torch.long)
    return ids, y


def collate(ids_list: list[list[int]], pad_id: int, device="cpu"):
    L = max(len(x) for x in ids_list)
    n = len(ids_list)
    ii = torch.full((n, L), pad_id, dtype=torch.long)
    am = torch.zeros((n, L), dtype=torch.long)
    for i, x in enumerate(ids_list):
        ii[i, L - len(x):] = torch.tensor(x)
        am[i, L - len(x):] = 1
    pos = (am.cumsum(1) - 1).clamp(min=0)
    return ii.to(device), am.to(device), pos.to(device)


def length_batches(ids_list, bs, shuffle, seed=0):
    """按长度分桶的批：先打乱，再每 bs*50 个排序切批，批间再打乱。"""
    idx = list(range(len(ids_list)))
    rng = random.Random(seed)
    if shuffle:
        rng.shuffle(idx)
    out = []
    chunk = bs * 50
    for s in range(0, len(idx), chunk):
        part = sorted(idx[s:s + chunk], key=lambda i: len(ids_list[i]))
        out += [part[j:j + bs] for j in range(0, len(part), bs)]
    if shuffle:
        rng.shuffle(out)
    return out


# ---------------------------------------------------------------- metrics
def macro_f1(pred, gold, n=7):
    pred, gold = np.asarray(pred), np.asarray(gold)
    f1s = []
    for c in range(n):
        tp = int(((pred == c) & (gold == c)).sum())
        fp = int(((pred == c) & (gold != c)).sum())
        fn = int(((pred != c) & (gold == c)).sum())
        p = tp / (tp + fp) if tp + fp else 0.0
        r = tp / (tp + fn) if tp + fn else 0.0
        f1s.append(2 * p * r / (p + r) if p + r else 0.0)
    return float(np.mean(f1s)), f1s


def confusion(pred, gold, n=7):
    m = np.zeros((n, n), dtype=int)
    for g, p in zip(gold, pred):
        m[g, p] += 1
    return m


def head_metrics(logits: torch.Tensor, y: torch.Tensor) -> dict:
    """logits [N,12] (或已按头切开)，y [N,3]。返回 mode 宏 F1、各类 F1、where/affirm 准确率。"""
    lm = logits[:, SL["mode"]]
    pm = lm.argmax(1).numpy()
    mf, f1s = macro_f1(pm, y[:, 0].numpy())
    out = {"macro_f1": mf, "per_class_f1": dict(zip(MODES, f1s)),
           "acc": float((pm == y[:, 0].numpy()).mean())}
    for h, col in (("where", 1), ("affirm", 2)):
        msk = y[:, col] >= 0
        if msk.any():
            p = logits[msk][:, SL[h]].argmax(1)
            out[h + "_acc"] = float((p == y[msk][:, col]).float().mean())
        else:
            out[h + "_acc"] = None
    return out


def ece_bins(probs: torch.Tensor, labels: torch.Tensor, bins=10):
    conf, pred = probs.max(1)
    ok = (pred == labels).float()
    edges = torch.linspace(0, 1, bins + 1)
    rows = []
    for lo, hi in zip(edges[:-1], edges[1:]):
        m = (conf > lo) & (conf <= hi)
        c = int(m.sum())
        rows.append((float(lo), float(hi), c, float(conf[m].mean()) if c else 0.0, float(ok[m].mean()) if c else 0.0))
    tot = sum(r[2] for r in rows)
    ece = sum(r[2] / tot * abs(r[3] - r[4]) for r in rows) if tot else 0.0
    return rows, ece


# ---------------------------------------------------------------- model
class RMSNorm(nn.Module):
    def __init__(self, w: torch.Tensor, eps=1e-6, offset=0.0):
        super().__init__()
        self.weight = nn.Parameter(w.clone().float())
        self.eps, self.offset = eps, offset

    def forward(self, x):
        x = x.float()
        x = x * torch.rsqrt(x.pow(2).mean(-1, keepdim=True) + self.eps)
        return x * (self.offset + self.weight)


class JevHead(nn.Module):
    """norm（初始化自 backbone 末层 norm） + Linear(H, 12)（行初始化自 LM head 的标签 token 行）。"""

    def __init__(self, norm_w, rows, eps=1e-6, offset=0.0):
        super().__init__()
        self.norm = RMSNorm(norm_w, eps, offset)
        self.fc = nn.Linear(rows.shape[1], N_OUT)
        with torch.no_grad():
            self.fc.weight.copy_(rows.float())
            self.fc.bias.zero_()

    def forward(self, h):
        return self.fc(self.norm(h))


def head_loss(logits, y):
    lm = F.cross_entropy(logits[:, SL["mode"]], y[:, 0])
    loss = lm
    for h, col in (("where", 1), ("affirm", 2)):
        msk = y[:, col] >= 0
        if msk.any():
            loss = loss + F.cross_entropy(logits[msk][:, SL[h]], y[msk][:, col])
    return loss


def load_extra(bb: str):
    """prune_vocab.py 存下的 backbone 附带物：末层 norm 权重、标签行（原 LM head）、eps。"""
    return torch.load(bb_dir(bb) / "prune" / "extra.pt", map_location="cpu")


def load_base(bb: str, n_layers: int, dtype=torch.float32, device=DEV, pruned=True):
    """HF 基座（AutoModel），只留前 n_layers 层，末层 norm 换成 Identity，词表裁剪到 keep_ids。"""
    from transformers import AutoModel
    cfg = BACKBONES[bb]
    m = AutoModel.from_pretrained(str(hf_path(bb)), dtype=dtype, attn_implementation="sdpa")
    m.layers = nn.ModuleList(list(m.layers)[:n_layers])
    m.config.num_hidden_layers = n_layers
    if getattr(m.config, "layer_types", None):
        m.config.layer_types = m.config.layer_types[:n_layers]
    m.norm = nn.Identity()
    if pruned:
        keep = json.load(open(bb_dir(bb) / "prune" / "keep_ids.json"))
        w = m.embed_tokens.weight.data[torch.tensor(keep)].clone()
        m.embed_tokens.weight = nn.Parameter(w)
        m.embed_tokens.num_embeddings = len(keep)
        m.embed_tokens.padding_idx = None
        m.config.vocab_size = len(keep)
    m.config.use_cache = False
    return m.to(device)


def base_forward(base, ids, am, pos):
    out = base(input_ids=ids, attention_mask=am, position_ids=pos, use_cache=False)
    return out.last_hidden_state


def count_params(bb: str, n_layers: int, vocab: int):
    """裁剪词表后 n_layers 层的参数分解：embedding、层内线性（量化目标）、norm 等。"""
    from transformers import AutoConfig
    c = AutoConfig.from_pretrained(str(hf_path(bb)))
    c = getattr(c, "text_config", c)
    H, I = c.hidden_size, c.intermediate_size
    nh, nkv = c.num_attention_heads, c.num_key_value_heads
    hd = getattr(c, "head_dim", H // nh)
    attn = H * nh * hd + 2 * H * nkv * hd + nh * hd * H
    mlp = 3 * H * I
    lin = n_layers * (attn + mlp)
    emb = vocab * H
    return {"emb": emb, "linear": lin, "head": N_OUT * H, "H": H, "per_layer": attn + mlp}


def est_size_mb(p: dict) -> dict:
    n = p["emb"] + p["linear"] + p["head"]
    return {"fp16": n * 2 / 1e6, "int8": n * (1 + 2 / p["H"]) / 1e6, "int4": n * (0.5 + 2 / 32) / 1e6}
