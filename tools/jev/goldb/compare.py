#!/usr/bin/env python3
"""Compare goldb.jsonl (author) with blind_labels.txt (second pass). Prints agreement,
Cohen's kappa and the disagreement list. Imported by review.py."""
import json, os, collections
H = os.path.dirname(os.path.abspath(__file__))
MODES = ["note","remind","recall","chat","task","reply","app"]

def load():
    gold = {r["id"]: r for r in (json.loads(l) for l in open(os.path.join(H, "goldb.jsonl"), encoding="utf-8"))}
    blind = {}
    for l in open(os.path.join(H, "blind_labels.txt"), encoding="utf-8"):
        p = l.split()
        if not p: continue
        blind["b" + p[0]] = (p[1], p[2] if len(p) > 2 else None)
    assert set(gold) == set(blind), "id mismatch"
    return gold, blind

def kappa(pairs, labels):
    n = len(pairs)
    po = sum(a == b for a, b in pairs) / n
    ca = collections.Counter(a for a, _ in pairs); cb = collections.Counter(b for _, b in pairs)
    pe = sum(ca[l] * cb[l] for l in labels) / (n * n)
    return po, (po - pe) / (1 - pe)

def stats(gold, blind):
    out = {}
    pm = [(gold[i]["mode"], blind[i][0]) for i in gold]
    out["mode"] = kappa(pm, MODES) + (len(pm),)
    pw = [(gold[i]["where"], blind[i][1]) for i in gold if gold[i]["mode"] == "task" and blind[i][0] == "task"]
    out["where"] = kappa(pw, ["phone","computer"]) + (len(pw),)
    pa = [(gold[i]["affirm"], blind[i][1]) for i in gold if gold[i]["mode"] == "reply" and blind[i][0] == "reply"]
    out["affirm"] = kappa(pa, ["yes","no","other"]) + (len(pa),)
    return out

if __name__ == "__main__":
    gold, blind = load()
    s = stats(gold, blind)
    for k, (po, ka, n) in s.items(): print(f"{k}: n={n} agreement={po:.4f} kappa={ka:.4f}")
    for i in sorted(gold):
        g = gold[i]; b = blind[i]
        if g["mode"] != b[0]:
            print(f"MODE {i} author={g['mode']} blind={b[0]} | {g['ctx']['stage']} | {g['ctx']['text'][:70]!r} att={g['ctx']['att']}")
        elif g["mode"] == "task" and g["where"] != b[1]:
            print(f"WHERE {i} author={g['where']} blind={b[1]} | {g['ctx']['text'][:70]!r}")
        elif g["mode"] == "reply" and g["affirm"] != b[1]:
            print(f"AFFIRM {i} author={g['affirm']} blind={b[1]} | {g['ctx']['stage']} | {g['ctx']['text'][:70]!r}")
