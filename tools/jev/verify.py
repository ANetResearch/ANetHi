"""独立复标（deepseek-v4-pro）+ 过滤 + 去重。

校验者只看到 serialize(ctx) 的 body 和第 2-3 节准则，看不到生成器标签。
保留生成器标签 == 校验者标签的行（where 仅 task，affirm 仅 reply）。

  set -a; . ~/.config/anethi/secrets.env; set +a
  python verify.py            # 续跑友好：data/verify/verdicts.jsonl 追加写，按 body 哈希去重
"""
from __future__ import annotations

import argparse
import json
import os
import random
import sys
import threading
import time
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from guideline import GUIDELINE  # noqa: E402
from llm import VERIFY_MODEL, Client  # noqa: E402
from rows import body_id, cap_repeats, dedupe, load_raw  # noqa: E402
from serialize import MODES, serialize  # noqa: E402

HERE = Path(__file__).resolve().parent
DATA = Path(os.environ.get("JEV_DATA", HERE / "data"))
RUNS = Path(os.environ.get("JEV_RUNS", HERE / "runs"))
BATCH = 10

SYS = ("You are a careful annotator. You label messages for a personal-assistant app strictly according "
       "to the guideline. Output a single JSON object only.")


def verify_prompt(bodies: list[str]) -> list[dict]:
    parts = [GUIDELINE, "\n# YOUR JOB",
             "Below are messages, each with its context in the serialized form shown (lines: via/stage/last/agents; "
             "optional att/ocr/scene line; optional link line; msg = what the user wrote). Label each independently.",
             "For each message output: mode (one of note, remind, recall, chat, task, reply, app); "
             "where (phone or computer) ONLY if mode is task, else null; "
             "affirm (yes, no or other) ONLY if mode is reply, else null. Reply is impossible when stage=none.",
             'Return JSON: {"results": [{"i": 0, "mode": "...", "where": null, "affirm": null}, ...]} with one entry per message, in order.',
             ""]
    for i, b in enumerate(bodies):
        parts.append(f"## message {i}\n{b}\n")
    return [{"role": "system", "content": SYS}, {"role": "user", "content": "\n".join(parts)}]


def run_batch(client: Client, batch: list[tuple[str, str]], effort: str | None):
    msgs = verify_prompt([b for _, b in batch])
    out, usage = client.chat_json(VERIFY_MODEL, msgs, temperature=0.0, top_p=1.0, max_tokens=12000,
                                  thinking=effort is not None, reasoning_effort=effort)
    res = out.get("results") if isinstance(out, dict) else None
    if not isinstance(res, list):
        raise ValueError("no results")
    by_i = {r.get("i"): r for r in res if isinstance(r, dict)}
    lines = []
    for i, (bid, _) in enumerate(batch):
        r = by_i.get(i)
        if not r:
            continue
        mode = r.get("mode")
        if mode not in MODES:
            continue
        lines.append({"id": bid, "mode": mode,
                      "where": r.get("where") if mode == "task" else None,
                      "affirm": r.get("affirm") if mode == "reply" else None})
    return lines, usage


def load_verdicts(path: Path) -> dict:
    d = {}
    if path.exists():
        for line in path.open():
            try:
                r = json.loads(line)
                d[r["id"]] = r
            except Exception:
                pass
    return d


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--raw", default=str(DATA / "raw" / "gen-v1.jsonl"))
    ap.add_argument("--concurrency", type=int, default=16)
    ap.add_argument("--cap", type=int, default=8, help="max rows per (mode, normalised text)")
    ap.add_argument("--effort", default="low", help="reasoning_effort for v4-pro: low|high|max|none")
    ap.add_argument("--limit", type=int, default=0, help="verify at most N new batches (smoke)")
    ap.add_argument("--no-call", action="store_true", help="only (re)build outputs from existing verdicts")
    a = ap.parse_args()
    effort = None if a.effort == "none" else a.effort

    vdir = DATA / "verify"
    vdir.mkdir(parents=True, exist_ok=True)
    (RUNS / "verify").mkdir(parents=True, exist_ok=True)
    vpath = vdir / "verdicts.jsonl"

    rows, dd = dedupe(load_raw(Path(a.raw)))
    rows, n_cap = cap_repeats(rows, a.cap)
    dd["capped"] = n_cap
    dd["out"] = len(rows)
    print(f"rows after expand+dedupe+cap: {dd}", flush=True)
    for r in rows:
        r["id"] = body_id(r["ctx"])
    verdicts = load_verdicts(vpath)
    todo = [r for r in rows if r["id"] not in verdicts]
    todo_pairs = [(r["id"], serialize(r["ctx"])) for r in todo]
    batches = [todo_pairs[i:i + BATCH] for i in range(0, len(todo_pairs), BATCH)]
    if a.limit:
        batches = batches[:a.limit]
    print(f"verdicts={len(verdicts)} todo_rows={len(todo)} batches={len(batches)}", flush=True)

    if batches and not a.no_call:
        client = Client(timeout=600)
        lock = threading.Lock()
        fh = vpath.open("a")
        t0 = time.time()
        ok = fail = tp = tc = 0
        with ThreadPoolExecutor(max_workers=a.concurrency) as ex:
            futs = {ex.submit(run_batch, client, b, effort): b for b in batches}
            for f in as_completed(futs):
                try:
                    lines, usage = f.result()
                except Exception as e:  # noqa: BLE001
                    fail += 1
                    print(f"FAIL batch: {type(e).__name__} {e}", flush=True)
                    continue
                with lock:
                    for l in lines:
                        fh.write(json.dumps(l, ensure_ascii=False) + "\n")
                    fh.flush()
                ok += 1
                tp += usage.get("prompt_tokens", 0)
                tc += usage.get("completion_tokens", 0)
                if ok % 25 == 0:
                    print(f"batches ok={ok} fail={fail} {time.time()-t0:.0f}s prompt_tok={tp} compl_tok={tc}", flush=True)
        print(f"VERIFY DONE ok={ok} fail={fail} {time.time()-t0:.0f}s prompt_tok={tp} compl_tok={tc}", flush=True)
        verdicts = load_verdicts(vpath)

    # ---------------- 比对
    kept, disagree, unverified = [], [], 0
    per_mode = Counter()
    mode_dis = Counter()
    sub_cmp = Counter()   # (head, "agree"/"disagree")
    conf = defaultdict(Counter)
    for r in rows:
        v = verdicts.get(r["id"])
        if not v:
            unverified += 1
            continue
        g = r["mode"]
        per_mode[g] += 1
        conf[g][v["mode"]] += 1
        if v["mode"] != g:
            mode_dis[g] += 1
            disagree.append({"body": serialize(r["ctx"]), "gen": [g, r["where"], r["affirm"]],
                             "ver": [v["mode"], v["where"], v["affirm"]], "reason": "mode"})
            continue
        if g == "task":
            sub_cmp["where", r["where"] == v["where"]] += 1
            if r["where"] != v["where"]:
                disagree.append({"body": serialize(r["ctx"]), "gen": [g, r["where"], None],
                                 "ver": [v["mode"], v["where"], None], "reason": "where"})
                continue
        if g == "reply":
            sub_cmp["affirm", r["affirm"] == v["affirm"]] += 1
            if r["affirm"] != v["affirm"]:
                disagree.append({"body": serialize(r["ctx"]), "gen": [g, None, r["affirm"]],
                                 "ver": [v["mode"], None, v["affirm"]], "reason": "affirm"})
                continue
        r["verified"] = True
        kept.append(r)

    (DATA / "verified").mkdir(parents=True, exist_ok=True)
    with (DATA / "verified" / "kept.jsonl").open("w") as f:
        for r in kept:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    rng = random.Random(7)
    sample = rng.sample(disagree, min(200, len(disagree)))
    with (RUNS / "verify" / "disagreements.sample.jsonl").open("w") as f:
        for d in sample:
            f.write(json.dumps(d, ensure_ascii=False) + "\n")

    kept_mode = Counter(r["mode"] for r in kept)
    L = ["# Verify report (gen-v1, deepseek-flash vs deepseek-v4-pro)", "",
         f"- raw rows after expand + dedupe + repeat cap: {dd['out']} (in {dd['in']}, exact dups {dd['exact_dups']}, conflicting keys dropped {dd['conflict_keys']}, repeats beyond cap dropped {dd['capped']})",
         f"- verified: {sum(per_mode.values())}, not verified (missing verdict): {unverified}",
         f"- kept (all applicable labels agree): {len(kept)} ({len(kept)/max(1,sum(per_mode.values())):.1%})", "",
         "| mode | verified | mode disagree | rate | kept |", "|---|---:|---:|---:|---:|"]
    for m in MODES:
        n = per_mode[m]
        L.append(f"| {m} | {n} | {mode_dis[m]} | {mode_dis[m]/max(1,n):.1%} | {kept_mode[m]} |")
    for head in ("where", "affirm"):
        a_, d_ = sub_cmp[head, True], sub_cmp[head, False]
        L.append("")
        L.append(f"{head} disagreement (among rows where mode agreed): {d_}/{a_+d_} = {d_/max(1,a_+d_):.1%}")
    L += ["", "## Confusion (rows = generator label, cols = verifier label)", "",
          "| gen \\ ver | " + " | ".join(MODES) + " |", "|---|" + "---:|" * len(MODES)]
    for g in MODES:
        L.append(f"| {g} | " + " | ".join(str(conf[g][v]) for v in MODES) + " |")
    (RUNS / "verify" / "report.md").write_text("\n".join(L) + "\n")
    print("\n".join(L))


if __name__ == "__main__":
    main()
