"""DecisionContext -> body（spec docs/design/intent/00-spec.md 4.1，逐字节契约）。

Swift 端必须逐字节一致；golden 由 export 阶段用本模块生成。
长度一律按 Unicode scalar（Python len(str)）。

规范化（text / ocr / link）:
  1. NFC
  2. \\r\\n、\\r、\\n -> " / "
  3. \\t -> " "
  4. 连续的 U+0020 折叠为一个
  5. 两端去掉 U+0020（只去 ASCII 空格；其它 Unicode 空白原样保留，与 Swift 端
     对齐时不要用 trimmingCharacters(.whitespaces)）
  ocr 再把 `"` 换成 `'`。
截断（规范化之后）:
  text > 240 scalars -> 前 180 + "…" + 后 59（共 240）
  ocr  > 160 -> 前 160（硬截断，不加省略号，不再 trim）
  link >  80 -> 前 80（同上）
"""
from __future__ import annotations

import re
import unicodedata

VIA = ("typed", "voice", "share", "shortcut")
STAGE = ("none", "answer", "chat", "note", "approval", "agent_ask", "task_running", "task_done")
AGE = ("now", "min", "hour", "old")
MODES = ("note", "remind", "recall", "chat", "task", "reply", "app")
LAST = ("none",) + MODES
AGENTS = ("none", "phone", "computer", "both")
ATT_ORDER = ("image", "screenshot", "video", "link", "file", "audio")
SCENES = ("document", "receipt", "chat", "code", "error", "person", "food", "place", "product", "other")

TEXT_MAX = 240
TEXT_HEAD = 180
TEXT_TAIL = 59
OCR_MAX = 160
LINK_MAX = 80
SCENE_MAX = 3

_SPACES = re.compile(r" {2,}")


def normalise(s: str) -> str:
    s = unicodedata.normalize("NFC", s)
    s = s.replace("\r\n", " / ").replace("\r", " / ").replace("\n", " / ")
    s = s.replace("\t", " ")
    s = _SPACES.sub(" ", s)
    return s.strip(" ")


def norm_text(s: str) -> str:
    s = normalise(s)
    if len(s) > TEXT_MAX:
        s = s[:TEXT_HEAD] + "…" + s[-TEXT_TAIL:]
    return s


def norm_ocr(s: str) -> str:
    return normalise(s).replace('"', "'")[:OCR_MAX]


def norm_link(s: str) -> str:
    return normalise(s)[:LINK_MAX]


def _att_key(item: str) -> int:
    kind = item.split("*", 1)[0]
    return ATT_ORDER.index(kind)


def sort_att(att: list[str]) -> list[str]:
    """按 ATT_ORDER 稳定排序（同类保持输入顺序）。"""
    return sorted(att, key=_att_key)


def serialize(ctx: dict) -> str:
    stage = ctx.get("stage", "none")
    last = ctx.get("last", "none")
    stage_s = "none" if stage == "none" else f"{stage}/{ctx.get('stage_age', 'old')}"
    last_s = "none" if last == "none" else f"{last}/{ctx.get('last_age', 'old')}"
    lines = [f"via={ctx.get('via', 'typed')} stage={stage_s} last={last_s} agents={ctx.get('agents', 'none')}"]

    parts = []
    att = sort_att(list(ctx.get("att") or []))
    if att:
        parts.append("att=" + ",".join(att))
    ocr = norm_ocr(ctx.get("ocr") or "")
    if ocr:
        parts.append(f'ocr="{ocr}"')
    scene = list(ctx.get("scene") or [])[:SCENE_MAX]
    if scene:
        parts.append("scene=" + ",".join(scene))
    if parts:
        lines.append(" ".join(parts))

    link = norm_link(ctx.get("link") or "")
    if link:
        lines.append(f"link={link}")

    lines.append("msg=" + norm_text(ctx.get("text") or ""))
    return "\n".join(lines)


def validate(ctx: dict) -> list[str]:
    """返回问题列表（空 = 合法且为规范形态）。生成/校验阶段用，serialize 本身不抛错。"""
    errs = []
    if ctx.get("via") not in VIA:
        errs.append("via")
    if ctx.get("stage") not in STAGE:
        errs.append("stage")
    if ctx.get("stage_age") not in AGE:
        errs.append("stage_age")
    if ctx.get("last") not in LAST:
        errs.append("last")
    if ctx.get("last_age") not in AGE:
        errs.append("last_age")
    if ctx.get("stage") == "none" and ctx.get("stage_age") != "old":
        errs.append("stage_age!=old when stage=none")
    if ctx.get("last") == "none" and ctx.get("last_age") != "old":
        errs.append("last_age!=old when last=none")
    if ctx.get("agents") not in AGENTS:
        errs.append("agents")
    att = ctx.get("att") or []
    seen = set()
    for it in att:
        kind, _, n = it.partition("*")
        if kind not in ATT_ORDER:
            errs.append(f"att:{it}")
        elif kind in seen:
            errs.append(f"att dup:{kind}")
        seen.add(kind)
        if n and (not n.isdigit() or int(n) < 2):
            errs.append(f"att count:{it}")
    if list(att) != sort_att(list(att)):
        errs.append("att order")
    sc = ctx.get("scene") or []
    if len(sc) > SCENE_MAX or any(s not in SCENES for s in sc) or len(set(sc)) != len(sc):
        errs.append("scene")
    if not isinstance(ctx.get("text", ""), str):
        errs.append("text")
    return errs
