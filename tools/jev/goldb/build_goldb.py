#!/usr/bin/env python3
"""Assemble goldb.jsonl from the hand-written row files in src/ (run from anywhere).

Every row is authored by hand in src/rows_*.py via R(...). This script only fills the
context fields the author left open (agents / last / ages) from a seeded prior, orders
the att list, detects the language tag unless given, shuffles and assigns ids.
"""
import json, random, re, sys, os
HERE = os.path.dirname(os.path.abspath(__file__))
ROWS = []
ATT_ORDER = ["image", "screenshot", "video", "link", "file", "audio"]
MODES = ["note", "remind", "recall", "chat", "task", "reply", "app"]

def detect_lang(t):
    """zh / en / mixed. A lone capitalised token (a name or brand: Aria, AWS, Python) inside
    Chinese does not make a text mixed; an ordinary lowercase English word, or two Latin
    tokens, does."""
    if not re.search(r"[\u3400-\u9fff]", t):
        return "en"
    toks = re.findall(r"[A-Za-z][A-Za-z0-9_.+-]*", t)
    plain = [w for w in toks if re.fullmatch(r"[a-z]{2,}", w)]
    return "mixed" if plain or len(toks) >= 2 else "zh"

def R(mode, text, lg=None, v="typed", st="none", sa=None, la=None, laa=None, ag=None,
      att=(), ocr="", sc=(), lk="", wh=None, af=None, n=""):
    ROWS.append(dict(mode=mode, text=text, lg=lg, v=v, st=st, sa=sa, la=la, laa=laa, ag=ag,
                     att=list(att), ocr=ocr, sc=list(sc), lk=lk, wh=wh, af=af, n=n))

OPS = []

def O(mode, text, **kw):
    """Override context fields of exactly one earlier row (matched by mode + text)."""
    OPS.append(("O", mode, text, kw))

def D(mode, text):
    """Drop exactly one earlier row (matched by mode + text) in the second pass."""
    OPS.append(("D", mode, text, None))

def apply_ops():
    for op, mode, text, kw in OPS:
        hit = [r for r in ROWS if r["mode"] == mode and r["text"] == text and not r["att"] or
               (r["mode"] == mode and r["text"] == text and kw is not None and "att" not in r)]
        hit = [r for r in ROWS if r["mode"] == mode and r["text"] == text]
        if len(hit) != 1:
            sys.exit("ops: %s %s %r matches %d rows" % (op, mode, text, len(hit)))
        if op == "D":
            ROWS.remove(hit[0])
        else:
            for k, v in kw.items():
                if k == "n":
                    hit[0]["n"] = (hit[0]["n"] + " " + v).strip()
                else:
                    hit[0][k] = v

def att_key(a):
    return ATT_ORDER.index(a.split("*")[0])

def build():
    for p in sorted(os.listdir(os.path.join(HERE, "src"))):
        if p.startswith("rows_") and p.endswith(".py"):
            exec(compile(open(os.path.join(HERE, "src", p), encoding="utf-8").read(), p, "exec"),
                 {"R": R, "O": O, "D": D})
    apply_ops()
    rng = random.Random(20261203)
    out = []
    for r in ROWS:
        st = r["st"]
        sa = (r["sa"] or rng.choices(["now", "min", "hour", "old"], [45, 35, 15, 5])[0]) if st != "none" else "old"
        la = r["la"] if r["la"] is not None else rng.choices(["none"] + MODES, [38, 10, 8, 10, 14, 8, 6, 6])[0]
        laa = "old" if la == "none" else (r["laa"] or rng.choices(["now", "min", "hour", "old"], [30, 30, 20, 20])[0])
        ag = r["ag"]
        if ag is None:
            ag = rng.choices(["phone", "both", "none", "computer"], [45, 30, 15, 10])[0]
            if st in ("approval", "agent_ask", "task_running", "task_done") and ag == "none":
                ag = "phone"
        att = sorted(r["att"], key=att_key)
        ctx = {"via": r["v"], "stage": st, "stage_age": sa, "last": la, "last_age": laa,
               "agents": ag, "att": att, "ocr": r["ocr"], "scene": r["sc"], "link": r["lk"],
               "text": r["text"]}
        out.append(dict(ctx=ctx, mode=r["mode"], where=r["wh"], affirm=r["af"],
                        lang=r["lg"] or detect_lang(r["text"]), note=r["n"]))
    rng.shuffle(out)
    for i, o in enumerate(out, 1):
        o["id"] = "b%04d" % i
    return [dict(id=o["id"], ctx=o["ctx"], mode=o["mode"], where=o["where"], affirm=o["affirm"],
                 lang=o["lang"], note=o["note"]) for o in out]

if __name__ == "__main__":
    rows = build()
    path = os.path.join(HERE, "goldb.jsonl")
    with open(path, "w", encoding="utf-8") as f:
        for r in rows:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    print("wrote", len(rows), "rows to", path)
