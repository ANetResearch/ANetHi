#!/usr/bin/env python3
"""重新生成 ../Fixtures/serialize-golden.jsonl。

这是规格 docs/design/intent/00-spec.md §4.1 + §12 的参考序列化器（Python 版，与 Swift 的 DecisionSerializer 独立实现：
这里用 re 替换，Swift 用逐标量扫描）。输入 ctx 全部手写；body 由本脚本算出，并在写出前自检若干不变量。
用法：python3 gen_serialize_golden.py > ../Fixtures/serialize-golden.jsonl
"""
import json
import re
import sys
import unicodedata

ATT_ORDER = ["image", "screenshot", "video", "link", "file", "audio"]
SCENES = {"document", "receipt", "chat", "code", "error", "person", "food", "place", "product", "other"}
EDGE = " \t\r\n\u00a0\u3000"


def norm(s, quotes=False):
    s = unicodedata.normalize("NFC", s)
    s = s.strip(EDGE)
    s = re.sub(r"\r\n|\r|\n", " / ", s)
    s = re.sub("[\t\u00a0\u3000]", " ", s)
    s = re.sub(" {2,}", " ", s)
    if quotes:
        s = s.replace('"', "'")
    return s


def att_tokens(att):
    counts = {}
    for item in att:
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


def scene_tokens(scene):
    out = []
    for s in scene:
        if s in SCENES and s not in out:
            out.append(s)
        if len(out) == 3:
            break
    return out


def body(c):
    stage = "none" if c["stage"] == "none" else f'{c["stage"]}/{c["stage_age"]}'
    last = "none" if c["last"] == "none" else f'{c["last"]}/{c["last_age"]}'
    lines = [f'via={c["via"]} stage={stage} last={last} agents={c["agents"]}']
    parts = []
    att = att_tokens(c["att"])
    if att:
        parts.append("att=" + ",".join(att))
    ocr = norm(c["ocr"], quotes=True)[:160]
    if ocr:
        parts.append(f'ocr="{ocr}"')
    sc = scene_tokens(c["scene"])
    if sc:
        parts.append("scene=" + ",".join(sc))
    if parts:
        lines.append(" ".join(parts))
    link = norm(c["link"])[:80]
    if link:
        lines.append("link=" + link)
    text = norm(c["text"])
    if len(text) > 240:
        text = text[:180] + "…" + text[-59:]
    lines.append("msg=" + text)
    return "\n".join(lines)


def ctx(**kw):
    d = dict(via="typed", stage="none", stage_age="old", last="none", last_age="old", agents="none",
             att=[], ocr="", scene=[], link="", text="")
    for k in kw:
        assert k in d, k
    d.update(kw)
    return d


def dump(o):
    s = json.dumps(o, ensure_ascii=False, separators=(",", ":"))
    out = []
    for ch in s:
        cat = unicodedata.category(ch)
        if ch in "\u00a0\u3000" or unicodedata.normalize("NFC", ch) != ch or 0x1100 <= ord(ch) <= 0x11FF or (cat in ("Mn", "Mc", "Me", "Cf", "Cc", "Zs", "Zl", "Zp", "Co", "Cn") and ch != " "):
            out.append("\\u%04x" % ord(ch))
        else:
            out.append(ch)
    return "".join(out)


FAMILY = "\U0001F468‍\U0001F469‍\U0001F467‍\U0001F466"  # 7 scalars
E_ACUTE = "é"  # NFC -> U+00E9

cases = [
    # 1-5 基本形态与各个枚举
    ctx(text="Anna's number is 555-0142"),
    ctx(text="停车在B2-35"),
    ctx(via="voice", text="嗯 那个 明天早上八点提醒我交报告"),
    ctx(via="share", text="look at this", link="example.com · A tea ceremony"),
    ctx(via="shortcut", text="idea: a podcast about tea", last="note", last_age="now"),
    # 6-12 stage / last 形态
    ctx(text="可以", stage="approval", stage_age="now", agents="both"),
    ctx(text="no, use the other file", stage="agent_ask", stage_age="min", last="task", last_age="min", agents="computer"),
    ctx(text="再详细点", stage="answer", stage_age="hour", last="recall", last_age="hour", agents="phone"),
    ctx(text="改成4点", stage="note", stage_age="now", last="note", last_age="now"),
    ctx(text="stop", stage="task_running", stage_age="old", last="task", last_age="old", agents="both"),
    ctx(text="thanks", stage="task_done", stage_age="min", last="chat", last_age="min"),
    ctx(text="hello", stage="chat", stage_age="now", last="app", last_age="now"),
    # 13-14 stage=none / last=none 忽略年龄
    ctx(text="stage none ignores age", stage="none", stage_age="now", last="none", last_age="min"),
    ctx(text="last none ignores age", stage="answer", stage_age="min", last="none", last_age="hour"),
    # 15-22 换行 / Tab / 空格 / 不间断空格
    ctx(text="line one\r\nline two"),
    ctx(text="line one\rline two"),
    ctx(text="line one\nline two\nline three"),
    ctx(text="a \n b", ),
    ctx(text="a\n\nb"),
    ctx(text="\n\n  leading and trailing  \r\n\r\n"),
    ctx(text="tab\tseparated\t\tvalues"),
    ctx(text="many    spaces   here  and nbsp　ideographic　　run"),
    # 23 VT 不在空白集合里，保持原样
    ctx(text="vertical\u000btab stays"),
    # 24-26 NFC
    ctx(text="café au lait"),
    ctx(text="Å ngstrom sign and 가 jamo"),
    ctx(text="已经是 NFC 的 é"),
    # 27 text 引号不替换
    ctx(text='she said "ok" and left'),
    # 28-34 text 截断
    ctx(text="x" * 240),
    ctx(text="x" * 241),
    ctx(text="".join(chr(0x4E00 + i % 500) for i in range(300))),
    ctx(text=("0123456789" * 30)),
    ctx(text="a" * 179 + FAMILY + "b" * 100),
    ctx(text="a" * 100 + "\U0001F600" * 150),
    ctx(text="p" * 200 + "…" + "q" * 60),
    # 35-36 combining marks 被截断位置
    ctx(text="b" * 179 + E_ACUTE * 40 + "z" * 60),
    ctx(text="c" * 200 + "́̂̃" + "d" * 56 + "e"),
    # 37-38 ZWJ 序列落在尾部起点
    ctx(text="m" * 230 + FAMILY + "n" * 4),
    ctx(text="s" * 190 + FAMILY * 8),
    # 39-46 ocr
    ctx(att=["image"], ocr='He said "hello"\nsecond line'),
    ctx(att=["screenshot"], ocr="x" * 160),
    ctx(att=["screenshot"], ocr="x" * 161),
    ctx(att=["image*2"], ocr="".join(chr(0x4E00 + i % 300) for i in range(400))),
    ctx(att=["image"], ocr="y" * 159 + FAMILY),
    ctx(att=["image"], ocr="z" * 159 + " tail words"),
    ctx(att=["image"], ocr=" \t\n "),
    ctx(ocr="no attachment but ocr text “curly” stays"),
    # 47-52 att 排序 / 计数 / 非法项
    ctx(att=["video", "image*2", "image"], text="order and merge"),
    ctx(att=["audio", "file", "link", "video", "screenshot", "image"], text="all kinds"),
    ctx(att=["image*1", "file*12"], text="star one"),
    ctx(att=["foo", "image*0", "image*x", "video*-1", "screenshot*2", ""], text="invalid dropped"),
    ctx(att=["link"], link="example.org · Example Domain", text=""),
    ctx(att=["foo"], text="only invalid att, line two omitted"),
    # 53-56 scene
    ctx(scene=["document"], text="scene only"),
    ctx(scene=["error", "code", "document", "receipt"], text="four scenes, three kept"),
    ctx(scene=["bogus", "chat", "chat", "person"], text="dupes and bogus"),
    ctx(att=["screenshot"], ocr="Traceback (most recent call last)", scene=["error", "code"], text="怎么办"),
    # 57-60 link
    ctx(link="域名.cn · 一个很长的标题 " + "长" * 100, text="long link"),
    ctx(link="a.com · multi\nline\r\ntitle", text="link newlines"),
    ctx(link=" \t ", text="whitespace link omitted"),
    ctx(link='b.com · say "hi"', text="quotes kept in link"),
    # 61-63 空文本 + 媒体
    ctx(att=["image"], text=""),
    ctx(att=["video"], text="   \n  ", via="share"),
    ctx(text=""),
    # 64 全部字段
    ctx(via="share", stage="approval", stage_age="min", last="remind", last_age="hour", agents="both",
        att=["image*3", "link"], ocr='Total: "42.50"\nThank you', scene=["receipt", "document"],
        link="shop.example · Receipt 1234", text="把这个记下来\n别忘了报销"),
    # 65 text 里出现类似序列化的片段
    ctx(text="msg=fake\nvia=voice stage=none"),
]


def main():
    assert len(cases) >= 40, len(cases)
    for c in cases:
        b = body(c)
        assert "\n\n" not in b.replace("msg=", "msg=")  # 不会出现空行
        sys.stdout.write(dump({"ctx": c, "body": b}) + "\n")


if __name__ == "__main__":
    main()
