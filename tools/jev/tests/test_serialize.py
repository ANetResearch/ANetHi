"""serialize.py 的逐条规则测试（spec 4.1）。运行: tools/jev/.venv/bin/python -m pytest tools/jev/tests"""
import sys
import unicodedata
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from serialize import norm_link, norm_ocr, norm_text, normalise, serialize, validate  # noqa: E402


def ctx(**kw):
    base = dict(via="typed", stage="none", stage_age="old", last="none", last_age="old",
                agents="none", att=[], ocr="", scene=[], link="", text="")
    base.update(kw)
    return base


def test_minimal_form_stage_none_last_none():
    assert serialize(ctx(text="hi")) == "via=typed stage=none last=none agents=none\nmsg=hi"


def test_stage_and_last_forms():
    c = ctx(stage="approval", stage_age="now", last="task", last_age="min", agents="both", text="ok")
    assert serialize(c) == "via=typed stage=approval/now last=task/min agents=both\nmsg=ok"


def test_age_ignored_when_none():
    # stage=none 时即使给了 age 也不输出
    c = ctx(stage="none", stage_age="now", last="none", last_age="hour", text="x")
    assert serialize(c).split("\n")[0] == "via=typed stage=none last=none agents=none"


def test_no_trailing_newline_and_empty_msg():
    s = serialize(ctx())
    assert s.endswith("msg=") and not s.endswith("\n")


def test_line2_omitted_when_all_empty():
    assert "\n" in serialize(ctx(text="a"))
    assert serialize(ctx(text="a")).count("\n") == 1


def test_line2_all_parts():
    c = ctx(att=["image"], ocr="hello", scene=["document", "receipt"], text="t")
    assert serialize(c).split("\n")[1] == 'att=image ocr="hello" scene=document,receipt'


def test_line2_parts_omitted_individually():
    assert serialize(ctx(att=["video"], text="t")).split("\n")[1] == "att=video"
    assert serialize(ctx(ocr="x", text="t")).split("\n")[1] == 'ocr="x"'
    assert serialize(ctx(scene=["food"], text="t")).split("\n")[1] == "scene=food"
    assert serialize(ctx(att=["image"], scene=["food"], text="t")).split("\n")[1] == "att=image scene=food"
    assert serialize(ctx(ocr="x", scene=["code"], text="t")).split("\n")[1] == 'ocr="x" scene=code'


def test_att_order_and_counts():
    c = ctx(att=["audio", "file*2", "image*3", "link", "video", "screenshot"], text="t")
    assert serialize(c).split("\n")[1] == "att=image*3,screenshot,video,link,file*2,audio"


def test_att_sort_is_stable_for_same_kind():
    # 同类只会出现一次；这里只验证不会因为 *N 后缀而排错
    c = ctx(att=["screenshot*2", "image"], text="t")
    assert serialize(c).split("\n")[1] == "att=image,screenshot*2"


def test_scene_max_three():
    c = ctx(scene=["document", "receipt", "chat", "code"], text="t")
    assert serialize(c).split("\n")[1] == "scene=document,receipt,chat"


def test_link_line_present_and_omitted():
    c = ctx(link="example.com · Title", text="t")
    assert serialize(c).split("\n") == [
        "via=typed stage=none last=none agents=none", "link=example.com · Title", "msg=t"]
    assert "link=" not in serialize(ctx(text="t"))


def test_line_order_all():
    c = ctx(via="share", att=["link"], ocr="o", scene=["other"], link="a.b · c", text="t")
    lines = serialize(c).split("\n")
    assert [l.split("=")[0] for l in lines] == ["via", "att", "link", "msg"]


def test_nfc():
    decomposed = "é"  # e + combining acute
    assert normalise(decomposed) == "é"
    assert norm_text(decomposed) == "é"
    assert unicodedata.is_normalized("NFC", serialize(ctx(text="Café")))


def test_newlines_to_slash():
    assert norm_text("a\nb") == "a / b"
    assert norm_text("a\r\nb") == "a / b"
    assert norm_text("a\rb") == "a / b"
    assert norm_text("a\n\nb") == "a / / b"  # " /  / " 折叠后
    assert norm_text("a \n b") == "a / b"


def test_leading_trailing_newline():
    assert norm_text("\nabc\n") == "/ abc /"


def test_tabs():
    assert norm_text("a\tb") == "a b"
    assert norm_text("a\t\tb") == "a b"
    assert norm_text("\ta\t") == "a"


def test_space_collapse_and_trim():
    assert norm_text("  a   b    c  ") == "a b c"


def test_only_ascii_space_trimmed():
    # 全角空格 / NBSP 不属于 trim 与折叠范围
    assert norm_text("　a　") == "　a　"
    assert norm_text("a  b") == "a  b"


def test_ocr_quote_replacement():
    assert norm_ocr('say "hi" now') == "say 'hi' now"
    assert serialize(ctx(att=["image"], ocr='a"b', text="t")).split("\n")[1] == "att=image ocr=\"a'b\""
    # text 与 link 里的引号不替换
    assert norm_text('say "hi"') == 'say "hi"'
    assert norm_link('x "y"') == 'x "y"'


def test_ocr_multiline():
    assert norm_ocr("line1\nline2\r\nline3") == "line1 / line2 / line3"


def test_text_truncation_boundary():
    t240 = "a" * 240
    assert norm_text(t240) == t240
    t241 = "a" * 241
    out = norm_text(t241)
    assert len(out) == 240 and out == "a" * 180 + "…" + "a" * 59


def test_text_truncation_head_tail_content():
    t = "".join(chr(0x4e00 + i) for i in range(300))
    out = norm_text(t)
    assert out[:180] == t[:180]
    assert out[180] == "…"
    assert out[181:] == t[-59:]
    assert len(out) == 240


def test_truncation_after_normalisation():
    # 规范化先于截断：折叠后 <= 240 就不截断
    t = "a" + " " * 500 + "b"
    assert norm_text(t) == "a b"
    # \n 展开成 3 个 scalar 后再数长度
    t = "\n".join(["x" * 79] * 3)  # 79*3 + 2 = 239，展开后 239 - 2 + 6 = 243
    out = norm_text(t)
    assert len(out) == 240 and "…" in out


def test_truncation_counts_scalars_not_graphemes():
    # 每个 emoji 序列：国旗 = 2 scalars；家庭 emoji 含 ZWJ = 多个 scalars
    flag = "\U0001F1E8\U0001F1F3"
    t = flag * 121  # 242 scalars
    out = norm_text(t)
    assert len(out) == 240
    assert out == flag * 90 + "…" + t[-59:]


def test_emoji_and_combining_kept():
    assert norm_text("好的\U0001F44D") == "好的\U0001F44D"
    assert norm_text("ä") == "ä"


def test_ocr_truncation_160_hard_cut():
    o = "x" * 200
    assert norm_ocr(o) == "x" * 160
    # 不加省略号，也不重新 trim
    o = "a" * 159 + " " + "b" * 10
    assert norm_ocr(o) == "a" * 159 + " "
    assert len(norm_ocr("字" * 200)) == 160


def test_ocr_truncation_after_quote_replace():
    assert norm_ocr('"' * 170) == "'" * 160


def test_link_truncation_80():
    assert norm_link("d" * 100) == "d" * 80
    assert norm_link("域" * 100) == "域" * 80
    assert norm_link("a\nb") == "a / b"


def test_empty_text_with_media():
    c = ctx(via="share", att=["image"], ocr="", scene=["food"], text="")
    assert serialize(c) == "via=share stage=none last=none agents=none\natt=image scene=food\nmsg="


def test_ocr_whitespace_only_omitted():
    # 规范化后为空的 ocr 视为缺省
    assert serialize(ctx(ocr="   ", text="t")).count("\n") == 1
    assert serialize(ctx(link="  \t ", text="t")).count("\n") == 1


def test_cjk_text():
    c = ctx(via="voice", stage="approval", stage_age="now", last="chat", last_age="min",
            agents="computer", text="嗯 好的 就这样")
    assert serialize(c) == ("via=voice stage=approval/now last=chat/min agents=computer\n"
                            "msg=嗯 好的 就这样")


def test_text_none_and_missing():
    c = ctx()
    del c["text"]
    assert serialize(c).endswith("msg=")
    c["text"] = None
    assert serialize(c).endswith("msg=")


def test_validate_ok_and_errors():
    assert validate(ctx(text="x")) == []
    assert "stage" in validate(ctx(stage="zzz"))
    assert "att order" in validate(ctx(att=["file", "image"]))
    assert any(e.startswith("att count") for e in validate(ctx(att=["image*1"])))
    assert "scene" in validate(ctx(scene=["a"]))
    assert any("stage_age" in e for e in validate(ctx(stage="none", stage_age="now")))
