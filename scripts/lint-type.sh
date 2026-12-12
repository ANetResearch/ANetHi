#!/usr/bin/env bash
# Typography v2 rules (docs/design/ux-v4/35-typography.md section 6.1). Exit 1 = violations.
#
# One scale: six roles (`HiType`: display 28, title 22, body 17, callout 15, caption 13, meta 12), two weights, two inks. Text is set
# with `HiText(...)`, `.hiType(...)`, `.mdStyle(...)` (Markdown table) or `HiFont.*`; nothing else names a face, a size, a weight, a tracking value or a
# line box. Scope: App/Sources, Shared, Extensions, Packages/HiDesign/Sources, except the token files (HiDesign/Theme/Type.swift,
# Typography.swift) and the debug galleries (App/Sources/Debug/**, IconGallery.swift, SystemSurfacesGallery.swift).
#
# Fails on:
#   raw faces and sizes     Font.custom(  .custom("  UIFont(name:  .system(size:  systemFont(ofSize  monospacedSystemFont  UIFont.preferredFont
#                           Font(UIFont  `size: <digits>` inside .font(...)
#   system text styles      .font(.largeTitle|.title|.title2|.title3|.headline|.body|.callout|.subheadline|.footnote|.caption|.caption2)
#   retired APIs            .sh(.xs|.sm13|.sm|.base|.lg|.xl…)  .shMono(  .shFont(  .hi(.  HiStageText(  HiMetaText(  HiMonoCaption(  HiStageFont
#                           ShSize  ShWeight  StageSize  hiMarginPlus
#   decoration              .fontWeight(  .bold()  .italic()  .tracking(  .kerning(  .textCase(.uppercase)  .uppercased()  .lineSpacing(
#   mono words              `meta` (Geist Mono) on localized copy: hiL( / nL( / L( / V4.xxx( followed by .hiType(.meta, or HiText(<copy>, .meta)
#   stack gaps              a VStack with a numeric spacing under 16 between two texts: HiTextStack / HiFont.gap (see `gaps` below)
# Exception: `// lint-type:allow <reason>` at the end of the line (the citation marker's fixed size, word-layout measuring code).
#
# Usage: scripts/lint-type.sh             # everything
#        scripts/lint-type.sh --self-test # plants one violation per rule and checks that each fails
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DIRS=(App/Sources Shared Extensions Packages/HiDesign/Sources)
EXCLUDE='(Packages/HiDesign/Sources/HiDesign/Theme/(Type|Typography)\.swift|App/Sources/Debug/|App/Sources/IconGallery\.swift|App/Sources/SystemSurfacesGallery\.swift)'

RULES=(
  'Font\.custom\(|\.custom\("~~raw face: use HiType (HiText / .hiType)'
  'UIFont\(name:|UIFont\.preferredFont|systemFont\(ofSize|monospacedSystemFont|\.system\(size:~~raw UIKit / system font: use HiFont.ui(role)'
  'Font\(UIFont|Font\([A-Za-z.]+ as CTFont~~font built outside HiFont'
  '(^|[^A-Za-z0-9_])\.font\([^)]*size: *[0-9]~~point size in a font expression'
  '(^|[^A-Za-z0-9_])\.font\(\.(largeTitle|title|title2|title3|headline|body|callout|subheadline|footnote|caption|caption2)\b~~system text style used directly: use HiType'
  '\.sh\(\.(xs|sm13|sm|base|lg|xl[0-9]?|display)\b|\.shMono\(|\.shFont\(~~retired ShSize API: use HiType'
  '(^|[^A-Za-z0-9_])\.?hi\(\.~~retired note role (HiTextRole): use HiType'
  'HiStageText\(|HiMetaText\(|HiMonoCaption\(|HiStageFont~~retired Stage text API: HiText(text, role).stageBlock() / HiText(text, .caption)'
  '\bShSize\b|\bShWeight\b|\bStageSize\b|hiMarginPlus~~retired type token'
  '\.fontWeight\(|\.bold\(\)~~weight is the role'"'"'s strong flag (400 / 500 only)'
  '\.italic\(\)~~no italic (Geist has none; synthesized)'
  '(^|[^A-Za-z0-9_])\.(tracking|kerning)\(~~tracking belongs to the role (display Latin only)'
  '\.textCase\(\.uppercase\)|\.uppercased\(\)~~no all-caps: sentence case in the copy'
  '(^|[^A-Za-z0-9_])\.lineSpacing\(~~line boxes belong to the role'
  '(hiL|nL|L|V4\.[a-z]+)\("[^"]*"[^)]*\)\)?\.hiType\(\.meta|HiText\((hiL|nL|L|V4\.[a-z]+)\(.*, \.meta[,)]~~meta (Geist Mono) is for figures and IDs, not copy: use caption'
)

violations=0
scan() {
  local d f r pat why hit
  for d in "${DIRS[@]}"; do
    [[ -d "$d" ]] || continue
    while IFS= read -r f; do
      [[ "$f" =~ $EXCLUDE ]] && continue
      for r in "${RULES[@]}"; do
        pat="${r%%~~*}"; why="${r#*~~}"
        while IFS= read -r hit; do
          [[ -z "$hit" ]] && continue
          echo "lint-type: $f:$hit  [$why]"; violations=$((violations + 1))
        done < <(grep -nE "$pat" "$f" | grep -v 'lint-type:allow' | grep -vE '^[0-9]+:[[:space:]]*(//|///|\*)')
      done
    done < <(find "$d" -name '*.swift' | sort)
  done
}

# Stack gaps between text roles (doc 35 section 2.2): a VStack whose direct children set two texts one under the other takes its
# spacing from the type scale (`HiTextStack`, `HiFont.gap`, `HiFont.paragraphGap`), not from a number. Reported: a `VStack(` /
# `LazyVStack(` with a numeric `spacing:` under 16 and two adjacent text children (HiText, Text(...).hiType / .mdStyle, the Sh* text
# parts, PageLabel, Markdown text, HiTextStack; an `if` counts when every branch is text). 16 and above is the spacing between
# blocks, fields and sections (ShFieldSet 16, ShFieldGroup 20, page sections 24-36), and a stack of controls is not a text stack.
GAPS_PY=$(cat <<'PY'
import re, sys
TEXT = re.compile(r'^(HiText|HiTextStack|PageLabel|ShFieldLabel|ShFieldDescription|ShFieldError|ShItemTitle|ShItemDescription|ShDrawerTitle|'
                  r'ShDrawerDescription|ShEmptyTitle|ShEmptyDescription|ShLabel|MarkdownLineText|MarkdownTextBlocks|MarkdownBlocksView|'
                  r'StageMarkdownText|StageResultText|HiFlowText)\(')
STACK = re.compile(r'\b(?:Lazy)?VStack\(')
NUMBER = re.compile(r'^\s*\d+(\.\d+)?\s*$')

def clean(src):
    """Comments and string contents blanked (newlines kept), so braces inside them do not count."""
    out = []; i = 0; n = len(src); mode = 'code'; modes = []; interp = []
    while i < n:
        c = src[i]
        if mode == 'code':
            if src.startswith('//', i):
                j = src.find('\n', i); j = n if j < 0 else j
                out.append(' ' * (j - i)); i = j; continue
            if src.startswith('/*', i):
                j = src.find('*/', i + 2); j = n if j < 0 else j + 2
                out.append(''.join('\n' if x == '\n' else ' ' for x in src[i:j])); i = j; continue
            if src.startswith('"""', i): mode = 'ml'; out.append('"""'); i += 3; continue
            if c == '"': mode = 'str'; out.append('"'); i += 1; continue
            if interp:
                if c == '(': interp[-1] += 1
                elif c == ')':
                    if interp[-1] == 0:
                        interp.pop(); mode = modes.pop(); out.append(' '); i += 1; continue
                    interp[-1] -= 1
            out.append(c); i += 1; continue
        end = '"""' if mode == 'ml' else '"'
        if c == '\\' and i + 1 < n:
            if src[i + 1] == '(':
                modes.append(mode); interp.append(0); mode = 'code'; out.append('  '); i += 2; continue
            out.append(('\n' if c == '\n' else ' ') + ('\n' if src[i + 1] == '\n' else ' ')); i += 2; continue
        if src.startswith(end, i): out.append(end); i += len(end); mode = 'code'; continue
        out.append('\n' if c == '\n' else ' '); i += 1
    return ''.join(out)

def close(s, i, a, b):
    d = 0
    for j in range(i, len(s)):
        if s[j] == a: d += 1
        elif s[j] == b:
            d -= 1
            if d == 0: return j
    return -1

def statements(body):
    """Top-level statements of a closure body: split at newlines (unless a bracket is open or the line continues with '.', '}' or
    'else') and at top-level ';'."""
    out = []; cur = []; depth = 0
    for line in body.split('\n'):
        s = line.strip()
        if cur and depth == 0 and s and not s.startswith(('.', '}', 'else')):
            out.append('\n'.join(cur)); cur = []
        seg = ''
        for ch in line:
            if ch in '({[': depth += 1
            elif ch in ')}]': depth -= 1
            if ch == ';' and depth == 0:
                if seg.strip(): cur.append(seg.strip())
                if cur: out.append('\n'.join(cur))
                cur = []; seg = ''; continue
            seg += ch
        if seg.strip(): cur.append(seg.strip())
    if cur: out.append('\n'.join(cur))
    return [x for x in out if x]

def kind(stmt):
    s = stmt.strip()
    if re.match(r'^(let|var)\s', s): return 'skip'
    if re.match(r'^if\b', s):
        branches = []; i = 0
        while True:
            b = s.find('{', i)
            if b < 0: break
            e = close(s, b, '{', '}')
            if e < 0: return 'other'
            inner = [k for k in (kind(x) for x in statements(s[b + 1:e])) if k != 'skip']
            branches.append(bool(inner) and all(k == 'text' for k in inner))
            i = e + 1
            if not s[i:].lstrip().startswith('else'): break
        return 'text' if branches and all(branches) else 'other'
    if TEXT.match(s): return 'text'
    if s.startswith('Text(') and re.search(r'\.(hiType|mdStyle)\(', s): return 'text'
    return 'other'

for path in sys.argv[1:]:
    raw = open(path, encoding='utf-8').read(); src = clean(raw); rawlines = raw.split('\n')
    for m in STACK.finditer(src):
        p = m.end() - 1; q = close(src, p, '(', ')')
        if q < 0: continue
        sm = re.search(r'spacing:\s*([^,]+)', src[p + 1:q])
        if not sm or not NUMBER.match(sm.group(1)) or not 0 < float(sm.group(1)) < 16: continue
        k = q + 1
        while k < len(src) and src[k] in ' \t': k += 1
        if k >= len(src) or src[k] != '{': continue
        e = close(src, k, '{', '}')
        if e < 0: continue
        line = src.count('\n', 0, m.start()) + 1
        if 'lint-type:allow' in rawlines[line - 1]: continue
        kids = [x for x in (kind(s) for s in statements(src[k + 1:e])) if x != 'skip']
        if any(a == 'text' and b == 'text' for a, b in zip(kids, kids[1:])):
            print(f'{path}:{line}: spacing {sm.group(1).strip()} between two texts')
PY
)
gaps() {
  local files=() d f hit
  for d in "${DIRS[@]}"; do
    [[ -d "$d" ]] || continue
    while IFS= read -r f; do [[ "$f" =~ $EXCLUDE ]] || files+=("$f"); done < <(find "$d" -name '*.swift' | sort)
  done
  while IFS= read -r hit; do
    [[ -z "$hit" ]] && continue
    echo "lint-type: $hit  [stack gap between text roles: HiTextStack(upper, above: lower) / HiTextStack(paragraphs:) or HiFont.gap]"
    violations=$((violations + 1))
  done < <(python3 -c "$GAPS_PY" "${files[@]}")
}

if [[ "${1:-}" == "--self-test" ]]; then
  tmp=App/Sources/Home/__lint_type_selftest.swift
  cat > "$tmp" <<'SWIFT'
import SwiftUI
struct LintTypeSelfTest: View {
    var body: some View {
        Text("a").font(.custom("Geist-Regular", size: 15))
        Text("b").font(.system(size: 14))
        Text("c").font(.headline)
        Text("d").font(.sh(.sm))
        Text("e").hi(.margin)
        HiMetaText("f")
        Text("g").fontWeight(.semibold)
        Text("h").italic()
        Text("i").tracking(0.88)
        Text("j").textCase(.uppercase)
        Text("k").lineSpacing(9)
        Text(hiL("Record")).hiType(.meta)
        Text("l").font(Font(UIFont.systemFont(ofSize: 12)))
        VStack(alignment: .leading, spacing: 4) { HiText("m", .callout); HiText("n", .caption) }
    }
}
SWIFT
  out=$("$0" 2>&1); rc=$?
  rm -f "$tmp"
  need=("raw face" "raw UIKit / system font" "system text style" "retired ShSize" "retired note role" "retired Stage text" "strong flag" "no italic" "tracking belongs" "no all-caps" "line boxes" "not copy" "font built outside" "stack gap")
  missing=()
  for n in "${need[@]}"; do grep -q "__lint_type_selftest.swift.*$n" <<<"$out" || missing+=("$n"); done
  if [[ $rc -ne 0 && ${#missing[@]} -eq 0 ]]; then echo "lint-type self-test: ok (${#need[@]} planted violations were caught)"; exit 0; fi
  echo "lint-type self-test: FAILED (not caught: ${missing[*]:-none}, rc=$rc)"; echo "$out"; exit 1
fi

scan
gaps
if [[ $violations -gt 0 ]]; then echo "lint-type: $violations violation(s)"; exit 1; fi
echo "lint-type: ok"
