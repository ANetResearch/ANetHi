#!/usr/bin/env python3
"""由 gold.jsonl 生成只含 id + ctx 的 blind.jsonl（盲审用，不含任何标签）。"""
import json, sys
src = sys.argv[1] if len(sys.argv) > 1 else "gold.jsonl"
dst = sys.argv[2] if len(sys.argv) > 2 else "blind.jsonl"
with open(src, encoding="utf-8") as f, open(dst, "w", encoding="utf-8") as o:
    for line in f:
        if not line.strip():
            continue
        r = json.loads(line)
        o.write(json.dumps({"id": r["id"], "ctx": r["ctx"]}, ensure_ascii=False) + "\n")
