#!/usr/bin/env python3
"""比较 gold.jsonl 与 review.jsonl：输出分歧列表、各 mode 一致率、Cohen's kappa。"""
import json, sys, collections
G = {}
for l in open("gold.jsonl", encoding="utf-8"):
    r = json.loads(l); G[r["id"]] = r
R = {}
for l in open("review.jsonl", encoding="utf-8"):
    r = json.loads(l); R[r["id"]] = r
modes = ["note","remind","recall","chat","task","reply","app"]
def kappa(a, b, labels):
    n = len(a); po = sum(x == y for x, y in zip(a, b)) / n
    ca, cb = collections.Counter(a), collections.Counter(b)
    pe = sum(ca[k] * cb[k] for k in labels) / n / n
    return po, (po - pe) / (1 - pe)
a = [G[i]["mode"] for i in G]; b = [R[i]["mode"] for i in G]
po, k = kappa(a, b, modes)
print(f"mode agreement {po:.4f} kappa {k:.4f}")
for m in modes:
    ids = [i for i in G if G[i]["mode"] == m]
    ag = sum(R[i]["mode"] == m for i in ids)
    print(f"{m}: {ag}/{len(ids)} = {ag/len(ids):.3f}")
conf = collections.Counter((G[i]["mode"], R[i]["mode"]) for i in G if G[i]["mode"] != R[i]["mode"])
print("confusion (gold->review):", conf.most_common())
tw = [i for i in G if G[i]["mode"] == "task" and R[i]["mode"] == "task"]
wa = sum(G[i]["where"] == R[i]["where"] for i in tw); print(f"where {wa}/{len(tw)}")
for i in tw:
    if G[i]["where"] != R[i]["where"]: print(" where diff", i, G[i]["where"], R[i]["where"], G[i]["ctx"]["text"])
rw = [i for i in G if G[i]["mode"] == "reply" and R[i]["mode"] == "reply"]
aa = sum(G[i]["affirm"] == R[i]["affirm"] for i in rw); print(f"affirm {aa}/{len(rw)}")
for i in rw:
    if G[i]["affirm"] != R[i]["affirm"]: print(" affirm diff", i, G[i]["affirm"], R[i]["affirm"], G[i]["ctx"]["text"])
print("MODE DISAGREEMENTS")
for i in G:
    if G[i]["mode"] != R[i]["mode"]:
        c = G[i]["ctx"]
        print(i, f"[{c['stage']}|{','.join(c['att'])}|{c['ocr'][:40]!r}]", repr(c["text"]), "G=", G[i]["mode"], "R=", R[i]["mode"], "|", G[i].get("note",""))
