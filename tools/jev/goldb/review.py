#!/usr/bin/env python3
"""Adjudicate the author labels against the blind second pass and write
goldb.reviewed.jsonl and disagreements.md. The decisions below were made by hand
after compare.py listed the disagreements, using the spec section 2-4 / 12.1 guideline."""
import json, os, collections, re
from compare import load, stats, MODES
H = os.path.dirname(os.path.abspath(__file__))
gold, blind = load()
S = stats(gold, blind)

# id -> (field, new value, reason): adjudicated label changes
FIX = {
    "b0372": ("where", "computer",
              "blind said computer, author said phone. 'Reply to her' inside a messaging thread is a send from an account: 12.1/section 3 where=computer (sending, accounts). Author label overruled."),
}
# id -> reason: rows dropped as genuinely ambiguous under the current guideline
DROP = {
    "b0068": "task_done + 'go ahead and send the draft to Dana': 12.1(c) says 'go ahead and' addresses the assistant (task, computer) but G2 says follow-ups to a finished task's result are reply. Both readings are defensible.",
    "b0186": "answer + 'put the above into a table': G1 wants a visible reference to the stage content for reply and a self-contained verb+object for task; 'the above' is both. Same text is task or reply depending on taste.",
    "b0158": "calendar screenshot + 'is this week too packed?': opinion about the user's own schedule is chat (opinion) and recall ('what's my schedule' is recall); section 2 does not decide.",
    "b0039": "'reply to Anna with an email about the contract': draft (phone) or send (computer) is not decidable from the words; not a mode problem but the where label is arbitrary.",
}
# agreed by both passes but arguable; kept, listed for the reader
FLAGGED = {
    "b0170": "bare 嗯 on an answer: both passes said reply/yes; 12.1(f) lists neutral reactions as other, so affirm could be other.",
    "b0233": "嗯嗯 on a chat answer: same affirm question as b0170.",
    "b0245": "撤回 with an answer on the stage: both passes said app (undo); a user could mean 'cancel the answer stream', which 8.4 treats the same way, so the label is harmless but not unique.",
    "b0336": "image + 'is this high in calories?' with an answer on the stage: read as chat about the image; 'this' could also point at Hi's last answer (reply).",
}
final = []
fixed = []
dropped = []
for i in sorted(gold):
    g = json.loads(json.dumps(gold[i]))
    if i in DROP:
        dropped.append((i, g)); continue
    if i in FIX:
        f, v, why = FIX[i]
        fixed.append((i, g, f, g[f], v, why))
        g[f] = v
    final.append(g)
with open(os.path.join(H, "goldb.reviewed.jsonl"), "w", encoding="utf-8") as f:
    for r in final:
        f.write(json.dumps(r, ensure_ascii=False) + "\n")

mode_dis = [(i, gold[i], blind[i]) for i in sorted(gold) if gold[i]["mode"] != blind[i][0]]
other_dis = []
for i in sorted(gold):
    g, b = gold[i], blind[i]
    if g["mode"] == b[0] == "task" and g["where"] != b[1]: other_dis.append((i, "where", g["where"], b[1], g))
    if g["mode"] == b[0] == "reply" and g["affirm"] != b[1]: other_dis.append((i, "affirm", g["affirm"], b[1], g))

n = len(final)
def share(pred): return sum(1 for r in final if pred(r)) / n
cm = collections.Counter(r["mode"] for r in final)
cl = collections.Counter(r["lang"] for r in final)
cw = collections.Counter(r["where"] for r in final if r["mode"] == "task")
ca = collections.Counter(r["affirm"] for r in final if r["mode"] == "reply")
conf = collections.Counter((gold[i]["mode"], blind[i][0]) for i in gold)

L = []
A = L.append
A("# GOLD-B disagreements and review\n")
A("Second independent hand-authored gold set for the Jev intent model (spec `docs/design/intent/00-spec.md` sections 2-4, 12.1). 420 rows authored by hand (no LLM API, no generated data read), then a second labelling pass over `blind.jsonl` (id + ctx only), then adjudication.\n")
A("## Honest limits of the second pass\n")
A("The blind pass was done by the same model that authored the rows, in the same session. It saw only `blind.jsonl` (ids reshuffled, labels, language tag and notes withheld) and its labels were committed (`blind_labels.txt`) before any comparison, but the author's labels were still in its context. **The agreement below is therefore an upper bound and says little about label quality**; a real second annotator would disagree more. This is why the agreement is 100% on mode where the phase-1 gold review (two annotators who were not the author) found 97.5%. What the pass did add: a re-read of every row against the guideline, which turned up the four ambiguous rows dropped below and one wrong `where` label.\n")
A("## Agreement (author vs blind pass, before adjudication)\n")
A("| head | rows compared | agreement | Cohen's kappa |\n|---|---|---|---|")
for k in ("mode", "where", "affirm"):
    po, ka, nn = S[k]
    A(f"| {k} | {nn} | {po*100:.2f}% | {ka:.4f} |")
A("\n`where` is compared on rows both passes called `task` (60); `affirm` on rows both called `reply` (60).\n")
A(f"Mode disagreements: {len(mode_dis)}. where/affirm disagreements: {len(other_dis)}.\n")
A("## Disagreements and adjudication\n")
if not mode_dis: A("No mode disagreements.\n")
for i, g, b in mode_dis:
    A(f"- {i} mode: author `{g['mode']}` vs blind `{b[0]}` : {g['ctx']['text']!r}")
for i, f, a, b, g in other_dis:
    why = FIX.get(i, ("", "", "kept"))[2]
    A(f"- {i} {f}: author `{a}` vs blind `{b}` : {g['ctx']['text']!r}. Adjudication: {why}")
A("\n## Rows dropped as genuinely ambiguous\n")
for i, g in dropped:
    A(f"- {i} (`{g['mode']}`) {g['ctx']['text']!r} stage={g['ctx']['stage']}. {DROP[i]}")
A("\n## Agreed by both passes but arguable (kept)\n")
for i, why in FLAGGED.items():
    A(f"- {i} {gold[i]['ctx']['text']!r}: {why}")
A("\n## Mode confusion in the second pass (rows: author, columns: blind)\n")
A("| author \\ blind | " + " | ".join(MODES) + " |\n|" + "---|" * (len(MODES) + 1))
for m in MODES:
    A(f"| {m} | " + " | ".join(str(conf[(m, b)]) for b in MODES) + " |")
A(f"\n## goldb.reviewed.jsonl ({n} rows)\n")
A("modes: " + ", ".join(f"{m} {cm[m]}" for m in MODES))
A(f"\nlang: zh {cl['zh']/n*100:.1f}%, en {cl['en']/n*100:.1f}%, mixed {cl['mixed']/n*100:.1f}%")
A(f"\nvoice {share(lambda r: r['ctx']['via']=='voice')*100:.1f}%, media {share(lambda r: bool(r['ctx']['att']))*100:.1f}%, stage != none {share(lambda r: r['ctx']['stage']!='none')*100:.1f}%")
A(f"\ntask where: " + ", ".join(f"{k} {v}" for k, v in cw.items()) + "; reply affirm: " + ", ".join(f"{k} {v}" for k, v in ca.items()))
A("\nContrast groups (rows tagged `P:key` in `note`: same words or same attachment with a different mode) and very short inputs are counted by `validate.py`.\n")
A("## How the set was built\n")
A("- Rows are written by hand in `src/rows_*.py` (`R(mode, text, ...)`); `build_goldb.py` only fills the context fields the author left open (agents, last, ages) from a seeded prior, orders `att`, tags the language and assigns shuffled ids.\n- A third of the rows have a busy stage; replies need a visible reference to the stage content (G1), and self-contained requests while the stage is busy keep their own mode.\n- Media rows come in groups with the same attachment and different words (note / chat / task / recall / remind) so the text, not the picture, has to decide.\n- Guideline points deliberately exercised: 12.1(a) cue-less feelings are chat and `记一下：` + doubt is note; (b) events without an action verb are note; (c) bare imperatives are remind and `帮我 / can you` makes them task; (d) bare page names are app and questions about contents are recall; (e) production verbs on inline text are task/phone and 'what does this mean' is chat; (f) short reactions are reply only with a stage.\n")
open(os.path.join(H, "disagreements.md"), "w", encoding="utf-8").write("\n".join(L) + "\n")
print("reviewed rows:", n, dict(cm))
