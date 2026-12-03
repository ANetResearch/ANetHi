"""把 authoring/m_*.py 里手写的行合成 gold.jsonl：裁到每模式 90 行（zh40/en32/mixed18），
洗牌后编号，并为对照组写入 note。裁剪只丢弃“普通”行（无对照组、非语音、无媒体、非短输入、无注释）。"""
import json, os, random, sys, zlib
sys.path.insert(0, os.path.dirname(__file__))
import common
from common import ROWS, MODES, fill
import m_note, m_remind, m_recall, m_chat, m_task, m_reply, m_app, m_pairs, m_extra  # noqa

QUOTA = {m: {"zh": 40, "en": 32, "mixed": 18} for m in MODES}
QUOTA["chat"] = {"zh": 42, "en": 30, "mixed": 18}
QUOTA["task"] = {"zh": 39, "en": 33, "mixed": 18}
QUOTA["app"] = {"zh": 39, "en": 33, "mixed": 18}


def short(r):
    t = r["text"].replace(" ", "")
    return 0 < len(t) <= 4 or (r["lang"] == "en" and 0 < len(r["text"].split()) <= 2)


def hard(r):
    return bool(r["g"] or r["v"] == "voice" or r["a"] or r["n"].startswith(("typo", "casual")))


def protected(r):
    return hard(r) or bool(r["n"] or short(r))


def trim(rows):
    out = []
    for m in MODES:
        for lang, q in QUOTA[m].items():
            grp = [r for r in rows if r["mode"] == m and r["lang"] == lang]
            extra = len(grp) - q
            if extra > 0:
                plain = [r for r in grp if not protected(r)]
                plain.sort(key=lambda r: zlib.crc32(r["text"].encode()))
                if len(plain) < extra:  # 第二层：只带注释/短输入的行也可丢，但绝不丢对照组、语音、媒体
                    t2 = [r for r in grp if protected(r) and not hard(r) and not short(r)]
                    t3 = [r for r in grp if protected(r) and not hard(r) and short(r)]
                    plain += sorted(t2, key=lambda r: zlib.crc32(r["text"].encode())) + t3
                drop = {id(r) for r in plain[:extra]}
                assert len(drop) == extra, (m, lang, extra, len(plain))
                grp = [r for r in grp if id(r) not in drop]
            assert len(grp) == q, (m, lang, len(grp))
            out += grp
    return out


STAGE_NEED = {"note": 23, "remind": 22, "recall": 22, "chat": 22, "task": 22, "app": 9}
STAGE_CHOICES = ["note", "note", "note", "note", "answer", "answer", "answer", "chat", "task_done", "task_done",
                 "task_running", "approval", "agent_ask"]


def assign_stage(rows):
    """让一部分与舞台无关的行也带上舞台状态（用户在舞台被占用时做别的事）：
    不动对照组、很短的输入和 reply；舞台取自一个固定的候选循环，并在 note 里注明。"""
    for m, need in STAGE_NEED.items():
        have = sum(1 for r in rows if r["mode"] == m and r["s"] != "none")
        cand = [r for r in rows if r["mode"] == m and r["s"] == "none" and not r["g"]
                and len(r["text"]) >= 5]
        cand.sort(key=lambda r: zlib.crc32(("st" + r["text"]).encode()))
        for i, r in enumerate(cand[: max(0, need - have)]):
            r["s"] = STAGE_CHOICES[zlib.crc32(r["text"].encode()) % len(STAGE_CHOICES)]
            r["n"] = (r["n"] + "; " if r["n"] else "") + "stage occupied but input is unrelated to it"


def assign_shortcut(rows):
    """via=shortcut（Action Button / 快捷指令的快速入口）：挑一些无媒体、非对照的快捕行。"""
    cand = [r for r in rows if r["mode"] in ("note", "remind", "chat", "recall") and r["v"] is None
            and not r["g"] and not r["a"] and r["s"] == "none" and len(r["text"]) >= 5]
    cand.sort(key=lambda r: zlib.crc32(("sc" + r["text"]).encode()))
    for r in cand[:16]:
        r["v"] = "shortcut"


def dedupe(rows):
    seen, out = set(), []
    for r in sorted(rows, key=lambda r: (not r["g"], not r["n"])):  # 对照组/带注释的优先保留
        key = (r["mode"], r["text"], r["s"], tuple(r["a"]), r["o"], r["v"])
        if key in seen:
            continue
        seen.add(key); out.append(r)
    return out


def main(outpath):
    rows = trim(dedupe(ROWS))
    assign_stage(rows)
    assign_shortcut(rows)
    random.Random(20261203).shuffle(rows)
    for i, r in enumerate(rows, 1):
        r["id"] = f"g{i:04d}"
    groups = {}
    for r in rows:
        if r["g"]:
            groups.setdefault(r["g"], []).append(r["id"])
    with open(outpath, "w", encoding="utf-8") as f:
        for r in rows:
            note = r["n"]
            if r["g"]:
                others = [x for x in groups[r["g"]] if x != r["id"]]
                if others:
                    c = "contrast: " + ",".join(others)
                    note = (note + "; " if note else "") + c
            ctx = fill(r)
            obj = {"id": r["id"], "ctx": ctx, "mode": r["mode"], "where": r["w"], "affirm": r["f"],
                   "lang": r["lang"], "note": note}
            f.write(json.dumps(obj, ensure_ascii=False) + "\n")
    print("wrote", len(rows), "rows;", sum(1 for g in groups.values() if len(g) < 2), "singleton groups")
    for g, ids in groups.items():
        if len(ids) < 2:
            print("singleton", g)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "gold.jsonl")
