#!/usr/bin/env python3
"""Validate a goldb jsonl: allowed values, structural rules, quotas (stats printed)."""
import json, re, sys, collections
path = sys.argv[1] if len(sys.argv) > 1 else "goldb.jsonl"
quota = "--quota" in sys.argv
MODES = ["note","remind","recall","chat","task","reply","app"]
VIA = {"typed","voice","share","shortcut"}
STAGE = {"none","answer","chat","note","approval","agent_ask","task_running","task_done"}
AGE = {"now","min","hour","old"}
AG = {"none","phone","computer","both"}
ATT = ["image","screenshot","video","link","file","audio"]
SCENE = {"document","receipt","chat","code","error","person","food","place","product","other"}
KEYS = ["via","stage","stage_age","last","last_age","agents","att","ocr","scene","link","text"]
errs = []
rows = [json.loads(l) for l in open(path, encoding="utf-8")]
def e(r, m): errs.append(f"{r['id']}: {m}")
ids = set()
for r in rows:
    if r["id"] in ids: e(r, "dup id")
    ids.add(r["id"])
    c = r["ctx"]
    if list(c.keys()) != KEYS: e(r, f"ctx keys {list(c.keys())}")
    if c["via"] not in VIA: e(r, "via")
    if c["stage"] not in STAGE: e(r, "stage")
    if c["stage_age"] not in AGE: e(r, "stage_age")
    if c["last"] not in ["none"] + MODES: e(r, "last")
    if c["last_age"] not in AGE: e(r, "last_age")
    if c["agents"] not in AG: e(r, "agents")
    if c["stage"] == "none" and c["stage_age"] != "old": e(r, "stage none needs age old")
    if c["last"] == "none" and c["last_age"] != "old": e(r, "last none needs age old")
    prev = -1
    for a in c["att"]:
        m = re.fullmatch(r"([a-z]+)(\*(\d+))?", a)
        if not m or m.group(1) not in ATT: e(r, f"att {a}"); continue
        if m.group(3) and int(m.group(3)) < 2: e(r, f"att *1 {a}")
        k = ATT.index(m.group(1))
        if k <= prev: e(r, "att order/dup")
        prev = k
    if len(c["scene"]) > 3 or any(s not in SCENE for s in c["scene"]): e(r, "scene")
    if len(c["ocr"]) > 160 or '"' in c["ocr"]: e(r, "ocr len/quote")
    if len(c["link"]) > 80: e(r, "link len")
    if len(c["text"]) > 240: e(r, "text > 240 (truncated by serializer)")
    if (c["ocr"] or c["scene"]) and not c["att"]: e(r, "ocr/scene without att")
    if not c["text"] and not c["att"]: e(r, "empty text without media")
    if "link" in "".join(c["att"]) and not c["link"] and r["mode"] != "x": pass
    if r["mode"] not in MODES: e(r, "mode")
    if r["mode"] == "reply" and c["stage"] == "none": e(r, "reply with stage none")
    if r["mode"] == "task":
        if r["where"] not in ("phone","computer"): e(r, "task needs where")
    elif r["where"] is not None: e(r, "where only on task")
    if r["mode"] == "reply":
        if r["affirm"] not in ("yes","no","other"): e(r, "reply needs affirm")
    elif r["affirm"] is not None: e(r, "affirm only on reply")
    if r["lang"] not in ("zh","en","mixed"): e(r, "lang")
    if c["stage"] in ("approval","agent_ask","task_running","task_done") and c["agents"] == "none": e(r, "stage needs agent")
n = len(rows)
cnt = collections.Counter(r["mode"] for r in rows)
lang = collections.Counter(r["lang"] for r in rows)
voice = sum(r["ctx"]["via"] == "voice" for r in rows)
media = sum(bool(r["ctx"]["att"]) for r in rows)
stage = sum(r["ctx"]["stage"] != "none" for r in rows)
short8 = sum(1 <= len(r["ctx"]["text"].strip()) <= 8 for r in rows)
short = sum(len(r["ctx"]["text"].strip()) <= 12 and r["ctx"]["text"].strip() != "" for r in rows)
pairs = collections.defaultdict(list)
for r in rows:
    m = re.search(r"P:(\S+)", r["note"])
    if m: pairs[m.group(1)].append(r)
npairs = 0; groups = 0
for k, v in pairs.items():
    d = [(x, y) for i, x in enumerate(v) for y in v[i+1:] if x["mode"] != y["mode"]]
    if d: groups += 1; npairs += len(d)
bad = [k for k, v in pairs.items() if len(v) < 2]
print(f"rows={n} modes={dict(cnt)}")
print(f"lang={ {k: round(v/n,3) for k,v in lang.items()} } voice={voice/n:.3f} media={media/n:.3f} stage!=none={stage/n:.3f}")
print(f"contrast groups={groups} differing-mode pairs={npairs} singleton_keys={bad} very_short(<=12 scalars)={short} (<=8: {short8})")
if quota:
    if n != 420: errs.append(f"rows {n} != 420")
    if npairs < 50: errs.append("fewer than 50 contrastive pairs")
    if short < 40: errs.append("fewer than 40 very short inputs")
    if not 0.17 <= voice/n <= 0.23: errs.append("voice share")
    if not 0.17 <= media/n <= 0.23: errs.append("media share")
    if not 0.32 <= stage/n <= 0.38: errs.append("stage share")
    for m in MODES:
        if cnt[m] < 55: errs.append(f"mode {m} < 55")
    if not (0.40 <= lang["zh"]/n <= 0.50 and 0.30 <= lang["en"]/n <= 0.40 and 0.15 <= lang["mixed"]/n <= 0.25): errs.append("lang mix")
if errs:
    print("\n".join(errs)); sys.exit(1)
print("OK")
