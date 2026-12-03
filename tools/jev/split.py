"""train / val 分层切分（val 10%）。

按“规范化文本”分组：同一句话（含对照对在不同 stage 下的两行）永远在同一边，避免 val 泄漏。
组按其首行 mode 分层：每个 mode 的 val 行数接近 10%。
输出行只保留规范字段: ctx, mode, where, affirm, lang, src（外加 id = body 哈希，便于对账）。
"""
from __future__ import annotations

import argparse
import json
import os
import random
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from rows import body_id  # noqa: E402
from serialize import MODES, norm_text  # noqa: E402

HERE = Path(__file__).resolve().parent
DATA = Path(os.environ.get("JEV_DATA", HERE / "data"))
_PUNCT = re.compile(r"[\W_]+", re.UNICODE)


def group_key(r: dict) -> str:
    t = norm_text(r["ctx"].get("text") or "")
    k = _PUNCT.sub("", t.casefold())
    # 空文本（仅媒体）按 body 自成一组
    return k if k else "~" + body_id(r["ctx"])


def clean(r: dict) -> dict:
    return {"id": r.get("id") or body_id(r["ctx"]), "ctx": r["ctx"], "mode": r["mode"],
            "where": r["where"], "affirm": r["affirm"], "lang": r["lang"], "src": r["src"]}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--inp", default=str(DATA / "verified" / "kept.jsonl"))
    ap.add_argument("--val-frac", type=float, default=0.10)
    ap.add_argument("--seed", type=int, default=13)
    a = ap.parse_args()

    rows = [json.loads(l) for l in open(a.inp)]
    groups: dict[str, list[dict]] = defaultdict(list)
    for r in rows:
        groups[group_key(r)].append(r)
    total = Counter(r["mode"] for r in rows)
    quota = {m: a.val_frac * total[m] for m in MODES}
    val_n = Counter()
    keys = sorted(groups)
    random.Random(a.seed).shuffle(keys)
    train, val = [], []
    for k in keys:
        g = groups[k]
        prim = g[0]["mode"]
        # 该组放进 val 之后，是否仍不超配额（对该组内所有 mode 检查，主 mode 允许小幅越界）
        if val_n[prim] < quota[prim] and all(val_n[r["mode"]] < quota[r["mode"]] + 3 for r in g):
            val += g
            for r in g:
                val_n[r["mode"]] += 1
        else:
            train += g
    out = DATA / "split"
    out.mkdir(parents=True, exist_ok=True)
    rng = random.Random(a.seed)
    rng.shuffle(train)
    rng.shuffle(val)
    for name, rs in (("train", train), ("val", val)):
        with (out / f"{name}.jsonl").open("w") as f:
            for r in rs:
                f.write(json.dumps(clean(r), ensure_ascii=False) + "\n")
    print(f"train={len(train)} val={len(val)} groups={len(groups)}")
    for m in MODES:
        tv = sum(1 for r in val if r["mode"] == m)
        tt = sum(1 for r in train if r["mode"] == m)
        print(f"  {m:7s} train={tt:5d} val={tv:4d} ({tv/max(1,tv+tt):.1%})")
    # sample.jsonl：200 条随机行，随代码提交
    allr = [clean(r) for r in train + val]
    rng2 = random.Random(99)
    samp = rng2.sample(allr, min(200, len(allr)))
    sp = HERE / "data" / "sample.jsonl"
    sp.parent.mkdir(parents=True, exist_ok=True)
    with sp.open("w") as f:
        for r in samp:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    print(f"wrote {sp} ({len(samp)})")


if __name__ == "__main__":
    main()
