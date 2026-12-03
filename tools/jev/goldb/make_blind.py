#!/usr/bin/env python3
"""Write blind.jsonl: id + ctx only, in a fixed shuffled order different from goldb.jsonl
(labels, lang, note withheld). The second annotation pass reads only this file."""
import json, random, os
H = os.path.dirname(os.path.abspath(__file__))
rows = [json.loads(l) for l in open(os.path.join(H, "goldb.jsonl"), encoding="utf-8")]
random.Random(7).shuffle(rows)
with open(os.path.join(H, "blind.jsonl"), "w", encoding="utf-8") as f:
    for r in rows:
        f.write(json.dumps({"id": r["id"], "ctx": r["ctx"]}, ensure_ascii=False) + "\n")
print("blind rows:", len(rows))
