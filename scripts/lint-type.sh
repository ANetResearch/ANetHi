#!/usr/bin/env bash
# Typography v2 rules (docs/design/ux-v4/35-typography.md section 6.1). Exit 1 = violations.
#
# One scale: six roles (`HiType`: display 28, title 22, body 17, callout 15, caption 13, meta 12), two weights, two inks. Text is set
# with `HiText(...)`, `.hiType(...)`, `.hiProse(...)` or `HiFont.*`; nothing else names a face, a size, a weight, a tracking value or a
# line box. Scope: App/Sources, Shared, Extensions, Packages/HiDesign/Sources, except the token files (HiDesign/Theme/Type.swift,
# ProseType.swift, Typography.swift) and the debug galleries (App/Sources/Debug/**, IconGallery.swift, SystemSurfacesGallery.swift).
#
# Fails on:
#   raw faces and sizes     Font.custom(  .custom("  UIFont(name:  .system(size:  systemFont(ofSize  monospacedSystemFont  UIFont.preferredFont
#                           Font(UIFont  `size: <digits>` inside .font(...)
#   system text styles      .font(.largeTitle|.title|.title2|.title3|.headline|.body|.callout|.subheadline|.footnote|.caption|.caption2)
#   retired APIs            .sh(.xs|.sm13|.sm|.base|.lg|.xl…)  .shMono(  .shFont(  .hi(.  HiStageText(  HiMetaText(  HiMonoCaption(  HiStageFont
#                           ShSize  ShWeight  StageSize  hiMarginPlus
#   decoration              .fontWeight(  .bold()  .italic()  .tracking(  .kerning(  .textCase(.uppercase)  .uppercased()  .lineSpacing(
#   mono words              `meta` (Geist Mono) on localized copy: hiL( / nL( / L( / V4.xxx( followed by .hiType(.meta, or HiText(<copy>, .meta)
# Exception: `// lint-type:allow <reason>` at the end of the line (the citation marker's fixed size, word-layout measuring code).
#
# Usage: scripts/lint-type.sh             # everything
#        scripts/lint-type.sh --self-test # plants one violation per rule and checks that each fails
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DIRS=(App/Sources Shared Extensions Packages/HiDesign/Sources)
EXCLUDE='(Packages/HiDesign/Sources/HiDesign/Theme/(Type|ProseType|Typography)\.swift|App/Sources/Debug/|App/Sources/IconGallery\.swift|App/Sources/SystemSurfacesGallery\.swift)'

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
    }
}
SWIFT
  out=$("$0" 2>&1); rc=$?
  rm -f "$tmp"
  need=("raw face" "raw UIKit / system font" "system text style" "retired ShSize" "retired note role" "retired Stage text" "strong flag" "no italic" "tracking belongs" "no all-caps" "line boxes" "not copy" "font built outside")
  missing=()
  for n in "${need[@]}"; do grep -q "__lint_type_selftest.swift.*$n" <<<"$out" || missing+=("$n"); done
  if [[ $rc -ne 0 && ${#missing[@]} -eq 0 ]]; then echo "lint-type self-test: ok (${#need[@]} planted violations were caught)"; exit 0; fi
  echo "lint-type self-test: FAILED (not caught: ${missing[*]:-none}, rc=$rc)"; echo "$out"; exit 1
fi

scan
if [[ $violations -gt 0 ]]; then echo "lint-type: $violations violation(s)"; exit 1; fi
echo "lint-type: ok"
