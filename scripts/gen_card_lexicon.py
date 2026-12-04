#!/usr/bin/env python3
"""Generates Packages/HiKit/Sources/HiCore/Cards/CardLexicon.swift (doc 31 section 2.4 rule 4).

Usage: scripts/gen_card_lexicon.py <scowl-final-dir>

<scowl-final-dir> is the `final/` directory of SCOWL 2020.12.07
(https://downloads.sourceforge.net/project/wordlist/SCOWL/2020.12.07/scowl-2020.12.07.tar.gz,
sha256 5587667caa20c4891390c2d42dbb4d5c4c3f41bee77af1457ece3ba23fb859cc).

What goes in:
- SCOWL size <= 35, `english-words.*`, `american-words.*` and `british-words.*` (owners and models write `colour`, `grey`), lowercase-only entries made of a-z (so no proper nouns,
  no abbreviations, no possessives).
- Reduced to base forms: a word is dropped when a simple inflection rule (the same rules as `CardLexicon.bases(of:)` in
  Swift) maps it to another word of the list. The Swift lookup applies those rules, so every inflection still matches.
- A short supplement of common scene words SCOWL 35 lacks (listed below).
- Minus every deny word of rule 5 (text-like, number words, months, weekdays, sensitive topics). Region and city names
  are not removed here (they come from Foundation at run time); SCOWL's lowercase entries hold almost none of them.

The licence of SCOWL (MIT-like, see its Copyright file) is quoted in the generated header.
"""
import os
import re
import sys

SIZES = ("10", "20", "35")
# Everyday picture words that SCOWL <= 35 lacks (closed compounds the model writes often, seen in live consider runs).
SUPPLEMENT = ["cozy", "teapot", "windowsill", "lantern", "seashell", "dewdrop", "raincoat", "sunbeam", "moss", "fern",
              "paintbrush", "sketchbook", "houseplant", "rooftop", "treetop", "shoreline", "riverbank", "lamplight", "candlelight",
              "raincloud", "saucer", "birdhouse", "birdsong", "flowerpot", "moonlit", "teakettle"]

DENY_TEXT = "text texts letter letters word words writing written handwriting sign signs signage logo logos label labels caption captions poster posters banner banners headline newspaper number numbers digit digits brand brands name names map maps flag flags portrait face faces selfie photo photos photograph screenshot screen screens document documents receipt ticket passport card cards note notes".split()
# `two` is not denied (doc 31 6.1 must accept "two chairs by an open window"; requests.md).
DENY_NUMBERS = "zero one three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred hundreds thousand thousands million billion dozen".split()
DENY_MONTHS = "january february april june july august september october november december".split()
DENY_WEEKDAYS = "monday tuesday wednesday thursday friday saturday sunday".split()
DENY_SENSITIVE = "hospital clinic doctor doctors nurse medicine medicines pill pills syringe needle wheelchair ambulance bandage surgery funeral grave graves coffin cemetery bank banks coin coins money cash wallet invoice bill bills court courtroom lawyer judge police handcuffs prison jail".split()
DENY = set(DENY_TEXT + DENY_NUMBERS + DENY_MONTHS + DENY_WEEKDAYS + DENY_SENSITIVE)


def bases(x):
    """Candidate base forms of an inflected word. Mirrors `CardLexicon.bases(of:)`."""
    out = []
    n = len(x)
    if x.endswith("ies") and n > 4: out.append(x[:-3] + "y")
    if x.endswith("es") and n > 3: out.append(x[:-2])
    if x.endswith("s") and not x.endswith("ss") and n > 3: out.append(x[:-1])
    if x.endswith("ied") and n > 4: out.append(x[:-3] + "y")
    if x.endswith("ed") and n > 4:
        out += [x[:-2], x[:-1]]
        if n > 5 and x[-3] == x[-4]: out.append(x[:-3])
    if x.endswith("ing") and n > 5:
        out += [x[:-3], x[:-3] + "e"]
        if x[-4] == x[-5]: out.append(x[:-4])
    if x.endswith("er") and n > 4:
        out += [x[:-2], x[:-1]]
        if x[-3] == x[-4]: out.append(x[:-3])
        if x.endswith("ier"): out.append(x[:-3] + "y")
    if x.endswith("est") and n > 5:
        out += [x[:-3], x[:-2]]
        if x[-4] == x[-5]: out.append(x[:-4])
        if x.endswith("iest"): out.append(x[:-4] + "y")
    return out


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    final = sys.argv[1]
    words = set()
    for stem in ("english-words", "american-words", "british-words"):
        for size in SIZES:
            path = os.path.join(final, f"{stem}.{size}")
            for line in open(path, encoding="latin-1"):
                w = line.strip()
                if re.fullmatch(r"[a-z]+", w):
                    words.add(w)
    words |= set(SUPPLEMENT)
    lemmas = {w for w in words if not any(b != w and b in words for b in bases(w))}
    lemmas -= DENY
    lemmas = sorted(lemmas)
    copyright = open(os.path.join(final, "..", "Copyright"), encoding="latin-1").read().split("\n")[:14]
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = os.path.join(root, "Packages/HiKit/Sources/HiCore/Cards/CardLexicon.swift")
    lines = [
        "// GENERATED by scripts/gen_card_lexicon.py. Do not edit by hand.",
        "// Source: SCOWL 2020.12.07 (http://wordlist.aspell.net), size <= 35, english-words + american-words + british-words, lowercase-only entries,",
        "// reduced to base forms, plus a short supplement, minus the deny words of doc 31 section 2.4 rule 5.",
        f"// {len(lemmas)} words.",
        "//",
        "// SCOWL licence (from its Copyright file):",
    ]
    lines += [("//   " + l).rstrip() for l in copyright]
    lines += [
        "import Foundation",
        "",
        "/// Common English words a scene may use (doc 31 section 2.4 rule 4). Base forms only: `contains` also accepts their inflections.",
        "public enum CardLexicon {",
        "    public static let words: Set<String> = Set(raw.split(separator: \" \").map(String.init))",
        "",
        "    /// True when `word` (lowercase) or one of its candidate base forms is in the list.",
        "    public static func contains(_ word: String) -> Bool {",
        "        if words.contains(word) { return true }",
        "        return bases(of: word).contains { words.contains($0) }",
        "    }",
        "",
        "    /// Candidate base forms of an inflected word (plural, past, -ing, comparative). Mirrors `bases` in the generator.",
        "    public static func bases(of x: String) -> [String] {",
        "        var out: [String] = []",
        "        let c = Array(x), n = c.count",
        "        func drop(_ k: Int) -> String { String(c.dropLast(k)) }",
        "        func doubled(_ k: Int) -> Bool { n > k + 1 && c[n - k - 1] == c[n - k - 2] }",
        "        if x.hasSuffix(\"ies\") && n > 4 { out.append(drop(3) + \"y\") }",
        "        if x.hasSuffix(\"es\") && n > 3 { out.append(drop(2)) }",
        "        if x.hasSuffix(\"s\") && !x.hasSuffix(\"ss\") && n > 3 { out.append(drop(1)) }",
        "        if x.hasSuffix(\"ied\") && n > 4 { out.append(drop(3) + \"y\") }",
        "        if x.hasSuffix(\"ed\") && n > 4 { out += [drop(2), drop(1)]; if n > 5 && doubled(2) { out.append(drop(3)) } }",
        "        if x.hasSuffix(\"ing\") && n > 5 { out += [drop(3), drop(3) + \"e\"]; if doubled(3) { out.append(drop(4)) } }",
        "        if x.hasSuffix(\"er\") && n > 4 { out += [drop(2), drop(1)]; if doubled(2) { out.append(drop(3)) }; if x.hasSuffix(\"ier\") { out.append(drop(3) + \"y\") } }",
        "        if x.hasSuffix(\"est\") && n > 5 { out += [drop(3), drop(2)]; if doubled(3) { out.append(drop(4)) }; if x.hasSuffix(\"iest\") { out.append(drop(4) + \"y\") } }",
        "        return out",
        "    }",
        "",
    ]
    # Lines of about 120 characters keep the file diffable; one string literal keeps the compiler fast.
    chunks, cur = [], []
    for w in lemmas:
        if sum(len(x) + 1 for x in cur) + len(w) > 110:
            chunks.append(" ".join(cur)); cur = []
        cur.append(w)
    if cur: chunks.append(" ".join(cur))
    lines.append("    static let raw = \"\"\"")
    lines += ["    " + ch + " \\" for ch in chunks[:-1]]
    lines.append("    " + chunks[-1])
    lines.append("    \"\"\"")
    lines.append("}")
    open(out, "w", encoding="utf-8").write("\n".join(lines) + "\n")
    print(f"wrote {out}: {len(lemmas)} words")


if __name__ == "__main__":
    main()
