#!/usr/bin/env bash
# 文件归属检查（规格 8.0）。用法：scripts/check-owners.sh <wp0|wp-a|wp-b|wp-c|wp-ui> <base-ref>
# 对 `git diff --name-only <base>...HEAD` 的每个路径，要求命中 docs/design/harness/owners.txt 里该 WP 的某个 glob。
# glob：`**` 任意层级，`*` 单层（不含 `/`），`?` 单个字符。owners.txt 每行 `<WP> <glob>`，`#` 开头为注释。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
wp="${1:?usage: check-owners.sh <wp> <base-ref>}"
base="${2:?usage: check-owners.sh <wp> <base-ref>}"
git rev-parse --verify --quiet "$base^{commit}" >/dev/null || { echo "check-owners: unknown base '$base'" >&2; exit 2; }
git diff --name-only "$base"...HEAD | OWNERS=docs/design/harness/owners.txt WP="$wp" python3 -I -c '
import os, re, sys
wp, owners = os.environ["WP"], os.environ["OWNERS"]
def rx(g):
    out, i = "", 0
    while i < len(g):
        if g.startswith("**/", i): out += "(?:.*/)?"; i += 3
        elif g.startswith("**", i): out += ".*"; i += 2
        elif g[i] == "*": out += "[^/]*"; i += 1
        elif g[i] == "?": out += "[^/]"; i += 1
        else: out += re.escape(g[i]); i += 1
    return re.compile("^" + out + "$")
pats, known = [], set()
for line in open(owners, encoding="utf-8"):
    line = line.strip()
    if not line or line.startswith("#"): continue
    w, g = line.split(None, 1); known.add(w)
    if w == wp: pats.append(rx(g.strip()))
if wp not in known: print(f"check-owners: unknown WP {wp} (known: {sorted(known)})"); sys.exit(2)
bad = [p for p in (l.rstrip("\n") for l in sys.stdin) if p and not any(r.match(p) for r in pats)]
if bad:
    print(f"check-owners: FAIL ({wp}): {len(bad)} path(s) outside its ownership"); print("\n".join("  " + b for b in bad)); sys.exit(1)
print(f"check-owners: ok ({wp})")
'
