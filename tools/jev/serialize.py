"""DecisionContext -> body（spec docs/design/intent/00-spec.md 4.1 + 第 12 节 DECISION-CORE 决定，逐字节契约）。

这是唯一的定义：Swift 的 `DecisionSerializer`（Packages/HiKit/Sources/HiIntent/DecisionContext.swift）与本模块必须
逐字节一致，共同的判官是 Packages/HiKit/Tests/HiIntentTests/Fixtures/serialize-golden.jsonl
（tests/test_serialize.py::test_matches_swift_golden 逐条检查）。长度一律按 Unicode scalar（Python len(str)）。

规范化（text / ocr / link），顺序固定:
  1. NFC
  2. 两端去掉 U+0020、TAB、CR、LF、U+00A0、U+3000（所以结尾的换行不会留下悬空的 " /"）
  3. \\r\\n、\\r、\\n -> " / "
  4. TAB、U+00A0、U+3000 -> U+0020
  5. 连续的 U+0020 折叠为一个
  ocr 再把 `"` 换成 `'`（只有 ocr；弯引号不动）。其它控制字符 / 空白（VT、FF、U+2028、U+0085）原样保留。
截断（规范化之后，按 scalar，不再 trim、不再规范化）:
  text > 240 scalars -> 前 180 + "…" + 后 59（共 240）
  ocr  > 160 -> 前 160（硬截断，不加省略号）
  link >  80 -> 前 80
att: 同类相加，词表外 / N<1 / N 非整数的丢弃，按词表顺序输出，N>1 才写 *N。
scene: 只留词表内的，去重保留首次出现，至多 3 个。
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
_NEWLINES = re.compile(r"\r\n|\r|\n")
_FOLD = re.compile("[\t\u00a0\u3000]")
EDGE = " \t\r\n\u00a0\u3000"


def normalise(s: str) -> str:
    s = unicodedata.normalize("NFC", s)
    s = s.strip(EDGE)
    s = _NEWLINES.sub(" / ", s)
    s = _FOLD.sub(" ", s)
    return _SPACES.sub(" ", s)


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
    """按 ATT_ORDER 稳定排序（同类保持输入顺序）。只用于构造数据；serialize 用 canonical_att。"""
    return sorted(att, key=_att_key)


def canonical_att(att) -> list[str]:
    """spec 12 DECISION-CORE 5：同类相加，丢弃非法项，按词表顺序，*N 仅当 N>1。"""
    counts: dict[str, int] = {}
    for item in att or []:
        name, star, num = item.partition("*")
        if name not in ATT_ORDER:
            continue
        n = 1
        if star:
            if not re.fullmatch(r"[0-9]+", num) or int(num) < 1:
                continue
            n = int(num)
        counts[name] = counts.get(name, 0) + n
    return [k if counts[k] == 1 else f"{k}*{counts[k]}" for k in ATT_ORDER if k in counts]


def canonical_scene(scene) -> list[str]:
    out: list[str] = []
    for s in scene or []:
        if s in SCENES and s not in out:
            out.append(s)
            if len(out) == SCENE_MAX:
                break
    return out


def serialize(ctx: dict) -> str:
    stage = ctx.get("stage", "none")
    last = ctx.get("last", "none")
    stage_s = "none" if stage == "none" else f"{stage}/{ctx.get('stage_age', 'old')}"
    last_s = "none" if last == "none" else f"{last}/{ctx.get('last_age', 'old')}"
    lines = [f"via={ctx.get('via', 'typed')} stage={stage_s} last={last_s} agents={ctx.get('agents', 'none')}"]

    parts = []
    att = canonical_att(ctx.get("att"))
    if att:
        parts.append("att=" + ",".join(att))
    ocr = norm_ocr(ctx.get("ocr") or "")
    if ocr:
        parts.append(f'ocr="{ocr}"')
    scene = canonical_scene(ctx.get("scene"))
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
