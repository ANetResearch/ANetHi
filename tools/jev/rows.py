"""raw 分片 -> 规范行。共用于 verify / split / stats。

行格式: {"ctx":{...},"mode":"...","where":null|"phone"|"computer",
         "affirm":null|"yes"|"no"|"other","lang":"zh|en|mixed","src":"gen-v1"}
"""
from __future__ import annotations

import hashlib
import json
import re
from pathlib import Path

from contexts import build_ctx
from serialize import MODES, normalise, serialize, validate

SRC = "gen-v1"
_CJK = re.compile(r"[㐀-鿿豈-﫿぀-ヿ]")
_LATIN_WORD = re.compile(r"[A-Za-z]{2,}")


def detect_lang(text: str, fallback: str) -> str:
    cjk = len(_CJK.findall(text))
    lat = len(_LATIN_WORD.findall(text))
    if cjk and lat:
        return "mixed"
    if cjk:
        return "zh"
    if lat:
        return "en"
    return fallback if fallback in ("zh", "en", "mixed") else "en"


def body_id(ctx: dict) -> str:
    return hashlib.sha1(serialize(ctx).encode("utf-8")).hexdigest()[:16]


def dedupe_key(ctx: dict) -> str:
    """规范化文本 + 上下文：body 全文小写后的哈希（body 已含 text、ocr、att…）。"""
    b = re.sub(r"\s+", " ", serialize(ctx).casefold())
    return hashlib.sha1(b.encode("utf-8")).hexdigest()


def _row(ctx: dict, mode: str, where, affirm, style_lang: str, shard: str) -> dict | None:
    if validate(ctx):
        return None
    t = ctx["text"]
    if len(t) > 700:
        return None
    if not normalise(t) and not (mode == "note" and (ctx["att"])):
        return None  # 空文本只允许“带附件的 note”
    if mode == "reply" and ctx["stage"] == "none":
        return None
    if mode == "task" and where not in ("phone", "computer"):
        return None
    if mode == "reply" and affirm not in ("yes", "no", "other"):
        return None
    return {"ctx": ctx, "mode": mode, "where": where if mode == "task" else None,
            "affirm": affirm if mode == "reply" else None,
            "lang": detect_lang(t, style_lang), "src": SRC, "shard": shard}


def expand_shard(sh: dict) -> list[dict]:
    out = []
    style_lang = sh["style"]["lang"]
    for it in sh.get("items", []):
        if not isinstance(it, dict) or not isinstance(it.get("text"), str):
            continue
        if sh["kind"] == "contrast":
            ra = _row(build_ctx(sh["ctx"], it), "reply", None, it.get("affirm"), style_lang, sh["id"])
            nm = it.get("none_mode")
            if nm in MODES and nm != "reply":
                rb = _row(build_ctx(sh["ctx_none"], it), nm, it.get("none_where"), None, style_lang, sh["id"])
            else:
                rb = None
            # 对照对必须成对保留，否则对照失去意义
            if ra and rb:
                ra["pair"], rb["pair"] = True, True
                out += [ra, rb]
        else:
            ctx = build_ctx(sh["ctx"], it)
            r = _row(ctx, sh["mode"], it.get("where"), it.get("affirm"), style_lang, sh["id"])
            if r:
                out.append(r)
    return out


def load_raw(path: Path) -> list[dict]:
    rows = []
    for line in path.open():
        try:
            sh = json.loads(line)
        except json.JSONDecodeError:
            continue
        rows += expand_shard(sh)
    return rows


def label_tuple(r: dict) -> tuple:
    return (r["mode"], r["where"], r["affirm"])


def dedupe(rows: list[dict]) -> tuple[list[dict], dict]:
    """同 key 同标签 -> 留一条；同 key 不同标签 -> 全部丢弃（歧义）。"""
    seen: dict[str, dict] = {}
    conflict: set[str] = set()
    n_dup = 0
    for r in rows:
        k = dedupe_key(r["ctx"])
        if k in conflict:
            continue
        if k in seen:
            if label_tuple(seen[k]) != label_tuple(r):
                conflict.add(k)
                del seen[k]
            else:
                n_dup += 1
            continue
        seen[k] = r
    kept = list(seen.values())
    return kept, {"in": len(rows), "out": len(kept), "exact_dups": n_dup, "conflict_keys": len(conflict)}


_PUNCT = re.compile(r"[\W_]+", re.UNICODE)


def cap_repeats(rows: list[dict], cap: int = 8, seed: int = 5) -> tuple[list[dict], int]:
    """同一 (mode, 规范化文本) 最多留 cap 条（上下文不同的重复）。空文本（纯媒体）不限。
    保留顺序随机但可复现，且尽量让保留下来的 stage 多样。"""
    import random
    rng = random.Random(seed)
    order = list(range(len(rows)))
    rng.shuffle(order)
    seen: dict[tuple, int] = {}
    drop = set()
    for i in order:
        r = rows[i]
        t = _PUNCT.sub("", (r["ctx"].get("text") or "").casefold())
        if not t:
            continue
        k = (r["mode"], t)
        seen[k] = seen.get(k, 0) + 1
        if seen[k] > cap:
            drop.add(i)
    return [r for i, r in enumerate(rows) if i not in drop], len(drop)
