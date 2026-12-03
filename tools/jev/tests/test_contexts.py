"""采样器/行展开的不变量。"""
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from contexts import make_plan  # noqa: E402
from rows import detect_lang, dedupe, expand_shard  # noqa: E402
from serialize import validate  # noqa: E402


def test_plan_is_deterministic_and_valid():
    a = make_plan(300, 10)
    b = make_plan(300, 10)
    assert [s["id"] for s in a] == [s["id"] for s in b]
    assert a[5]["ctx"] == b[5]["ctx"]
    for s in a:
        assert not validate(s["ctx"]), (s["id"], validate(s["ctx"]))
        if s["mode"] == "reply":
            assert s["ctx"]["stage"] != "none"
        if s["kind"] == "contrast":
            assert s["ctx_none"]["stage"] == "none" and s["ctx_none"]["stage_age"] == "old"


def test_prior_shape():
    plan = [s for s in make_plan(3500, 0) if s["mode"] != "reply"]
    c = Counter(s["ctx"]["stage"] for s in plan)
    assert c["none"] / len(plan) > 0.4          # stage=none 最常见
    media = sum(1 for s in plan if s["ctx"]["att"]) / len(plan)
    assert 0.1 < media < 0.35
    voice = sum(1 for s in plan if s["ctx"]["via"] == "voice") / len(plan)
    assert 0.12 < voice < 0.3


def test_expand_filters_bad_rows():
    sh = {"id": "x", "kind": "std", "mode": "task", "style": {"lang": "en"},
          "ctx": {"via": "typed", "stage": "none", "stage_age": "old", "last": "none", "last_age": "old",
                  "agents": "none", "att": [], "ocr": "", "scene": [], "link": "", "text": ""},
          "items": [{"text": "draft a mail", "where": "phone"},
                    {"text": "draft a mail", "where": "mars"},   # where 非法 -> 丢
                    {"text": ""}]}                                 # 空文本非 note -> 丢
    rows = expand_shard(sh)
    assert len(rows) == 1 and rows[0]["where"] == "phone" and rows[0]["lang"] == "en"


def test_contrast_pairs_kept_together():
    ctx = {"via": "typed", "stage": "approval", "stage_age": "now", "last": "task", "last_age": "min",
           "agents": "phone", "att": [], "ocr": "", "scene": [], "link": "", "text": ""}
    sh = {"id": "c", "kind": "contrast", "mode": "reply", "style": {"lang": "zh"}, "ctx": ctx,
          "ctx_none": dict(ctx, stage="none", stage_age="old"),
          "items": [{"text": "好的", "affirm": "yes", "none_mode": "chat"},
                    {"text": "再来一个", "affirm": "other", "none_mode": "reply"}]}  # none_mode=reply 非法 -> 整对丢
    rows = expand_shard(sh)
    assert [(r["mode"], r["ctx"]["stage"]) for r in rows] == [("reply", "approval"), ("chat", "none")]


def test_dedupe_conflict_and_dups():
    base = {"via": "typed", "stage": "none", "stage_age": "old", "last": "none", "last_age": "old",
            "agents": "none", "att": [], "ocr": "", "scene": [], "link": "", "text": "Hello"}
    r = lambda m, t="Hello": {"ctx": dict(base, text=t), "mode": m, "where": None, "affirm": None}
    kept, st = dedupe([r("chat"), r("chat", "hello"), r("note", "bye"), r("note", "BYE "), r("chat", "bye")])
    assert [x["mode"] for x in kept] == ["chat"] and st["conflict_keys"] == 1 and st["exact_dups"] == 2
    assert len(kept) == 1


def test_detect_lang():
    assert detect_lang("你好", "en") == "zh"
    assert detect_lang("hello world", "zh") == "en"
    assert detect_lang("帮我 draft 一个 email", "zh") == "mixed"
    assert detect_lang("123", "mixed") == "mixed"
