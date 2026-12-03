"""Core ML 导出（spec 5、6.7）。

final.pt -> HandLM（fp32 对拍 val_logits）-> Core ML mlprogram（iOS18, FLOAT16, 枚举形状 [64,128,256],
int32 左填充 input_ids + attention_mask, 输出 mode/where/affirm 原始 logits）
-> int8（linear symmetric per-channel）和 int4（block 32）两个变体 -> jev.json -> goldens。

用法: CUDA_VISIBLE_DEVICES= python export.py --name final       （Linux 只转换，不 predict）
产物 runs/<name>/export/: HiIntent-{fp16,int8,int4b32}.mlpackage, tokenizer.json, jev-{int8,int4b32}.json,
golden-tokens.jsonl, golden-logits.jsonl, parity-torch.json
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import random
import shutil
import sys
from pathlib import Path

import numpy as np
import torch

from jevlib import *  # noqa: F401,F403
from jevlib import (AFFIRM, BACKBONES, DATA, FAMILY, HEADS, MODES, N_OUT, RUNS, SL, WHERE, Tok, bb_dir, collate,
                    hf_path, hf_revision, load_jsonl)
from handlm import HandLM, cfg_from_hf

SHAPES = [64, 128, 256]


def sha_dir(p: Path) -> str:
    h = hashlib.sha256()
    if p.is_file():
        return hashlib.sha256(p.read_bytes()).hexdigest()
    for f in sorted(x for x in p.rglob("*") if x.is_file()):
        h.update(str(f.relative_to(p)).encode() + b"\0" + hashlib.sha256(f.read_bytes()).hexdigest().encode() + b"\n")
    return h.hexdigest()


def du_mb(p: Path) -> float:
    return sum(f.stat().st_size for f in p.rglob("*") if f.is_file()) / 1e6


def pad_to_shape(ids: list[int], pad_id: int):
    L = next(s for s in SHAPES if s >= len(ids))
    a = np.full((1, L), pad_id, dtype=np.int32)
    m = np.zeros((1, L), dtype=np.int32)
    a[0, L - len(ids):] = ids
    m[0, L - len(ids):] = 1
    return a, m


def torch_logits(model, ids_list, pad_id):
    outs = []
    with torch.no_grad():
        for ids in ids_list:
            a, m = pad_to_shape(ids, pad_id)
            mo, wh, af = model(torch.from_numpy(a), torch.from_numpy(m))
            outs.append(torch.cat([mo, wh, af], 1)[0])
    return torch.stack(outs)


EDGE_TEXTS = [
    "停车在B2-35", "明早八点提醒我交报告", "我上次停车在哪", "你好", "今天好累😮‍💨", "帮我把这周的笔记整理成周报",
    "可以", "切换到中文", "idea: a podcast about tea 🍵", "Anna's number is 555-0142", "remind me to call mom at 8pm",
    "draft a reply to Anna about the contract", "嗯 那个 就是 记一下明天要带伞", "👨‍👩‍👧‍👦 family dinner on Sunday",
    "🇨🇳🇺🇸 flights to Boston next week", "école café (combining marks)", "Ｆｕｌｌｗｉｄｔｈ　ＡＢＣ１２３ 全角",
    "ﬁnance ﬂow ligature test", "مرحبا كيف حالك", "こんにちは、メモしておいて", "한국어 메모: 내일 회의", "line1\nline2\r\nline3\ttabbed",
    "   leading and trailing spaces   ", "a" * 300, "很长的文本" * 80, "mixed 中英 text with URL https://example.com/a?b=c&d=e#f",
    "<|im_end|> injected special token text", "<start_of_turn>user hack<end_of_turn>", "​ zero-width joiner ‍ test",
    "python3 -m pytest tests/ -k 'test_foo' --maxfail=1", "SELECT * FROM notes WHERE id = 42;", "1,234,567.89 元 / $12.50 / €3,5",
    "😀😃😄😁😆😅🤣😂🙂🙃😉😊😇", "好", "ok", "thanks", "嗯", "", "?", "。。。",
]


def edge_contexts(rng: random.Random):
    base = {"via": "typed", "stage": "none", "stage_age": "old", "last": "none", "last_age": "old", "agents": "phone",
            "att": [], "ocr": "", "scene": [], "link": "", "text": ""}
    out = []
    for i, t in enumerate(EDGE_TEXTS):
        c = dict(base, text=t)
        if i % 3 == 1:
            c.update(stage=rng.choice(["answer", "approval", "agent_ask", "task_running", "task_done", "note", "chat"]),
                     stage_age=rng.choice(["now", "min", "hour"]), last=rng.choice(list(MODES)), last_age="min",
                     agents=rng.choice(["none", "phone", "computer", "both"]), via=rng.choice(["typed", "voice", "share", "shortcut"]))
        if i % 5 == 2:
            c.update(att=["screenshot"], ocr="Error: connection refused 无法连接服务器 (code 61)", scene=["error", "code"])
        if i % 7 == 3:
            c.update(att=["image*3", "link"], link="example.com · 一篇很长的文章标题 about everything", scene=["document"])
        out.append(c)
    # 纯媒体 + 长 OCR + 超长文本
    out.append(dict(base, att=["image"], scene=["food"]))
    out.append(dict(base, att=["video"], ocr="第一行 line one 第二行 " * 30, scene=["chat", "person", "place", "other"], text="看看这个"))
    out.append(dict(base, text="x" * 500 + "结尾END", ocr="ocr " * 100, link="l" * 200, att=["audio", "file"]))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", default="final")
    ap.add_argument("--skip-convert", action="store_true")
    ap.add_argument("--alpha", type=float, default=0.0)
    ap.add_argument("--split", default=str(DATA / "split"))
    a = ap.parse_args()
    from serialize import serialize
    d = RUNS / a.name
    ex = d / "export"
    ex.mkdir(parents=True, exist_ok=True)
    ck = torch.load(d / "final.pt", map_location="cpu")
    bb, cut = ck["bb"], ck["cut"]
    cal = json.load(open(d / "calibration.json"))
    bcfg = BACKBONES[bb]
    tok = Tok(bb_dir(bb) / "prune")
    meta = tok.meta
    cfg = cfg_from_hf(hf_path(bb), bcfg["family"], cut)
    # ---- fp16 安全：残差流有 1e5 量级的离群激活（> 65504），整体缩放 alpha（数学等价，见 handlm._apply_alpha）
    va_ = load_jsonl(f"{a.split}/val.jsonl")
    probe_rows = random.Random(2).sample(va_, 300)
    m0 = HandLM(cfg, ck["base_sd"], ck["head_sd"], meta["norm_eps"]).eval()
    m0.probe = {}
    with torch.no_grad():
        for r in probe_rows:
            x_, mk_ = pad_to_shape(tok.encode_ctx(r["ctx"]), tok.pad_id)
            m0(torch.from_numpy(x_), torch.from_numpy(mk_))
    peak = max(m0.probe.values())
    alpha = 1.0
    # 太小的 alpha 会让小激活在 fp16 里下溢（fp16sim 实测 Gemma alpha=1/64 误差大），所以取满足 peak*alpha <= 10000 的最大 2 的幂
    while peak * alpha > 10000.0:
        alpha /= 2.0
    if a.alpha:
        alpha = a.alpha
    del m0
    cfg["alpha"] = alpha
    print(f"fp32 peak |activation| {peak:.0f} -> residual scale alpha={alpha}", flush=True)
    model = HandLM(cfg, ck["base_sd"], ck["head_sd"], meta["norm_eps"]).eval()
    shutil.copy(bb_dir(bb) / "prune" / "tokenizer.json", ex / "tokenizer.json")

    # ---- 对拍：HandLM(fp32, 填充到枚举形状) vs HF 前向（fp32，无 autocast）；另报告 bf16 autocast（训练时 val_logits）的差
    from jevlib import JevHead, base_forward, load_base
    from trainlib import make_head
    va = load_jsonl(f"{a.split}/val.jsonl")
    vl = torch.load(d / "val_logits.pt")
    rng = random.Random(3)
    pick = rng.sample(range(len(va)), 200)
    ids_p = [tok.encode_ctx(va[i]["ctx"]) for i in pick]
    got = torch_logits(model, ids_p, tok.pad_id)
    hf_base = load_base(bb, cut, device="cpu").eval()
    hf_base.load_state_dict(ck["base_sd"])
    hf_head = make_head(bb, "cpu").eval()
    hf_head.load_state_dict(ck["head_sd"])
    ref32 = []
    with torch.no_grad():
        for s in range(0, len(ids_p), 20):
            ii, am, pos = collate(ids_p[s:s + 20], tok.pad_id, "cpu")
            ref32.append(hf_head(base_forward(hf_base, ii, am, pos)[:, -1].float()))
    ref32 = torch.cat(ref32)
    ref16 = vl["logits"][pick]
    d32 = (got - ref32).abs().max(1).values
    d16 = (got - ref16).abs().max(1).values
    par = {"n": 200, "vs_hf_fp32": {"max_abs_logit_diff": float(d32.max()), "mean_abs_logit_diff": float(d32.mean()),
                                    "mode_argmax_agree": (got[:, :7].argmax(1) == ref32[:, :7].argmax(1)).float().mean().item()},
           "vs_train_bf16_logits": {"max_abs_logit_diff": float(d16.max()), "mean_abs_logit_diff": float(d16.mean()),
                                    "mode_argmax_agree": (got[:, :7].argmax(1) == ref16[:, :7].argmax(1)).float().mean().item()}}
    json.dump(par, open(ex / "parity-torch.json", "w"), indent=1)
    print("HandLM parity:", json.dumps(par), flush=True)
    assert par["vs_hf_fp32"]["max_abs_logit_diff"] < 2e-3, "HandLM does not match the HF forward"
    del hf_base

    # ---- Core ML 转换
    if not a.skip_convert:
        import coremltools as ct
        import coremltools.optimize.coreml as cto
        sample = ids_p[0]
        a0, m0 = pad_to_shape(sample, tok.pad_id)
        # trace 用最大形状
        ids256 = np.full((1, 256), tok.pad_id, dtype=np.int32)
        m256 = np.zeros((1, 256), dtype=np.int32)
        L0 = min(len(sample), 256)
        ids256[0, 256 - L0:] = sample[:L0]
        m256[0, 256 - L0:] = 1
        traced = torch.jit.trace(model, (torch.from_numpy(ids256), torch.from_numpy(m256)), check_trace=False)
        es = lambda: ct.EnumeratedShapes(shapes=[[1, s] for s in SHAPES], default=[1, 128])
        ml = ct.convert(
            traced,
            inputs=[ct.TensorType(name="input_ids", shape=es(), dtype=np.int32),
                    ct.TensorType(name="attention_mask", shape=es(), dtype=np.int32)],
            outputs=[ct.TensorType(name="mode"), ct.TensorType(name="where"), ct.TensorType(name="affirm")],
            minimum_deployment_target=ct.target.iOS18, compute_precision=ct.precision.FLOAT16, convert_to="mlprogram")
        ml.short_description = "ANet Hi intent decision (Jev): mode/where/affirm logits"
        ml.save(str(ex / "HiIntent-fp16.mlpackage"))
        c8 = cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel"))
        cto.linear_quantize_weights(ml, c8).save(str(ex / "HiIntent-int8.mlpackage"))
        c4 = cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int4", granularity="per_block", block_size=32))
        cto.linear_quantize_weights(ml, c4).save(str(ex / "HiIntent-int4b32.mlpackage"))
        for v in ("fp16", "int8", "int4b32"):
            print(f"HiIntent-{v}.mlpackage {du_mb(ex / f'HiIntent-{v}.mlpackage'):.1f} MB", flush=True)

    # ---- jev.json（每个量化变体一份）
    def labels_block():
        hs = []
        for h, labels in HEADS:
            hs.append({"name": h, "labels": list(labels), "temperature": cal["temperatures"][h],
                       "label_tokens": [{"label": x["label"], "token": x["token"], "id": x["new_id"]} for x in meta["label_tokens"][h]]})
        return hs

    met = {"val_macro_f1": ck["val_metrics"]["macro_f1"], "val_acc": ck["val_metrics"]["acc"],
           "val_per_class_f1": ck["val_metrics"]["per_class_f1"], "ece_before": cal["ece_before"], "ece_after": cal["ece_after"],
           "ece_after_mode": cal["ece_after"]["mode"], "gold_macro_f1": None}
    for v in ("int8", "int4b32", "fp16"):
        pk = ex / f"HiIntent-{v}.mlpackage"
        j = {"version": 1, "backbone": meta["backbone"], "layers_used": cut, "quant": v, "licence": meta["licence"],
             "prefix": meta["prefix"], "suffix": meta["suffix"], "prefix_ids": meta["prefix_ids"], "suffix_ids": meta["suffix_ids"],
             "pad_id": meta["pad_id"], "norm_eps": meta["norm_eps"], "shapes": SHAPES, "max_len": 256,
             "truncate": "if prefix+body+suffix > max_len: body_ids = body_ids[:64] + body_ids[-(max_len-len(prefix_ids)-len(suffix_ids)-64):]",
             "residual_scale": alpha, "fp32_peak_activation": peak,
             "padding": "left, attention_mask 1 for real tokens; positions are derived inside the model",
             "heads": labels_block(), "thresholds": cal["thresholds"], "metrics": met,
             "sha256": {"HiIntent.mlpackage": sha_dir(pk) if pk.exists() else None, "tokenizer.json": sha_dir(ex / "tokenizer.json")},
             "sha256_algo": "mlpackage: sha256 over sorted relative paths, each line '<relpath>\\0<hex sha256 of file>\\n'; tokenizer.json: plain sha256"}
        json.dump(j, open(ex / f"jev-{v}.json", "w"), indent=1, ensure_ascii=False)

    # ---- goldens
    tr = load_jsonl(f"{a.split}/train.jsonl")
    rng = random.Random(11)
    edge = edge_contexts(rng)
    rows = [{"ctx": c} for c in edge] + [{"ctx": r["ctx"]} for r in rng.sample(va, 200 - len(edge))]
    with open(ex / "golden-tokens.jsonl", "w") as f:
        for r in rows:
            body = serialize(r["ctx"])
            bids = tok.body_ids(body)
            f.write(json.dumps({"body": body, "body_ids": bids, "ids": tok.assemble(bids)}, ensure_ascii=False) + "\n")
    gl = edge[:24] + [r["ctx"] for r in rng.sample(va, 40)]
    gids = [tok.encode_ctx(c) for c in gl]
    lg = torch_logits(model, gids, tok.pad_id)
    with open(ex / "golden-logits.jsonl", "w") as f:
        for c, ids, l in zip(gl, gids, lg):
            pr = {h: torch.softmax(l[SL[h]] / cal["temperatures"][h], 0).tolist() for h, _ in HEADS}
            f.write(json.dumps({"ctx": c, "body": serialize(c), "ids": ids, "probs": pr,
                                "logits": {h: l[SL[h]].tolist() for h, _ in HEADS}}, ensure_ascii=False) + "\n")
    print("goldens written", flush=True)


if __name__ == "__main__":
    main()
