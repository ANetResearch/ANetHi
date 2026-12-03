"""DecisionContext 的先验采样器（非均匀）+ 风格卡 + 分片计划。

采样是 *条件* 的：给定目标 mode，按真实使用中的分布采 stage / via / att 等。
- stage=none 最常见（约 55%），reply 只能出现在 stage != none。
- 带媒体约 20%，voice 约 20%。
所有采样只依赖传入的 random.Random，保证按 shard id 可复现。
"""
from __future__ import annotations

import random

from serialize import AGE, MODES, sort_att

# ---------------------------------------------------------------- 先验

VIA_W = {  # mode -> via 权重 (typed, voice, share, shortcut)
    "note":   (45, 25, 22, 8),
    "remind": (45, 38, 5, 12),
    "recall": (62, 25, 2, 11),
    "chat":   (68, 22, 2, 8),
    "task":   (66, 20, 6, 8),
    "reply":  (70, 24, 1, 5),
    "app":    (60, 22, 1, 17),
}
VIA = ("typed", "voice", "share", "shortcut")

STAGE = ("none", "answer", "chat", "note", "approval", "agent_ask", "task_running", "task_done")
STAGE_W_OTHER = (56, 11, 7, 7, 4, 3, 7, 5)       # 非 reply 模式
STAGE_W_REPLY = (0, 24, 12, 11, 24, 15, 5, 9)    # reply：不可能 none
STAGE_W_APP = (40, 12, 8, 16, 5, 3, 8, 8)        # app 常在刚记完时 undo

AGE_W = {  # stage -> (now, min, hour)；old 另算
    "answer": (45, 35, 15), "chat": (45, 35, 15), "note": (50, 38, 12),
    "approval": (62, 30, 8), "agent_ask": (58, 30, 12),
    "task_running": (30, 45, 25), "task_done": (35, 35, 30),
}
OLD_P = 0.05  # 非 none 的 stage 里 age=old 的概率（对已还在台上很久的东西）

LAST_W = (28, 20, 9, 9, 18, 8, 6, 2)  # none + 7 modes（顺序同 serialize.LAST）
LAST_AGE_W = (30, 30, 20, 20)

AGENTS = ("none", "phone", "computer", "both")
AGENTS_W = (14, 44, 6, 36)

# 媒体概率（按 mode）
MEDIA_P = {"note": 0.36, "remind": 0.12, "recall": 0.08, "chat": 0.16,
           "task": 0.20, "reply": 0.04, "app": 0.01}
ATT_KINDS = ("image", "screenshot", "video", "link", "file", "audio")
ATT_W = (38, 28, 7, 15, 7, 5)
VISUAL = {"image", "screenshot", "video"}


def _w(rng: random.Random, items, weights):
    return rng.choices(items, weights=weights, k=1)[0]


def sample_age(rng: random.Random, stage: str) -> str:
    if stage == "none":
        return "old"
    if rng.random() < OLD_P:
        return "old"
    return _w(rng, AGE[:3], AGE_W[stage])


def sample_att(rng: random.Random, via: str, mode: str) -> list[str]:
    need = via == "share" or rng.random() < MEDIA_P[mode]
    if not need:
        return []
    k = 1 if rng.random() < 0.85 else 2
    kinds: list[str] = []
    while len(kinds) < k:
        c = _w(rng, ATT_KINDS, ATT_W)
        if c not in kinds:
            kinds.append(c)
    out = []
    for kd in kinds:
        n = 1
        if kd in ("image", "screenshot", "file") and rng.random() < 0.12:
            n = rng.choice((2, 2, 3, 4))
        out.append(kd if n == 1 else f"{kd}*{n}")
    return sort_att(out)


def sample_context(mode: str, rng: random.Random, *, stage: str | None = None,
                   via: str | None = None) -> dict:
    """返回 ctx 骨架：via/stage/…/att 已定，ocr/scene/link/text 由生成器补。"""
    if via is None:
        via = _w(rng, VIA, VIA_W[mode])
    if stage is None:
        wts = STAGE_W_REPLY if mode == "reply" else STAGE_W_APP if mode == "app" else STAGE_W_OTHER
        stage = _w(rng, STAGE, wts)
    stage_age = sample_age(rng, stage)

    # last：与 stage 弱相关
    last = _w(rng, ("none",) + MODES, LAST_W)
    if stage in ("approval", "agent_ask", "task_running", "task_done") and rng.random() < 0.55:
        last = "task"
    elif stage == "answer" and rng.random() < 0.5:
        last = rng.choice(("recall", "chat"))
    elif stage == "chat" and rng.random() < 0.6:
        last = "chat"
    elif stage == "note" and rng.random() < 0.7:
        last = rng.choice(("note", "remind"))
    last_age = "old" if last == "none" else _w(rng, AGE, LAST_AGE_W)
    # 上一次发送不可能比台上占用物更新太多：粗略保证 last_age 不比 stage_age 更"新"得离谱，略
    agents = _w(rng, AGENTS, AGENTS_W)
    if stage in ("approval", "agent_ask", "task_running", "task_done") and agents == "none":
        agents = "phone"

    att = sample_att(rng, via, mode)
    return {"via": via, "stage": stage, "stage_age": stage_age, "last": last,
            "last_age": last_age, "agents": agents, "att": att,
            "ocr": "", "scene": [], "link": "", "text": ""}


# ---------------------------------------------------------------- 风格卡

LANG_W = (("zh", 45), ("en", 30), ("mixed", 25))
LENGTH = (("very short (1-4 words or 2-8 Chinese characters)", 28),
          ("short (one brief sentence)", 32),
          ("medium (1-2 sentences, 20-60 words or 30-100 characters)", 26),
          ("long (3-5 sentences, rambling or detailed)", 11),
          ("very long (250-420 characters, a paragraph or a pasted block)", 3))
REGISTER = ("casual and clipped", "casual chatty", "neutral", "polite and formal",
            "terse, like a command", "rambling, thinking out loud", "tired or distracted",
            "enthusiastic")
PERSONA = ("university student", "product manager", "parent of two young kids", "software engineer",
           "doctor or nurse on shift", "shop owner", "retiree", "freelance designer", "teacher",
           "sales rep who travels", "grad student writing a thesis", "restaurant cook",
           "accountant", "lawyer", "delivery rider", "small-business founder", "researcher",
           "real-estate agent", "fitness enthusiast", "someone planning a wedding",
           "farmer", "journalist", "new immigrant learning the local language", "teenager")
TOPICS = ("parking and cars", "groceries and cooking", "work meetings", "travel and flights",
          "health and medication", "kids and school", "money, bills and tax", "coding and bugs",
          "studying and exams", "shopping and gifts", "home repair", "fitness and sleep",
          "pets", "birthdays and gifts", "contracts and invoices", "weather and commuting",
          "books, films and music", "friends and family", "job hunting", "writing and slides",
          "passwords, accounts and logins", "restaurants and coffee", "moving house",
          "ideas and side projects", "emotions and stress", "photos and screenshots",
          "calendar and deadlines", "customers and orders", "language learning", "news and trivia")


def sample_style(rng: random.Random, via: str, mode: str) -> dict:
    lang = _w(rng, [l for l, _ in LANG_W], [w for _, w in LANG_W])
    length = _w(rng, [l for l, _ in LENGTH], [w for _, w in LENGTH])
    if mode in ("reply", "app"):  # 这两类天然短
        if length.startswith(("long", "very long")):
            length = LENGTH[1][0]
    if via == "voice" and length.startswith("very long"):
        length = LENGTH[3][0]
    if mode in ("recall", "app") and length.startswith("very long"):
        length = LENGTH[3][0]
    return {
        "lang": lang, "length": length,
        "register": rng.choice(REGISTER), "persona": rng.choice(PERSONA),
        "typos": rng.random() < 0.15,
        "topics": rng.sample(TOPICS, 3),
    }


# ---------------------------------------------------------------- 计划

def n_items_for(style: dict) -> int:
    if style["length"].startswith("very long"):
        return 5
    if style["length"].startswith("long"):
        return 8
    return 10


def make_plan(per_mode: int, contrast_calls: int, seed: int = 20261203) -> list[dict]:
    """确定性分片计划。shard id 稳定，生成可随时断点续跑。"""
    plan: list[dict] = []
    # contrast 分片会额外给 reply 和其它模式各约 contrast_calls*10 行
    n_std = {m: -(-per_mode // 10) for m in MODES}
    n_std["reply"] = max(10, n_std["reply"] - contrast_calls)
    n_std["chat"] = max(10, n_std["chat"] - int(contrast_calls * 0.4))
    for mode in MODES:
        for i in range(n_std[mode]):
            sid = f"s-{mode}-{i:05d}"
            rng = random.Random(f"{seed}:{sid}")
            ctx = sample_context(mode, rng)
            style = sample_style(rng, ctx["via"], mode)
            shard = {"id": sid, "kind": "std", "mode": mode, "ctx": ctx, "style": style,
                     "n": n_items_for(style)}
            if mode == "task":
                shard["where_mix"] = rng.choice((0.2, 0.5, 0.5, 0.8))  # computer 占比
            if mode == "reply":
                shard["affirm_mix"] = reply_affirm_mix(ctx["stage"], rng)
            plan.append(shard)
    for i in range(contrast_calls):
        sid = f"c-{i:05d}"
        rng = random.Random(f"{seed}:{sid}")
        ctx = sample_context("reply", rng)
        # 对照上下文：同样的话，stage=none
        ctx_none = dict(ctx, stage="none", stage_age="old")
        style = sample_style(rng, ctx["via"], "reply")
        style["length"] = LENGTH[0][0] if rng.random() < 0.6 else LENGTH[1][0]
        plan.append({"id": sid, "kind": "contrast", "mode": "reply", "ctx": ctx,
                     "ctx_none": ctx_none, "style": style, "n": 10,
                     "affirm_mix": reply_affirm_mix(ctx["stage"], rng)})
    return plan


def reply_affirm_mix(stage: str, rng: random.Random) -> dict:
    if stage in ("approval", "agent_ask"):
        base = (0.45, 0.30, 0.25)
    elif stage == "task_running":
        base = (0.15, 0.35, 0.50)
    else:
        base = (0.20, 0.10, 0.70)
    return {"yes": base[0], "no": base[1], "other": base[2]}


def build_ctx(skeleton: dict, item: dict) -> dict:
    """骨架 + 生成器给的一条 item -> 完整 ctx（只保留与 att 一致的字段）。"""
    from serialize import SCENES, SCENE_MAX
    ctx = dict(skeleton)
    ctx["att"] = list(skeleton["att"])
    kinds = {a.split("*")[0] for a in ctx["att"]}
    text = item.get("text")
    ctx["text"] = text if isinstance(text, str) else ""
    ocr = item.get("ocr")
    ctx["ocr"] = ocr if isinstance(ocr, str) and (kinds & VISUAL) else ""
    sc = item.get("scene")
    scene: list[str] = []
    if isinstance(sc, list) and (kinds & VISUAL):
        for s in sc:
            if isinstance(s, str) and s in SCENES and s not in scene:
                scene.append(s)
    ctx["scene"] = scene[:SCENE_MAX]
    link = item.get("link")
    ctx["link"] = link if isinstance(link, str) and "link" in kinds else ""
    return ctx
