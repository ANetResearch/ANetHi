"""词表裁剪（spec 6.6）。

keep 集 = 数据里出现过的 token + 全部纯 CJK 片（<=3 字）+ 全部 ASCII 片（<=3 字符）+ 256 个字节基础符号
          + 模板用到的特殊 token + 标签词 token，再对 BPE 合并做“父节点闭包”（保留的 token 的合并来源也保留）。
裁剪后的 tokenizer.json：词表按原 id 顺序重新编号；merges 只保留两个父节点和结果都在 keep 集里的；
清空 added_tokens 和 post_processor（body 里出现 "<|im_end|>" 之类的字面文本不会被当作特殊 token；
prefix/suffix 的 id 固定写在 meta.json / jev.json 里）。

语料只用生成数据（verify 之前的 raw，是 verified 的超集），不看 gold。
输出 runs/<bb>/prune/{tokenizer.json, keep_ids.json, meta.json, extra.pt, report.md}
  extra.pt: 末层 norm 权重、标签行（原 LM head 里每个标签一个 token 的行，[12,H]）、eps。

用法: python prune_vocab.py --bb qwen3-0.6b [--cjk-max 3] [--ascii-max 3]
"""
from __future__ import annotations

import argparse
import json
import re
import time
from collections import Counter

import torch

from jevlib import *  # noqa: F401,F403
from jevlib import BACKBONES, FAMILY, HEADS, LABEL_CANDIDATES, ROOT, DATA, MAX_LEN, bb_dir, hf_path, hf_revision


def bytes_to_unicode():
    bs = list(range(ord("!"), ord("~") + 1)) + list(range(ord("¡"), ord("¬") + 1)) + list(range(ord("®"), ord("ÿ") + 1))
    cs = bs[:]
    n = 0
    for b in range(256):
        if b not in bs:
            bs.append(b)
            cs.append(256 + n)
            n += 1
    return dict(zip(bs, [chr(c) for c in cs]))


B2U = bytes_to_unicode()
U2B = {v: k for k, v in B2U.items()}


def is_cjk_char(ch: str) -> bool:
    o = ord(ch)
    return (0x3400 <= o <= 0x4DBF or 0x4E00 <= o <= 0x9FFF or 0xF900 <= o <= 0xFAFF
            or 0x3000 <= o <= 0x303F or 0xFF00 <= o <= 0xFFEF)


def piece_text(tok: str, bytelevel: bool):
    if bytelevel:
        try:
            return bytes(U2B[c] for c in tok).decode("utf-8")
        except (KeyError, UnicodeDecodeError):
            return None
    if re.fullmatch(r"<0x[0-9A-Fa-f]{2}>", tok):
        return None
    return tok.replace("▁", " ")


def merge_pair(m):
    return (m[0], m[1]) if isinstance(m, list) else tuple(m.split(" ", 1))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bb", required=True)
    ap.add_argument("--cjk-max", type=int, default=3)
    ap.add_argument("--ascii-max", type=int, default=3)
    a = ap.parse_args()
    from tokenizers import Tokenizer
    from serialize import serialize
    import rows as R

    cfg = BACKBONES[a.bb]
    fam = FAMILY[cfg["family"]]
    src = hf_path(a.bb)
    tj = json.load(open(src / "tokenizer.json"))
    orig = Tokenizer.from_file(str(src / "tokenizer.json"))
    model = tj["model"]
    vocab: dict[str, int] = dict(model["vocab"])
    added = {t["content"]: t["id"] for t in tj["added_tokens"]}
    bytelevel = "ByteLevel" in json.dumps(tj.get("pre_tokenizer"))
    merges = [merge_pair(m) for m in model["merges"]]
    merges_fmt_list = bool(model["merges"]) and isinstance(model["merges"][0], list)
    all_tokens = dict(vocab)
    for k, v in added.items():
        all_tokens.setdefault(k, v)
    print(f"{a.bb}: vocab={len(vocab)} added={len(added)} merges={len(merges)} bytelevel={bytelevel}", flush=True)

    # ---- 标签词（单 token）
    label_tok = {}
    used_per_head = {}
    for h, labels in HEADS:
        used = set()
        for lab in labels:
            for cand in LABEL_CANDIDATES[lab]:
                ids = orig.encode(cand, add_special_tokens=False).ids
                if len(ids) == 1 and ids[0] not in used:
                    tok = orig.id_to_token(ids[0])
                    label_tok[(h, lab)] = {"label": lab, "word": cand, "token": tok, "old_id": ids[0]}
                    used.add(ids[0])
                    break
            else:
                raise SystemExit(f"no single-token label word for {h}/{lab}")
        used_per_head[h] = used

    # ---- prefix / suffix 的原始 id（特殊 token 靠 added_tokens 解析）
    prefix_old = orig.encode(fam["prefix"], add_special_tokens=False).ids
    suffix_old = orig.encode(fam["suffix"], add_special_tokens=False).ids

    # ---- 语料：生成数据 raw（verify 之前，超集）
    t0 = time.time()
    raw_rows = []
    for fn in ("gen-v1.jsonl", "gen-v1-prelim.jsonl"):
        p = DATA / "raw" / fn
        if p.exists():
            raw_rows += R.load_raw(p)
    bodies = sorted({serialize(r["ctx"]) for r in raw_rows})
    print(f"corpus bodies: {len(bodies)} ({time.time()-t0:.0f}s)", flush=True)
    seen = Counter()
    for e in orig.encode_batch(bodies, add_special_tokens=False):
        seen.update(e.ids)

    # ---- keep 集（按原 id）
    keep: set[int] = set(seen)
    n_seen = len(keep)
    n_cjk = n_ascii = 0
    for tok, i in vocab.items():
        t = piece_text(tok, bytelevel)
        if t is None:
            continue
        s = t.strip(" ") if not bytelevel else t
        if 1 <= len(t) <= a.ascii_max and all(ord(c) < 128 for c in t):
            if i not in keep:
                n_ascii += 1
            keep.add(i)
        elif 1 <= len(s) <= a.cjk_max and all(is_cjk_char(c) for c in s):
            if i not in keep:
                n_cjk += 1
            keep.add(i)
    # 字节基础符号
    if bytelevel:
        for ch in B2U.values():
            keep.add(vocab[ch])
    else:
        for tok, i in vocab.items():
            if re.fullmatch(r"<0x[0-9A-Fa-f]{2}>", tok):
                keep.add(i)
    # 特殊 token / 标签 / prefix+suffix
    for s_ in fam["keep_specials"]:
        keep.add(all_tokens[s_])
    for v in label_tok.values():
        keep.add(v["old_id"])
    keep.update(prefix_old)
    keep.update(suffix_old)
    id2tok = {i: t for t, i in all_tokens.items()}

    # ---- 父节点闭包
    first_merge = {}
    for r, (x, y) in enumerate(merges):
        first_merge.setdefault(x + y, (x, y))
    stack = [id2tok[i] for i in keep if id2tok[i] in first_merge]
    n_closure = 0
    while stack:
        t = stack.pop()
        x, y = first_merge[t]
        for p in (x, y):
            i = vocab[p]
            if i not in keep:
                keep.add(i)
                n_closure += 1
                if p in first_merge:
                    stack.append(p)
    keep_sorted = sorted(keep)
    old2new = {o: n for n, o in enumerate(keep_sorted)}
    kt = {id2tok[o] for o in keep_sorted}
    new_vocab = {id2tok[o]: n for n, o in enumerate(keep_sorted)}
    new_merges = [(x, y) for (x, y) in merges if x in kt and y in kt and (x + y) in kt]
    print(f"keep={len(keep_sorted)} (seen {n_seen}, +ascii {n_ascii}, +cjk {n_cjk}, +closure {n_closure}) merges {len(merges)}->{len(new_merges)}", flush=True)

    tj2 = json.loads(json.dumps(tj))
    tj2["added_tokens"] = []
    tj2["post_processor"] = None
    tj2["model"]["vocab"] = new_vocab
    tj2["model"]["merges"] = [list(m) if merges_fmt_list else f"{m[0]} {m[1]}" for m in new_merges]
    out = bb_dir(a.bb) / "prune"
    out.mkdir(parents=True, exist_ok=True)
    json.dump(tj2, open(out / "tokenizer.json", "w"), ensure_ascii=False)
    json.dump(keep_sorted, open(out / "keep_ids.json", "w"))
    new_tok = Tokenizer.from_file(str(out / "tokenizer.json"))

    # ---- 标签行 / 末层 norm（原模型，CPU）
    from transformers import AutoModelForCausalLM
    m = AutoModelForCausalLM.from_pretrained(str(src), dtype=torch.float32)
    W = m.get_output_embeddings().weight.detach()
    rows_ = []
    for h, labels in HEADS:
        for lab in labels:
            rows_.append(W[label_tok[(h, lab)]["old_id"]].clone())
    body = m.model if hasattr(m, "model") else m.base_model
    nw = body.norm.weight.detach().clone()
    eps = float(getattr(body.norm, "eps", getattr(body.norm, "variance_epsilon", 1e-6)))
    torch.save({"norm_w": nw, "label_rows": torch.stack(rows_), "eps": eps,
                "softcap": getattr(m.config, "final_logit_softcapping", None)}, out / "extra.pt")
    del m

    pad_old = all_tokens[fam["pad"]]
    meta = {
        "backbone": hf_revision(a.bb), "family": cfg["family"], "licence": cfg["licence"],
        "V_old": len(all_tokens), "V_new": len(keep_sorted),
        "prefix": fam["prefix"], "suffix": fam["suffix"],
        "prefix_ids": [old2new[i] for i in prefix_old], "suffix_ids": [old2new[i] for i in suffix_old],
        "pad_token": fam["pad"], "pad_id": old2new[pad_old], "max_len": MAX_LEN,
        "label_tokens": {h: [{**label_tok[(h, lab)], "new_id": old2new[label_tok[(h, lab)]["old_id"]]}
                             for lab in labels] for h, labels in HEADS},
        "norm_eps": eps, "keep_counts": {"seen": n_seen, "ascii_added": n_ascii, "cjk_added": n_cjk, "closure": n_closure},
    }
    json.dump(meta, open(out / "meta.json", "w"), ensure_ascii=False, indent=1)

    # ---- 一致性统计（原 tokenizer vs 裁剪后）
    import random
    rng = random.Random(1)
    samp = rng.sample(bodies, min(4000, len(bodies)))
    e_old = orig.encode_batch(samp, add_special_tokens=False)
    e_new = new_tok.encode_batch(samp, add_special_tokens=False)
    same = sum(1 for x, y in zip(e_old, e_new) if [old2new.get(i, -1) for i in x.ids] == y.ids)
    lo = sum(len(x.ids) for x in e_old)
    ln = sum(len(y.ids) for y in e_new)
    full = sorted(len(meta["prefix_ids"]) + len(y.ids) + len(meta["suffix_ids"]) for y in e_new_all(new_tok, bodies))
    q = lambda p: full[int(p * (len(full) - 1))]
    over = {n: sum(1 for x in full if x > n) / len(full) for n in (64, 128, 256)}
    rep = [f"# prune_vocab {a.bb}", "",
           f"- backbone {meta['backbone']}  licence {cfg['licence']}",
           f"- vocab {len(all_tokens)} -> {len(keep_sorted)} (seen in data {n_seen}, + ASCII<= {a.ascii_max} {n_ascii}, + CJK<= {a.cjk_max} {n_cjk}, + merge-parent closure {n_closure})",
           f"- merges {len(merges)} -> {len(new_merges)}",
           f"- corpus bodies {len(bodies)}; sample of {len(samp)}: identical to original tokenisation {same/len(samp):.1%}; mean tokens {lo/len(samp):.1f} -> {ln/len(samp):.1f} (+{(ln/lo-1):.2%})",
           f"- wrapped length (prefix {len(meta['prefix_ids'])} + body + suffix {len(meta['suffix_ids'])}) tokens: p50 {q(.5)} p90 {q(.9)} p99 {q(.99)} max {full[-1]}; share > 64: {over[64]:.1%}, > 128: {over[128]:.1%}, > 256: {over[256]:.2%}",
           "", "label tokens (single token each, with leading space):", "",
           "| head | label | token | old id | new id |", "|---|---|---|---:|---:|"]
    for h, labels in HEADS:
        for d in meta["label_tokens"][h]:
            rep.append(f"| {h} | {d['label']} | `{d['token']}` | {d['old_id']} | {d['new_id']} |")
    (out / "report.md").write_text("\n".join(rep) + "\n")
    print("\n".join(rep))


def e_new_all(tok, bodies):
    return tok.encode_batch(bodies, add_special_tokens=False)


if __name__ == "__main__":
    main()
