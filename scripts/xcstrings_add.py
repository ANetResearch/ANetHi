#!/usr/bin/env python3
"""Merge {en: zh-Hans} pairs into a String Catalog (sourceLanguage en). Usage: xcstrings_add.py FILE JSON_PAIRS_FILE [--prune-manual]"""
import json, sys, collections
path, pairs_path = sys.argv[1], sys.argv[2]
try: cat = json.load(open(path), object_pairs_hook=collections.OrderedDict)
except FileNotFoundError: cat = collections.OrderedDict(sourceLanguage="en", strings=collections.OrderedDict(), version="1.0")
pairs = json.load(open(pairs_path))
for en, zh in pairs.items():
    cat["strings"][en] = {"extractionState": "manual", "localizations": {
        "en": {"stringUnit": {"state": "translated", "value": en}},
        "zh-Hans": {"stringUnit": {"state": "translated", "value": zh}}}}
cat["strings"] = collections.OrderedDict(sorted(cat["strings"].items()))
json.dump(cat, open(path, "w"), ensure_ascii=False, indent=2, separators=(",", " : ")); open(path, "a").write("\n")
