#!/usr/bin/env python3
"""One-shot generator for the UX v4 string catalogs (WP0).

Parses the copy deck of docs/design/ux-v4/00-spec.md section 11.4 and writes
App/Resources/V4Home.xcstrings, V4Menu.xcstrings, V4Pages.xcstrings (en + zh-Hans for every key).
V4Home also receives the `hero.*` greeting strings carried over unchanged from V3Thread.xcstrings.
After WP0 the catalogs are edited directly by their owning WP (V4Home = WP2, V4Menu/V4Pages = WP3); re-running
this script would overwrite their work, so it refuses to touch an existing catalog unless --force is given.

Placeholders: the spec writes {x}; catalogs use %lld for counts (n i w r b k) and %@ for text.
With two or more placeholders the specifiers are positional (%1$lld ...) so a translation may reorder them.
"""
import json, re, sys, os, collections

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPEC = os.path.join(ROOT, "docs/design/ux-v4/00-spec.md")
OUT = os.path.join(ROOT, "App/Resources")
V3 = os.path.join(OUT, "V3Thread.xcstrings")

INT_ARGS = {"n", "i", "w", "r", "b", "k"}
TABLES = {"H": "V4Home", "M": "V4Menu", "P": "V4Pages"}
# settings.* row (spec lists the English / Chinese words in order, not keys)
SETTINGS_KEYS = ["settings.general", "settings.capture", "settings.privacy", "settings.network", "settings.storage",
                 "settings.about", "settings.developer", "settings.language", "settings.speech", "settings.speech.auto",
                 "settings.greeting", "settings.redact", "settings.deepseek"]

def convert(s):
    names = re.findall(r"\{([a-z])\}", s)
    def sub(m):
        n = m.group(1)
        idx = None
        return "@@" + n + "@@"
    t = re.sub(r"\{([a-z])\}", sub, s)
    # positional only when more than one placeholder
    order = []
    def pos(m):
        n = m.group(1)
        spec = "lld" if n in INT_ARGS else "@"
        if len(names) > 1:
            if n not in order: order.append(n)
            return "%%%d$%s" % (order.index(n) + 1, spec)
        return "%" + spec
    return re.sub(r"@@([a-z])@@", pos, t)

SPLIT = re.compile(r"\s+/\s*|\s*/\s+")

def split_keys(cell):
    parts = [p.strip() for p in cell.split(" / ")]
    keys = []
    for p in parts:
        if p.startswith("."):
            keys.append(keys[0].rsplit(".", 1)[0] + p)
        elif "." in p or not keys:
            keys.append(p)
        else:
            pre = keys[0].rsplit(".", 1)[0] + "." if "." in keys[0] else ""
            keys.append(pre + p)
    return keys

def main():
    force = "--force" in sys.argv
    lines = open(SPEC, encoding="utf-8").read().splitlines()
    start = next(i for i, l in enumerate(lines) if l.startswith("### 11.4"))
    end = next(i for i, l in enumerate(lines) if i > start and l.startswith("Greeting strings"))
    tables = {t: collections.OrderedDict() for t in TABLES.values()}
    for l in lines[start:end]:
        m = re.match(r"^\| ([HMP]) \| (.*?) \| (.*?) \| (.*) \|$", l)
        if not m: continue
        t, kc, en, zh = m.group(1), m.group(2).strip(), m.group(3).strip(), m.group(4).strip()
        tab = tables[TABLES[t]]
        if kc == "settings.*":
            ens = [x.strip() for x in re.split(r"[;,]", en)]
            zhs = [x.strip() for x in re.split(r"[;；、]", zh)]
            assert len(ens) == len(zhs) == len(SETTINGS_KEYS), (ens, zhs)
            for k, e, z in zip(SETTINGS_KEYS, ens, zhs): tab[k] = (e, z)
            continue
        keys = split_keys(kc)
        if len(keys) == 1:
            tab[keys[0]] = (convert(en), convert(zh)); continue
        ens = [p.strip() for p in SPLIT.split(en)]
        zhs = [p.strip() for p in SPLIT.split(zh)]
        assert len(keys) == len(ens) == len(zhs), (kc, ens, zhs)
        for k, e, z in zip(keys, ens, zhs): tab[k] = (convert(e), convert(z))
    # carry the greeting strings over unchanged
    v3 = json.load(open(V3, encoding="utf-8"))["strings"]
    for k, v in v3.items():
        if k.startswith("hero."):
            loc = v["localizations"]
            tables["V4Home"][k] = (loc["en"]["stringUnit"]["value"], loc["zh-Hans"]["stringUnit"]["value"])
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
