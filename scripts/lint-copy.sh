#!/usr/bin/env bash
# UX v3 + v4 文案 / 规则检查：zh-Hans 全角标点（文档 35）、hero 长度、P9「sent」规则、Locale.current 禁用、SF Symbols 禁用、emoji 禁用（所有 .xcstrings 与 Swift 字符串）、catalog en+zh-Hans 齐全、
# V4 表（V4Home/V4Menu/V4Pages/V4Node）：en+zh 齐全、占位符数一致、en 无 `!`、P9（排队类文案不得说 sent）、问候 ≤ 8 词 / ≤ 14 字、无命令式帮助（白名单：输入框占位符等）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
python3 - <<'PY'
import json, re, glob, sys, os
fail = []
cats = {n: json.load(open(f"App/Resources/{n}.xcstrings"))["strings"] for n in ("V3Thread", "V3Composer", "V3Strip")}
EMOJI = re.compile("[\U0001F300-\U0001FAFF\U0001F000-\U0001F2FF☀-➿⌚-⏿⬀-⯿〰〽㊗㊙️]")
V4NAMES = ("V4Home", "V4Menu", "V4Pages", "V4Node", "V4Docs", "Shell", "Tasks")      # Shell, Tasks: the tab navigation and the task screens (ia-spec 6.11, 6.12)
cats.update({n: json.load(open(f"App/Resources/{n}.xcstrings"))["strings"] for n in V4NAMES})
# 命令式帮助白名单（A9）：这些 V4Home key 本来就是按钮 / 占位符。
IMPERATIVE = re.compile(r"^(Swipe|Tap|Press|Drag|Long.?press|Hold|Click|Try|Use|Slide|Pull)\b", re.I)
IMPERATIVE_ALLOW = {"composer.placeholder", "composer.placeholder.ask", "openSettings", "pair", "retry", "approve.hold", "pair.scan", "pair.paste"}
# P9：这些 key 描述「排队 / 未配对」，不得声称已发出（否定句 "Nothing has been sent" 允许）。
P9_KEYS = {"task.queued", "task.queued.sub", "task.queued.cap", "tasks.unpaired", "hero.queued",
           "unpaired.queued", "tasks.unpaired.d", "trace.queued"}
# 规格 5.6：V4Node 的 P9 键（不得谎称已发出/已送达；task.delivered 本身就是「已送达」，只禁 sent）。
P9_NODE_NO_DELIVERY = {"task.handed", "pair.notyet"}
P9_NODE_NO_SENT = {"task.delivered"}
# 规格 4.4：这些词永远不出现在界面文案里（V4Node en）。
NEVER_WORDS = re.compile(r"always running|24/7|\binstant|real-time|\bresident|live connection", re.I)
def lang_en_check(k, en):
    return k not in IMPERATIVE_ALLOW and bool(IMPERATIVE.match(en))
for n, strs in cats.items():
    for k, v in strs.items():
        loc = v.get("localizations", {})
        for lang in ("en", "zh-Hans"):
            val = loc.get(lang, {}).get("stringUnit", {}).get("value")
            if not val: fail.append(f"{n}.{k}: missing {lang}"); continue
            if EMOJI.search(val): fail.append(f"{n}.{k}: emoji in {lang}")
            if "!" in val and lang == "en": fail.append(f"{n}.{k}: exclamation mark")
            if k.startswith("hero.") and "%" not in val:
                if n in V4NAMES:        # v4 规格 11.2 / 12.6：≤ 8 词，中文 ≤ 14 字
                    if lang == "zh-Hans" and len(val) > 14: fail.append(f"{n}.{k}: greeting zh {len(val)} > 14")
                    if lang == "en" and len(val.split()) > 8: fail.append(f"{n}.{k}: greeting > 8 words")
                else:
                    limit = 28 if lang == "zh-Hans" else 60
                    if len(val) > limit: fail.append(f"{n}.{k}: hero {lang} {len(val)} > {limit}")
                    if lang == "en" and len(val.split()) > 9: fail.append(f"{n}.{k}: hero > 9 words")
        en = loc.get("en", {}).get("stringUnit", {}).get("value", "")
        zh = loc.get("zh-Hans", {}).get("stringUnit", {}).get("value", "")
        # P9: unpaired path never claims anything was sent, except the negation "Nothing has been sent."
        if k in P9_KEYS:
            stripped = en.replace("Nothing has been sent", "")
            if re.search(r"\bsent\b|delivered|on its way", stripped, re.I): fail.append(f"{n}.{k}: P9 violated (en)")
            if re.search(r"已发送|已送达|正在路上", zh): fail.append(f"{n}.{k}: P9 violated (zh)")
        if n == "V4Node":
            if k in P9_NODE_NO_DELIVERY:
                if re.search(r"\bsent\b|delivered|on its way", en, re.I): fail.append(f"{n}.{k}: P9 violated (en)")
                if re.search(r"已发送|已送达|正在路上", zh): fail.append(f"{n}.{k}: P9 violated (zh)")
            if k in P9_NODE_NO_SENT:
                if re.search(r"\bsent\b|on its way", en, re.I): fail.append(f"{n}.{k}: P9 violated (en)")
            if NEVER_WORDS.search(en): fail.append(f"{n}.{k}: forbidden word in en")
        if n in ("V4Home", "V4Node") and lang_en_check(k, en):
            fail.append(f"{n}.{k}: imperative help text")
        # same placeholder count in en and zh
        if sorted(re.findall(r"%(?:\d\$)?(?:lld|@)", en)) != sorted(re.findall(r"%(?:\d\$)?(?:lld|@)", zh)): fail.append(f"{n}.{k}: placeholder mismatch")
# ia-spec 1.2 and 6.14 (lane ia-h3): the V4 tables never say "代理" (an agent is 智能体), "ANet Inbox" (everyday copy says ANet or names
# the computer), or the first person "me" in English. Allowed: text the composer is prefilled with, which the owner then sends as their own.
ME_ALLOW = {("V4Home", "photo.remind.draft")}
for n in V4NAMES:
    for k, v in cats[n].items():
        loc = v.get("localizations", {})
        en = loc.get("en", {}).get("stringUnit", {}).get("value", "") or ""
        zh = loc.get("zh-Hans", {}).get("stringUnit", {}).get("value", "") or ""
        if "代理" in zh: fail.append(f"{n}.{k}: 代理 in zh-Hans (use 智能体)")
        if "ANet Inbox" in en or "ANet Inbox" in zh: fail.append(f"{n}.{k}: ANet Inbox in everyday copy")
        if re.search(r"\bme\b", en, re.I) and (n, k) not in ME_ALLOW: fail.append(f"{n}.{k}: first person 'me' in en")
        # ia-spec 1.2 (review of ia-h3): a computer is never a node; requests are not mail; a computer is Connected or Not
        # responding; trust levels are words, never T0-T3; level 3 is "Act without asking", never Autopilot.
        if re.search(r"\bnodes?\b|\bmailbox|\bautopilot\b|\bT%(?:\d\$)?lld", en, re.I): fail.append(f"{n}.{k}: never-say term in en ({en!r})")
        if en.strip() in ("Online", "Offline") or zh.strip() in ("在线", "离线"): fail.append(f"{n}.{k}: Online/Offline (use Connected / Not responding)")
        if re.search(r"节点|信箱|自动模式|自动档|T%(?:\d\$)?lld", zh): fail.append(f"{n}.{k}: never-say term in zh-Hans ({zh!r})")
# ia-spec 1.2: 本机 and 这部手机 are never said (这台手机), and an agent is 智能体 in Chinese, in every app catalog.
ZH_NEVER = re.compile(r"本机|这部手机|agent", re.I)
ZH_NEVER_ALLOW = re.compile(r"Agent Network|agentnetwork\.org\.cn")      # the product name of the wordmark and its domain
for f in sorted(glob.glob("App/Resources/*.xcstrings") + glob.glob("Extensions/*/*.xcstrings")
                + ["Packages/HiDesign/Sources/HiDesign/Resources/HiDesign.xcstrings"]):
    if f.endswith("InfoPlist.xcstrings"): continue
    for k, v in json.load(open(f, encoding="utf-8"))["strings"].items():
        zh = v.get("localizations", {}).get("zh-Hans", {}).get("stringUnit", {}).get("value", "") or ""
        if ZH_NEVER.search(ZH_NEVER_ALLOW.sub("", zh)): fail.append(f"{f}: {k!r}: never-say term in zh-Hans ({zh!r})")
# V4 表必须有 key 且 en/zh 齐全（上面循环已逐 key 检查缺失）；这里检查表本身非空。
for n in V4NAMES:
    if not cats[n]: fail.append(f"{n}: empty catalog")
# 中文标点（文档 35 §2.3）：zh-Hans 值里汉字后面直接跟 ASCII , : ; ? ! 即失败（用全角 ，：；？！）。
HAN_ASCII = re.compile(r"[\u3400-\u9fff\uf900-\ufaff][,:;?!]")
# emoji：所有 .xcstrings（含 HiDesign / HiKit 包内）
for f in glob.glob("**/*.xcstrings", recursive=True):
    if "/build/" in f or f.startswith("refs/") or "/.build/" in f: continue
    for k, v in json.load(open(f, encoding="utf-8"))["strings"].items():
        zh = v.get("localizations", {}).get("zh-Hans", {}).get("stringUnit", {}).get("value", "")
        if HAN_ASCII.search(zh): fail.append(f"{f}: {k!r}: ASCII punctuation after Han in zh-Hans ({zh!r}); use full-width")
    for i, line in enumerate(open(f, encoding="utf-8").read().splitlines(), 1):
        if EMOJI.search(line): fail.append(f"{f}:{i}: emoji")
newdirs = ["Packages/HiDesign/Sources/HiDesign/Conversation", "App/Sources/Shell", "App/Sources/Thread", "App/Sources/Composer",
           "App/Sources/Strip", "App/Sources/Session", "App/Sources/Debug", "Packages/HiKit/Sources/HiCore/Conversation",
           # UX v4
           "App/Sources/Home", "App/Sources/Menu", "App/Sources/Pages", "App/Sources/Harness", "Packages/HiKit/Sources/HiCore/Stage", "Packages/HiKit/Sources/HiCore/Menu",
           "Packages/HiDesign/Sources/HiDesign/Components", "Packages/HiDesign/Sources/HiDesign/Charts", "Packages/HiDesign/Sources/HiDesign/Motion",
           # 文档 31：水彩卡片
           "App/Sources/Cards", "Packages/HiKit/Sources/HiCore/Cards",
           # 文档 34：笔记文档（Markdown / HTML）
           "App/Sources/Documents", "Packages/HiKit/Sources/HiCore/Documents",
           # ia-spec 7.3: tasks and the ANet tab
           "App/Sources/Tasks", "App/Sources/ANet", "Packages/HiKit/Sources/HiCore/Tasks"]
files = [f for d in newdirs for f in glob.glob(d + "/**/*.swift", recursive=True)]
bans = [(r"Locale\.current\b", "Locale.current (use .hi)"), (r"systemName:|systemImage:|Image\(systemName", "SF Symbol"),
        (r"AppleLanguages", "AppleLanguages write"), (r"NSLocalizedString", "NSLocalizedString")]
for f in files:
    s = open(f, encoding="utf-8").read()
    for i, line in enumerate(s.splitlines(), 1):
        code = line.split("//")[0]
        for pat, what in bans:
            if re.search(pat, code): fail.append(f"{f}:{i}: {what}")
        if EMOJI.search(line): fail.append(f"{f}:{i}: emoji")
if fail:
    print("lint-copy: FAIL"); print("\n".join(fail)); sys.exit(1)
print(f"lint-copy: ok ({sum(len(v) for v in cats.values())} keys, {len(files)} files)")
PY
