"""手写金标集的小型构造器：每个模式一个文件，用 Z/E/M 三个函数写行（zh / en / 中英混合）。
所有文本均为人工撰写；这里只负责补全元数据默认值和排版。"""
import random, zlib

ROWS = []
MODES = ["note", "remind", "recall", "chat", "task", "reply", "app"]
AGES = ["now", "min", "hour", "old"]


def mk(mode):
    def make(lang):
        def f(text, v=None, s="none", sa=None, l=None, la=None, ag=None, a=(), o="", sc=(),
              k="", w=None, f=None, n="", g=None):
            ROWS.append(dict(mode=mode, lang=lang, text=text, v=v, s=s, sa=sa, l=l, la=la, ag=ag,
                             a=list(a), o=o, sc=list(sc), k=k, w=w, f=f, n=n, g=g))
        return f
    return make("zh"), make("en"), make("mixed")


def fill(r):
    """补全未显式给出的上下文字段；有 group 的行用固定默认值，避免噪声影响对照。"""
    rng = random.Random(zlib.crc32((r["mode"] + r["text"] + r["s"] + r["o"]).encode()))
    grouped = r["g"] is not None
    # via
    v = r["v"]
    if v is None:
        if r["a"]:
            v = "share" if (rng.random() < 0.45 and not grouped) else "typed"
        else:
            v = "typed"
    # stage age
    s = r["s"]
    sa = r["sa"]
    if s == "none":
        sa = "old"
    elif sa is None:
        sa = "now" if grouped else rng.choices(AGES, [5, 3, 1, 1])[0]
    # last
    l, la = r["l"], r["la"]
    if l is None:
        if grouped:
            l = "none"
        elif s in ("note",):
            l = "note"
        elif s == "answer":
            l = rng.choice(["recall", "chat"])
        elif s == "chat":
            l = "chat"
        elif s in ("approval", "agent_ask", "task_running", "task_done"):
            l = "task"
        else:
            l = rng.choices(["none"] + MODES, [9, 3, 3, 3, 4, 3, 1, 1])[0]
    if l == "none":
        la = "old"
    elif la is None:
        la = sa if (s != "none" and not grouped) else ("min" if grouped else rng.choices(AGES, [3, 4, 2, 2])[0])
    # agents
    ag = r["ag"]
    if ag is None:
        if grouped:
            ag = "both"
        elif r["w"] == "computer":
            ag = rng.choice(["both", "computer", "both", "phone"])
        elif r["w"] == "phone":
            ag = rng.choice(["both", "phone", "phone", "both"])
        else:
            ag = rng.choices(["both", "phone", "computer", "none"], [5, 3, 1, 1])[0]
    ctx = dict(via=v, stage=s, stage_age=sa, last=l, last_age=la, agents=ag, att=r["a"],
               ocr=r["o"], scene=r["sc"], link=r["k"], text=r["text"])
    return ctx
