#!/usr/bin/env python3
"""One-shot generator for the UX v3 string catalogs (WP0).

Parses the copy deck tables of docs/design/ux-v3/00-spec.md section 12.2 and writes
App/Resources/V3Thread.xcstrings, V3Composer.xcstrings, V3Strip.xcstrings (en + zh-Hans for every key).
After WP0 the catalogs are edited directly by their owning WP; re-running this script would overwrite them,
so it refuses to run when a catalog already exists unless --force is given.
Count arguments: the spec writes %d, catalogs use %lld (pass Int). appr.high uses positional specifiers (zh reorders).
"""
import json, re, sys, os, collections

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPEC = os.path.join(ROOT, "docs/design/ux-v3/00-spec.md")
OUT = os.path.join(ROOT, "App/Resources")

SECTION_TABLE = [  # (header substring, table)
    ("First run and greetings", "V3Thread"),
    ("Acknowledgements and kept", "V3Thread"),
    ("**Ask**", "V3Thread"),
    ("Tasks, approvals, trust", "V3Thread"),
    ("Permissions, settings lines, errors", "V3Thread"),
    ("Composer and capture", "V3Composer"),
    ("Strip, tabs, settings", "V3Strip"),
    ("Menus and accessibility", "MENUS"),
]
COMPOSER_A11Y = {"a11y.stop", "a11y.mic", "a11y.plus", "a11y.sendas", "a11y.sendas.sel"}
OVERRIDES = {  # key -> (en, zh)  (positional specifiers where zh reorders arguments)
    "appr.high": ("%1$@ wants to delete %2$lld files in %3$@.", "%1$@ 想删除 %3$@ 中的 %2$lld 个文件。"),
    "set.speech.auto": ("Auto · %@", "自动 · %@"),
}

def main():
    force = "--force" in sys.argv
    lines = open(SPEC, encoding="utf-8").read().splitlines()
    start = next(i for i, l in enumerate(lines) if l.startswith("### 12.2"))
    end = next(i for i, l in enumerate(lines) if i > start and l.startswith("## 13."))
    table = None
    tables = {"V3Thread": collections.OrderedDict(), "V3Composer": collections.OrderedDict(), "V3Strip": collections.OrderedDict()}
    for l in lines[start:end]:
        if l.startswith("**"):
            table = next((t for h, t in SECTION_TABLE if h in l), table)
            continue
        m = re.match(r"^\| ([a-z0-9][a-z0-9._]*) \| (.*) \| (.*) \|$", l)
        if not m or table is None:
            continue
        key, en, zh = m.group(1), m.group(2).strip(), m.group(3).strip()
        if key == "Key":
            continue
        t = table
        if t == "MENUS":
            t = "V3Composer" if key in COMPOSER_A11Y else "V3Thread"
        if key in OVERRIDES:
            en, zh = OVERRIDES[key]
        else:
            en, zh = en.replace("%d", "%lld"), zh.replace("%d", "%lld")
        tables[t][key] = (en, zh)
    for name, entries in tables.items():
        path = os.path.join(OUT, name + ".xcstrings")
        if os.path.exists(path) and not force:
            print("exists, skipped:", path); continue
        cat = collections.OrderedDict(sourceLanguage="en", strings=collections.OrderedDict(), version="1.0")
        for k, (en, zh) in entries.items():
            cat["strings"][k] = {"extractionState": "manual", "localizations": {
                "en": {"stringUnit": {"state": "translated", "value": en}},
                "zh-Hans": {"stringUnit": {"state": "translated", "value": zh}}}}
        with open(path, "w", encoding="utf-8") as f:
            json.dump(cat, f, ensure_ascii=False, indent=2, separators=(",", " : "))
            f.write("\n")
        print(name, len(entries), "keys")

main()
