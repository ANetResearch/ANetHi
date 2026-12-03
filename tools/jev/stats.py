"""数据统计 -> tools/jev/runs/data-report.md（提交报告，不提交数据）。"""
from __future__ import annotations

import json
import os
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from rows import dedupe, load_raw  # noqa: E402
from serialize import MODES, norm_text, serialize  # noqa: E402

HERE = Path(__file__).resolve().parent
DATA = Path(os.environ.get("JEV_DATA", HERE / "data"))
RUNS = Path(os.environ.get("JEV_RUNS", HERE / "runs"))
BINS = [(0, 5), (6, 10), (11, 20), (21, 40), (41, 80), (81, 160), (161, 240), (241, 10**9)]


def pct(n, d):
    return f"{n/max(1,d):.1%}"


def load(p):
    return [json.loads(l) for l in open(p)] if Path(p).exists() else []


def table(counter_by_mode: dict, keys, title):
    L = [f"### {title}", "", "| mode | " + " | ".join(str(k) for k in keys) + " |", "|---|" + "---:|" * len(keys)]
    for m in MODES:
        c = counter_by_mode[m]
        n = sum(c.values())
        L.append(f"| {m} | " + " | ".join(pct(c[k], n) for k in keys) + " |")
    return L + [""]


def main() -> None:
    raw_path = DATA / "raw" / "gen-v1.jsonl"
    raw_shards = load(raw_path)
    tp = sum(s["usage"]["p"] for s in raw_shards)
    tc = sum(s["usage"]["c"] for s in raw_shards)
    hit = sum(s["usage"].get("hit", 0) for s in raw_shards)
    n_items = sum(len(s["items"]) for s in raw_shards)
    raw_rows = load_raw(raw_path)
    dd_rows, dd = dedupe(raw_rows)
    kept = load(DATA / "verified" / "kept.jsonl")
    train = load(DATA / "split" / "train.jsonl")
    val = load(DATA / "split" / "val.jsonl")
    final = train + val

    L = ["# Jev intent data report (gen-v1)", "",
         "Synthetic data generated with deepseek-flash, relabelled by deepseek-v4-pro. No user data. "
         "Full data is not in git (see tools/jev/README.md).", "",
         "## Funnel", "",
         f"- generator calls (shards): {len(raw_shards)}, items returned: {n_items}",
         f"- rows after expansion and validity filters: {len(raw_rows)}",
         f"- after dedupe (normalised text + context; conflicting labels dropped): {dd['out']} "
         f"(exact dups {dd['exact_dups']}, conflicting keys {dd['conflict_keys']})",
         f"- kept after independent verification: {len(kept)}",
         f"- train: {len(train)}, val: {len(val)}", "",
         "| mode | raw rows | deduped | kept | train | val | kept/deduped |", "|---|---:|---:|---:|---:|---:|---:|"]
    cr, cd, ck = (Counter(r["mode"] for r in x) for x in (raw_rows, dd_rows, kept))
    ct, cv = (Counter(r["mode"] for r in x) for x in (train, val))
    for m in MODES:
        L.append(f"| {m} | {cr[m]} | {cd[m]} | {ck[m]} | {ct[m]} | {cv[m]} | {pct(ck[m], cd[m])} |")
    L += ["", "## Cost", "",
          f"- generator tokens: prompt {tp:,} (cache hit {hit:,}), completion {tc:,}",
          "- verifier tokens: see runs/verify/report.md and data/verify/verdicts.jsonl (usage logged in verify run output)", ""]

    vr = RUNS / "verify" / "report.md"
    if vr.exists():
        L += ["## Verification", ""] + vr.read_text().split("\n")[2:] + [""]

    # ----- 分布（以最终 train+val 为准）
    if final:
        by = {m: [r for r in final if r["mode"] == m] for m in MODES}
        L += ["## Mix of the final data (train + val)", ""]
        L += table({m: Counter(r["lang"] for r in by[m]) for m in MODES}, ("zh", "en", "mixed"), "language (detected from text)")
        L += table({m: Counter(r["ctx"]["via"] for r in by[m]) for m in MODES}, ("typed", "voice", "share", "shortcut"), "via")
        stages = ("none", "answer", "chat", "note", "approval", "agent_ask", "task_running", "task_done")
        L += table({m: Counter(r["ctx"]["stage"] for r in by[m]) for m in MODES}, stages, "stage")
        L += table({m: Counter("media" if r["ctx"]["att"] else "no media" for r in by[m]) for m in MODES}, ("media", "no media"), "attachments")
        L += table({m: Counter(r["ctx"]["last"] for r in by[m]) for m in MODES},
                   ("none",) + MODES, "last (previous mode)")
        L += table({m: Counter(r["ctx"]["agents"] for r in by[m]) for m in MODES}, ("none", "phone", "computer", "both"), "agents")
        tk = Counter(r["where"] for r in final if r["mode"] == "task")
        ak = Counter(r["affirm"] for r in final if r["mode"] == "reply")
        L += [f"where (task rows): phone {tk['phone']}, computer {tk['computer']}", "",
              f"affirm (reply rows): yes {ak['yes']}, no {ak['no']}, other {ak['other']}", ""]
        # reply x stage x affirm
        ra = Counter((r["ctx"]["stage"], r["affirm"]) for r in final if r["mode"] == "reply")
        L += ["### reply: affirm by stage", "", "| stage | yes | no | other |", "|---|---:|---:|---:|"]
        for st in stages[1:]:
            L.append(f"| {st} | {ra[st,'yes']} | {ra[st,'no']} | {ra[st,'other']} |")
        L.append("")
        # 文本长度直方图
        L += ["### text length (Unicode scalars of the normalised msg)", "",
              "| scalars | " + " | ".join(MODES) + " |", "|---|" + "---:|" * len(MODES)]
        lens = {m: [len(norm_text(r["ctx"].get("text") or "")) for r in by[m]] for m in MODES}
        for lo, hi in BINS:
            lab = f"{lo}-{hi}" if hi < 10**9 else f"{lo}+"
            L.append(f"| {lab} | " + " | ".join(str(sum(1 for x in lens[m] if lo <= x <= hi)) for m in MODES) + " |")
        L.append("")
        # 对照对：同一句话在不同 stage 下标签不同
        by_text = {}
        for r in final:
            by_text.setdefault(r["ctx"]["text"].casefold(), set()).add((r["ctx"]["stage"] == "none", r["mode"]))
        flips = sum(1 for v in by_text.values() if len({m for _, m in v}) > 1)
        L += [f"texts that appear with more than one mode (context-dependent labels): {flips}", "",
              f"empty-text rows (media only): {sum(1 for r in final if not r['ctx']['text'])}", ""]

    au = RUNS / "audit.md"
    if au.exists():
        L += [au.read_text(), ""]

    out = RUNS / "data-report.md"
    out.write_text("\n".join(L))
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
