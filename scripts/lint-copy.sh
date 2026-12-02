#!/usr/bin/env bash
# UX v3 文案 / 规则检查：hero 长度、P9「sent」规则、Locale.current 禁用、SF Symbols 禁用、emoji 禁用、catalog en+zh-Hans 齐全。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
python3 - <<'PY'
import json, re, glob, sys, os
fail = []
cats = {n: json.load(open(f"App/Resources/{n}.xcstrings"))["strings"] for n in ("V3Thread", "V3Composer", "V3Strip")}
EMOJI = re.compile("[\U0001F300-\U0001FAFF☀-➿\U0001F000-\U0001F2FF️]")
for n, strs in cats.items():
    for k, v in strs.items():
        loc = v.get("localizations", {})
        for lang in ("en", "zh-Hans"):
            val = loc.get(lang, {}).get("stringUnit", {}).get("value")
            if not val: fail.append(f"{n}.{k}: missing {lang}"); continue
            if EMOJI.search(val): fail.append(f"{n}.{k}: emoji in {lang}")
            if "!" in val and lang == "en": fail.append(f"{n}.{k}: exclamation mark")
            if k.startswith("hero.") and "%" not in val:
                limit = 28 if lang == "zh-Hans" else 60
                if len(val) > limit: fail.append(f"{n}.{k}: hero {lang} {len(val)} > {limit}")
                if lang == "en" and len(val.split()) > 9: fail.append(f"{n}.{k}: hero > 9 words")
        en = loc.get("en", {}).get("stringUnit", {}).get("value", "")
        zh = loc.get("zh-Hans", {}).get("stringUnit", {}).get("value", "")
        # P9: unpaired path never claims anything was sent, except the negation "Nothing has been sent."
        if k in ("task.queued", "task.queued.sub", "task.queued.cap", "tasks.unpaired", "hero.queued"):
            stripped = en.replace("Nothing has been sent", "")
            if re.search(r"\bsent\b|delivered|on its way", stripped, re.I): fail.append(f"{n}.{k}: P9 violated (en)")
            if re.search(r"已发送|已送达|正在路上", zh): fail.append(f"{n}.{k}: P9 violated (zh)")
        # same placeholder count in en and zh
        if sorted(re.findall(r"%(?:\d\$)?(?:lld|@)", en)) != sorted(re.findall(r"%(?:\d\$)?(?:lld|@)", zh)): fail.append(f"{n}.{k}: placeholder mismatch")
newdirs = ["Packages/HiDesign/Sources/HiDesign/Conversation", "App/Sources/Shell", "App/Sources/Thread", "App/Sources/Composer",
           "App/Sources/Strip", "App/Sources/Session", "App/Sources/Debug", "Packages/HiKit/Sources/HiCore/Conversation"]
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
