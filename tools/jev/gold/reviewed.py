#!/usr/bin/env python3
"""合并 gold.jsonl + review.jsonl 的分歧裁决，写 gold.reviewed.jsonl 与 disagreements.md。
裁决表写死在本文件里（人工逐条判定，理由见 reason）。"""
import json, collections
G = {}; order = []
for l in open("gold.jsonl", encoding="utf-8"):
    r = json.loads(l); G[r["id"]] = r; order.append(r["id"])
R = {json.loads(l)["id"]: json.loads(l) for l in open("review.jsonl", encoding="utf-8")}
modes = ["note","remind","recall","chat","task","reply","app"]

# id -> (decision, reason)  decision: keep | take | drop
D = {
 "g0059": ("drop", "Unprefixed self-deliberation (note: thought vs chat: feelings/advice); guideline does not decide. See 12.1 (a)."),
 "g0363": ("drop", "Same pattern as g0059; contrast partner g0614 is an explicit question so that one stays chat."),
 "g0339": ("drop", "Bare feeling without a cue word: guideline says feelings are chat, thoughts are note. See 12.1 (a)."),
 "g0075": ("drop", "Calendar event stated with no user action and no reminder cue: note (fact) or remind (to-do) both defensible. See 12.1 (b)."),
 "g0503": ("drop", "Same as g0075."),
 "g0505": ("drop", "Same as g0075."),
 "g0424": ("drop", "Standing rule 'rent on the 1st' with no imperative verb: fact vs recurring to-do. See 12.1 (b)."),
 "g0089": ("drop", "'book' is a task verb but a bare imperative with no 'help me' is a to-self to-do (buy milk). Guideline lists both. See 12.1 (c)."),
 "g0561": ("drop", "Gold already flags it hard: 'call X and leave a message' is a to-self call or a request for the computer to call. See 12.1 (c)."),
 "g0136": ("drop", "Bare noun phrase 'my todos': open the page (app) or list them (recall); no question, no 'open'. See 12.1 (d)."),
 "g0137": ("drop", "Same as g0136."),
 "g0152": ("drop", "Single word 'tomorrow' plus a delivery screenshot: gold flags it hard; note and remind both fit. See 12.1 (b)."),
 "g0106": ("keep", "Stage is an answer (1 h old): 'this is the error' with the screenshot clarifies the question just answered, so reply (guideline: reply = follow-up to Hi's last answer). Reviewer missed the stage."),
 "g0119": ("keep", "Imperative production verb to the assistant (translate) -> task by the section 2 rule; policy falls back to chat below the task threshold. See 12.1 (e)."),
 "g0157": ("keep", "Same as g0119."),
 "g0346": ("keep", "Same as g0119."),
 "g0123": ("take", "where: summarising/sorting text into a table is phone by the section 3 definition; no file or spreadsheet app is requested (OCR text is already on the phone)."),
 "g0565": ("keep", "affirm: 'haha nice' is a positive acknowledgement -> yes (README: yes = positive acknowledgement). Reviewer read it as laughter only."),
}

def modeof(r):
    return r["mode"]
def ctxsum(c):
    s = f"{c['stage']}" + (f"/{c['stage_age']}" if c['stage']!="none" else "")
    if c["att"]: s += " +" + ",".join(c["att"])
    if c["ocr"]: s += " ocr=" + c["ocr"][:28].replace("|","/")
    if c["via"] != "typed": s += " via=" + c["via"]
    return s
def lab(r):
    x = r["mode"]
    if r["mode"]=="task": x += f"/{r['where']}"
    if r["mode"]=="reply": x += f"/{r['affirm']}"
    return x

rows=[]; out=[]
for i in order:
    g=dict(G[i]); r=R[i]
    dis = g["mode"]!=r["mode"] or (g["mode"]=="task" and g["where"]!=r["where"]) or (g["mode"]=="reply" and g["affirm"]!=r["affirm"])
    if dis:
        dec,reason=D[i]
        rows.append((i,g,r,dec,reason))
        if dec=="drop": continue
        if dec=="take": g["where"]=r["where"]; g["note"]=(g.get("note","")+"; " if g.get("note") else "")+"label changed in review (where)"
    else:
        assert i not in D
    out.append(g)
assert set(D)=={x[0] for x in rows}
with open("gold.reviewed.jsonl","w",encoding="utf-8") as f:
    for g in out: f.write(json.dumps(g,ensure_ascii=False)+"\n")

# 统计
a=[G[i]["mode"] for i in order]; b=[R[i]["mode"] for i in order]
n=len(a); po=sum(x==y for x,y in zip(a,b))/n
ca,cb=collections.Counter(a),collections.Counter(b)
pe=sum(ca[m]*cb[m] for m in modes)/n/n; kap=(po-pe)/(1-pe)
def pm(m):
    ids=[i for i in order if G[i]["mode"]==m]
    ag=sum(R[i]["mode"]==m for i in ids)
    pr=sum(1 for i in order if R[i]["mode"]==m)
    both=ag
    return len(ids),ag,pr
tw=[i for i in order if G[i]["mode"]=="task" and R[i]["mode"]=="task"]
wa=sum(G[i]["where"]==R[i]["where"] for i in tw)
rw=[i for i in order if G[i]["mode"]=="reply" and R[i]["mode"]=="reply"]
aa=sum(G[i]["affirm"]==R[i]["affirm"] for i in rw)
def kap2(x,y,labs):
    n=len(x);po=sum(p==q for p,q in zip(x,y))/n
    cx,cy=collections.Counter(x),collections.Counter(y)
    pe=sum(cx[k]*cy[k] for k in labs)/n/n
    return po,(po-pe)/(1-pe) if pe<1 else 1
_,kw=kap2([G[i]["where"] for i in tw],[R[i]["where"] for i in tw],["phone","computer"])
_,ka=kap2([G[i]["affirm"] for i in rw],[R[i]["affirm"] for i in rw],["yes","no","other"])
nd=sum(1 for x in rows if x[3]=="drop")
md=[]
md.append("# Gold review: blind second annotation\n")
md.append("Process: `make_blind.py` wrote `blind.jsonl` (id + ctx only). The reviewer (a second AI session, no access to labels, no LLM API) labelled all 630 rows into `review.jsonl` from spec sections 2-4 alone, and committed it before opening `gold.jsonl`. `reviewed.py` applies the decisions below and writes `gold.reviewed.jsonl`. Same caveat as the original: both annotators are AI sessions, so this measures guideline clarity, not human agreement.\n")
md.append("## Agreement\n")
md.append(f"- mode: {sum(x==y for x,y in zip(a,b))}/{n} agree = **{po:.4f}**, Cohen's kappa = **{kap:.4f}**")
md.append(f"- where (task rows both labelled task, {len(tw)}): {wa}/{len(tw)} = {wa/len(tw):.3f}, kappa {kw:.3f}")
md.append(f"- affirm (reply rows both labelled reply, {len(rw)}): {aa}/{len(rw)} = {aa/len(rw):.3f}, kappa {ka:.3f}\n")
md.append("| mode | gold rows | reviewer agrees | agreement (recall of gold label) | reviewer rows with this mode | precision vs gold |\n|---|---|---|---|---|---|")
for m in modes:
    t,ag,pr=pm(m); md.append(f"| {m} | {t} | {ag} | {ag/t:.3f} | {pr} | {ag/pr:.3f} |")
md.append(f"| all | {n} | {sum(x==y for x,y in zip(a,b))} | {po:.3f} | {n} | {po:.3f} |\n")
conf=collections.Counter((G[i]["mode"],R[i]["mode"]) for i in order if G[i]["mode"]!=R[i]["mode"])
md.append("Mode confusions (gold -> reviewer): "+", ".join(f"{p}->{q} x{c}" for (p,q),c in conf.most_common())+"\n")
md.append(f"## Decisions\n\n{len(rows)} disagreements ({sum(1 for x in rows if x[1]['mode']!=x[2]['mode'])} on mode, {len(rows)-sum(1 for x in rows if x[1]['mode']!=x[2]['mode'])} on where/affirm): keep {sum(1 for x in rows if x[3]=='keep')}, take reviewer {sum(1 for x in rows if x[3]=='take')}, drop {nd}. Final set: {len(out)} rows.\n")
md.append("| id | text | ctx | original | review | decision | reason |\n|---|---|---|---|---|---|---|")
for i,g,r,dec,reason in rows:
    t=(g["ctx"]["text"] or "(empty)").replace("|","/")
    md.append(f"| {i} | {t} | {ctxsum(g['ctx'])} | {lab(g)} | {lab(r)} | {dec} | {reason} |")
cnt=collections.Counter(g["mode"] for g in out)
md.append("\n## Final set (`gold.reviewed.jsonl`)\n\n"+", ".join(f"{m} {cnt[m]}" for m in modes)+f", total {len(out)}.\n")
md.append("Agreement is high (kappa about 0.97) but this is the expected ceiling for two AI annotators sharing one guideline; the disagreements cluster in four places, listed in spec section 12.1. Drops are deliberate: a test row two careful annotators read differently should not decide a model's score.")
open("disagreements.md","w",encoding="utf-8").write("\n".join(md)+"\n")
print(po,kap,wa,len(tw),aa,len(rw),nd,len(out),dict(cnt))
