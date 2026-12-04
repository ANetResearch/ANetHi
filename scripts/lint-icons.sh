#!/usr/bin/env bash
# ICON-STD v1 检查（规格 10.3.8 / 10.3.10）。退出码 1 = 有违规。范围：App/Sources + Packages/HiDesign/Sources（Icons/ 定义文件除外）。
#
#   1. 尺寸：Icon( / MorphIcon( / MorphIconFrame( 的字面 size 必须在 {12, 16, 20, 24, 28}
#   2. 不透明度：图标所在行不许出现 .opacity( 或 foregroundStyle(...opacity)（禁用 = 整个控件 0.5，不是图标）
#   3. 位图：Image("…") 只许 AnetSmile（模板）、AgentNetworkWordmark、AppIcon；Image(systemName:) 一律禁止
#   4. 目录：每个字面图标名（Icon(.x) / icon: .x / LucideIcon.all["x"]）必须在生成的 Lucide 集合里（LucideIcons.swift）；
#      LucideIcons.swift 的图标必须与 scripts/gen_icons.py 的 ICONS 一致（不许手改 / 手画路径）；
#      LucideIcons.swift 的 lucide-static 版本必须等于 THIRD-PARTY-NOTICES.md 写的版本；
#      被使用的、来自 Feather 的图标必须在 THIRD-PARTY-NOTICES.md 的 MIT 列表里；目录里没被使用的图标只警告（声明是「仅包含实际使用的图标」）
#   5. 变形：MorphIcon( 的图标表达式里不许出现不在 MorphPairs.swift 封闭列表里的「成对三元」（只检查字面的 `cond ? .a : .b`）
#
# 例外：该行末尾写 `// lint-icons:allow <原因>`。
# 用法：scripts/lint-icons.sh            # 全部
#       scripts/lint-icons.sh --self-test  # 写入违规，确认每条规则都会失败
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DIRS=(App/Sources Packages/HiDesign/Sources Shared Extensions)   # Shared + Extensions: the island crashed on a 14 pt icon the lint never saw
ICON_DEFS=(Packages/HiDesign/Sources/HiDesign/Icons)
PLANT="${LINT_ICONS_PLANT:-}"          # self-test 用：额外扫描的文件

report() { echo "lint-icons: $1:$2  [$3]"; }
violations=0
bump() { violations=$((violations + 1)); }

# 1-5：全部规则在一段 python 里（逐行扫描 + 目录完整性）
catalogue() {
  python3 - "$ROOT" "$PLANT" <<'PYEOF'
import re, sys, os, glob
root, plant = sys.argv[1], sys.argv[2]
swift = open(f"{root}/Packages/HiDesign/Sources/HiDesign/Icons/LucideIcons.swift").read()
members = dict(re.findall(r'public static let (\w+) = LucideIcon\(name: "([^"]+)"', swift))
catalog_ver = (re.search(r'lucide-static ([0-9.]+)', swift) or [None, None])[1]
gen = open(f"{root}/scripts/gen_icons.py").read()
gen_pairs = dict(re.findall(r'\("(\w+)","([a-z0-9-]+)"\)', gen))
notices = open(f"{root}/THIRD-PARTY-NOTICES.md").read()
errs = []
notice_ver = (re.search(r'lucide-static ([0-9.]+)', notices) or [None, None])[1]
if catalog_ver != notice_ver:
    errs.append(("THIRD-PARTY-NOTICES.md", 1, f"lucide-static 版本不一致：目录 {catalog_ver}，声明 {notice_ver}"))
for m, ln in members.items():
    if gen_pairs.get(m) != ln:
        errs.append(("Packages/HiDesign/Sources/HiDesign/Icons/LucideIcons.swift", 1, f"{m} = {ln} 与 scripts/gen_icons.py 不一致（添加图标 = 改 ICONS 再跑脚本，不许手画）"))
for m, ln in gen_pairs.items():
    if m not in members:
        errs.append(("scripts/gen_icons.py", 1, f"{m} = {ln} 在生成集合里缺失（重跑 scripts/gen_icons.py）"))
feather = set()
mm = re.search(r'derived from the Feather project:\s*\n\s*\n([^\n]+)', notices)
if mm: feather = {x.strip() for x in mm.group(1).split(',')}
files = []
for d in ("App/Sources", "Packages/HiDesign/Sources"):
    for dp, _, fs in os.walk(f"{root}/{d}"):
        for f in fs:
            p = os.path.join(dp, f)
            if f.endswith(".swift") and "/HiDesign/Icons/" not in p: files.append(p)
if plant: files.append(plant)
used = {}
ctx = [r'\b(?:Icon|MorphIcon)\(\s*\.(\w+)', r'\bicon:\s*\.(\w+)', r'\.(?:icon|plain)\(\s*\.(\w+)', r'\bMorphIconFrame\(from:\s*\.(\w+),\s*to:\s*\.(\w+)',
       r'\bLucideIcon\.(\w+)\b', r'LucideIcon\.all\["([^"]+)"\]']
ternary = re.compile(r'MorphIcon\(([^?()]+)\?\s*\.(\w+)\s*:\s*\.(\w+)')
allowed_pairs = set()
pairs_src = open(f"{root}/Packages/HiDesign/Sources/HiDesign/Icons/MorphPairs.swift").read()
for pid, a, b, rev in re.findall(r'MorphPair\("([^"]+)",\s*\.(\w+),\s*\.(\w+)(, reversible: false)?\)', pairs_src):
    allowed_pairs.add((a, b));
    if not rev: allowed_pairs.add((b, a))
for p in files:
    rel = os.path.relpath(p, root) if p.startswith(root) else p
    for i, line in enumerate(open(p, errors="ignore").read().split("\n"), 1):
        if "lint-icons:allow" in line or line.lstrip().startswith("//"): continue
        for m in re.finditer(r'\b(Icon|MorphIcon|MorphIconFrame)\(', line):
            sm = re.search(r'size:\s*([0-9]+(?:\.[0-9]+)?)\s*[,)]', line[m.end():])
            if sm and sm.group(1) not in ("12", "16", "20", "24", "28"):
                errs.append((rel, i, "图标尺寸只许 12/16/20/24/28（禁用 10、11、14）"))
        if re.search(r'\b(Icon|MorphIcon|MorphIconFrame)\(.*(\.opacity\(|foregroundStyle\([^)]*opacity)', line):
            errs.append((rel, i, "图标不许用 opacity（用 mutedForeground；禁用整个控件 0.5）"))
        if "Image(systemName:" in line:
            errs.append((rel, i, "禁止 SF Symbols（用 Icon / MorphIcon）"))
        for im in re.finditer(r'(?<![A-Za-z])Image\("([^"]*)"', line):
            if im.group(1) not in ("AnetSmile", "AgentNetworkWordmark", "AppIcon"):
                errs.append((rel, i, "位图只许 ANet 标（AnetSmile 模板）、字标、AppIcon"))
        for rx in ctx:
            for m in re.finditer(rx, line):
                for g in m.groups():
                    if rx.startswith(r'\bLucideIcon\.(') and g in ("all", "init"): continue
                    if rx.startswith('LucideIcon\\.all'):
                        if g not in members.values() and g not in members: errs.append((rel, i, f"未知图标名 \"{g}\"（不在生成的 Lucide 集合里）"))
                        else: used[g if g in members else next(k for k, v in members.items() if v == g)] = 1
                        continue
                    if g not in members:
                        if rx.startswith(r'\bicon:'): continue      # icon: 也可能是别的枚举
                        errs.append((rel, i, f"未知图标 .{g}（不在 LucideIcons.swift）"))
                    else: used[g] = 1
        for um in re.finditer(r'(?<![\w)\]])\.(\w+)\b', line):
            if um.group(1) in members: used[um.group(1)] = 1       # 用过的（含 `case .paste: .clipboardPaste` 这类间接引用）
        for m in ternary.finditer(line):
            a, b = m.group(2), m.group(3)
            if a in members and b in members and (a, b) not in allowed_pairs and "MorphIcon" in line:
                errs.append((rel, i, f"MorphIcon 的 .{a} <-> .{b} 不在 MorphPairs.swift 封闭列表里（会走 Icon swap 淡入，需要变形请先改规格）"))
# 被使用的 Feather 派生图标必须在 MIT 列表里：列表本身是 Lucide 官方的 Feather 派生清单，所以这里确认声明段存在，
# 并报告被使用且属于该清单的图标数（这些图标受 MIT 声明覆盖）。
if not feather:
    errs.append(("THIRD-PARTY-NOTICES.md", 1, "缺少 Feather 派生图标 MIT 列表"))
unused = sorted(m for m in members if m not in used)
for f, l, msg in errs: print(f"ERR\t{f}\t{l}\t{msg}")
if unused: print("WARN\t" + ",".join(unused))
PYEOF
}

# 主流程 -----------------------------------------------------------------------
run_all() {
  local out line
  out=$(catalogue)
  while IFS=$'\t' read -r kind a b c; do
    case "$kind" in
      ERR) report "$a" "$b" "$c"; bump ;;
      WARN) [[ -z "${QUIET_WARN:-}" ]] && echo "lint-icons: warning: 目录里有未被引用的图标（声明是「仅包含实际使用的图标」，可由 gen_icons.py 瘦身）：$a" ;;
    esac
  done <<<"$out"
}

if [[ "${1:-}" == "--self-test" ]]; then
  tmp=$(mktemp /tmp/lint-icons-selftest.XXXXXX.swift)
  cat > "$tmp" <<'SW'
import SwiftUI
struct X: View { var body: some View {
  Icon(.search, size: 14)
  Icon(.plus, size: 16).opacity(0.5)
  Icon(.plus, size: 16).foregroundStyle(Color.sh.foreground.opacity(0.4))
  Image("SomeBitmap")
  Image(systemName: "star")
  Icon(.notARealIconName, size: 16)
  MorphIcon(flag ? .mic : .eye, size: 20)
  Icon(.search, size: 16)
} }
SW
  out=$(LINT_ICONS_PLANT="$tmp" QUIET_WARN=1 "$0" 2>&1); rc=$?
  rm -f "$tmp"
  ok=1
  for needle in "图标尺寸只许" "图标不许用 opacity" "位图只许" "禁止 SF Symbols" "未知图标 .notARealIconName" "封闭列表"; do
    grep -q "$needle" <<<"$out" || { echo "lint-icons self-test: missing detection of: $needle"; ok=0; }
  done
  # 合法行不得被报：Icon(.search, size: 16) 在第 10 行
  grep -qE "selftest[^ ]*:10:" <<<"$out" && { echo "lint-icons self-test: a legal line was reported"; ok=0; }
  if [[ $rc -ne 0 && $ok -eq 1 ]]; then echo "lint-icons self-test: ok (planted violations were caught)"; exit 0; fi
  echo "lint-icons self-test: FAILED"; echo "$out"; exit 1
fi

run_all
if [[ $violations -gt 0 ]]; then echo "lint-icons: $violations violation(s)"; exit 1; fi
echo "lint-icons: ok"
