"""校验 gold.jsonl：键齐全、取值合法、reply 不与 stage=none 同现、where 仅 task、affirm 仅 reply。"""
import json, sys, re
MODES = {"note", "remind", "recall", "chat", "task", "reply", "app"}
CTX = {
    "via": {"typed", "voice", "share", "shortcut"},
    "stage": {"none", "answer", "chat", "note", "approval", "agent_ask", "task_running", "task_done"},
    "stage_age": {"now", "min", "hour", "old"},
    "last": {"none"} | MODES,
    "last_age": {"now", "min", "hour", "old"},
    "agents": {"none", "phone", "computer", "both"},
}
ATT = ["image", "screenshot", "video", "link", "file", "audio"]
SCENES = {"document", "receipt", "chat", "code", "error", "person", "food", "place", "product", "other"}
KEYS = ["via", "stage", "stage_age", "last", "last_age", "agents", "att", "ocr", "scene", "link", "text"]


def check(path):
    errs, ids = [], set()
    rows = [json.loads(l) for l in open(path, encoding="utf-8")]
    for r in rows:
        i = r.get("id")
        e = lambda m: errs.append(f"{i}: {m}")
        if i in ids: e("duplicate id")
        ids.add(i)
        if set(r) != {"id", "ctx", "mode", "where", "affirm", "lang", "note"}: e("top-level keys")
        c = r["ctx"]
        if list(c) != KEYS: e(f"ctx keys {list(c)}")
        for k, allowed in CTX.items():
            if c.get(k) not in allowed: e(f"bad {k}={c.get(k)}")
        if r["mode"] not in MODES: e("bad mode")
        if r["lang"] not in ("zh", "en", "mixed"): e("bad lang")
        if r["where"] not in (None, "phone", "computer"): e("bad where")
        if r["affirm"] not in (None, "yes", "no", "other"): e("bad affirm")
        if r["mode"] == "reply" and c["stage"] == "none": e("reply with stage none")
        if (r["where"] is not None) != (r["mode"] == "task"): e("where only on task, required on task")
        if (r["affirm"] is not None) != (r["mode"] == "reply"): e("affirm only on reply, required on reply")
        if c["stage"] == "none" and c["stage_age"] != "old": e("stage none needs stage_age old")
        if c["last"] == "none" and c["last_age"] != "old": e("last none needs last_age old")
        order = []
        for a in c["att"]:
            m = re.fullmatch(r"(\w+?)(\*(\d+))?", a)
            if not m or m.group(1) not in ATT or (m.group(3) and int(m.group(3)) < 2): e(f"bad att {a}"); continue
            order.append(ATT.index(m.group(1)))
        if order != sorted(order): e("att order")
        if len(c["scene"]) > 3 or not set(c["scene"]) <= SCENES: e("bad scene")
        if len(c["ocr"]) > 160: e("ocr > 160")
        if len(c["link"]) > 80: e("link > 80")
        if (c["ocr"] or c["scene"]) and not c["att"]: e("ocr/scene without att")
        if c["link"] and "link" not in c["att"]: e("link text without link att")
        if "link" in c["att"] and not c["link"]: e("link att without link")
        if not c["text"] and not c["att"]: e("empty row")
        if "\n" in c["text"] or '"' in c["ocr"]: e("normalisation: newline in text or quote in ocr")
    return rows, errs


if __name__ == "__main__":
    rows, errs = check(sys.argv[1] if len(sys.argv) > 1 else "gold.jsonl")
    print(len(rows), "rows,", len(errs), "errors")
    for x in errs[:50]: print(x)
    sys.exit(1 if errs else 0)
