#!/usr/bin/env bash
# UX v4 UI 规则检查（规格 12.6，WP1 实现）。退出码 1 = 有违规。
#
# 范围 A  App/Sources/{Home,Menu,Pages}/**   —— 产品 UI：只许用 Sh*（容器只在 Sh* 内部出现）
#   禁止：RoundedRectangle( Capsule( Circle()  .background(Color  Color(red: Color(hex  原始色值(#RRGGBB / UIColor( / Color.red…)
#         NavigationStack NavigationView  Picker( DatePicker( Toggle(  .contextMenu  Menu {  List {  .sheet(  .alert(  .confirmationDialog(
#         带字母的 Text("…") 字面量（文案必须来自 String Catalog）  Image(systemName:  .underline(  Color.sh.brand（ShDot / logo 之外）
# 范围 B  Packages/HiDesign/Sources/HiDesign/{Components,Charts,Motion}/**
#   禁止：Image(systemName:  原始色值  Color.sh.brand（只允许 ShDot.swift）  emoji（交给 lint-copy.sh）
#
# 范围 C  全部 App/Sources + HiDesign：FocusState 绑定不得进入 UIViewRepresentable（IME，规格 10.1 项 7）
#
# 范围 D  全部 App/Sources + HiDesign（Motion/ 除外）：不许字面动画曲线（withAnimation(.linear / .animation(.easeOut ...）与旧 `Motion.smoothOut` 令牌，一律 `Motion.td.*`（规格 10.2 P1）
# 范围 A 另加：非按钮视图上不许 `onTapGesture`（用 Button / ShButton；规格 10.2 P1「假控件」）
#
# 例外：该行末尾写 `// lint-ui:allow <原因>`；或整文件列入下面的 ALLOW_FILES（文档化的原生例外：PhotosPicker 包装、分享面板包装、权限协调器、logo）。
#
# 用法：scripts/lint-ui.sh            # 全部
#       scripts/lint-ui.sh --self-test  # 向临时文件写违规确认规则会失败
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

ALLOW_FILES=(
  "App/Sources/Pages/PhotosPickerWrapper.swift"
  "App/Sources/Pages/ShareSheetWrapper.swift"
  "App/Sources/Home/PermissionCoordinator.swift"
  "App/Sources/Menu/LogoMark.swift"
  "App/Sources/Home/LogoMark.swift"
)

A_DIRS=(App/Sources/Home App/Sources/Menu App/Sources/ANet App/Sources/Pages App/Sources/Cards App/Sources/Documents App/Sources/Tasks)      # ANet, Tasks: ia-spec 7.3
B_DIRS=(Packages/HiDesign/Sources/HiDesign/Components Packages/HiDesign/Sources/HiDesign/Charts Packages/HiDesign/Sources/HiDesign/Motion)

A_RULES=(
  'RoundedRectangle\(~~容器只允许出现在 Sh* 内部（RoundedRectangle）'
  'Capsule\(~~容器只允许出现在 Sh* 内部（Capsule）'
  'Circle\(\)~~圆形只允许出现在 ShDot / ShAvatar / Sh* 内部'
  '\.background\(Color[^.]|\.background\(Color\(~~原始 Color 背景（用 Color.sh.* 令牌）'
  'Color\(red:~~原始色值 Color(red:'
  'Color\(hex~~原始色值 Color(hex'
  'UIColor\(~~原始 UIColor'
  '#[0-9A-Fa-f]{6}\b~~十六进制色值'
  'Color\.(red|blue|green|orange|yellow|pink|purple|gray|black|white)\b~~系统色（用 Color.sh.* 令牌）'
  'NavigationStack~~没有导航栈（规格 7.4）'
  'NavigationView~~没有导航视图（规格 7.4）'
  '[^A-Za-z]Picker\(~~原生 Picker（用 ShToggleGroup / ShTabs）'
  'DatePicker\(~~原生 DatePicker（用 ShCalendar）'
  '[^A-Za-z.]Toggle\(~~原生 Toggle（用 ShSwitchStyle）'
  '\.contextMenu~~原生 contextMenu（用 ShDropdownMenu）'
  '[^A-Za-z.]Menu \{~~原生 Menu（用 ShDropdownMenu）'
  '[^A-Za-z.]List \{~~原生 List（用 ShItemGroup）'
  '\.sheet\(~~原生 sheet（用 ShDrawer）'
  '\.alert\(~~原生 alert（用 ShAlertDialog）'
  '\.confirmationDialog\(~~原生 confirmationDialog（用 ShAlertDialog / ShDropdownMenu）'
  '\.underline\(~~没有下划线（A6）'
  'Image\(systemName:~~禁止 SF Symbols（用 Icon / MorphIcon）'
  'Color\.sh\.brand~~红色只属于 ShDot / logo（A10）'
  'Text\("[^"]*[A-Za-z]~~文案必须来自 String Catalog（V4.home/menu/pages）'
  'onTapGesture~~假控件：用 Button / ShButton（点击热区 44 pt、无障碍按钮特征）'
)
B_RULES=(
  'Image\(systemName:~~禁止 SF Symbols（用 Icon / MorphIcon）'
  'Color\(red:~~原始色值'
  '#[0-9A-Fa-f]{6}\b~~十六进制色值（令牌写在 Theme/Tokens.swift 与 HiChartTokens）'
)

allowed_file() { local f=$1; for a in "${ALLOW_FILES[@]}"; do [[ "$f" == "$a" ]] && return 0; done; return 1; }

violations=0
scan() { # $1 = rules array name, rest = dirs
  local -n rules=$1; shift
  local d f
  for d in "$@"; do
    [[ -d "$d" ]] || continue
    while IFS= read -r f; do
      allowed_file "$f" && continue
      for r in "${rules[@]}"; do
        local pat="${r%%~~*}" why="${r#*~~}"
        # 去掉整行注释；跳过带 lint-ui:allow 的行
        while IFS= read -r hit; do
          [[ -z "$hit" ]] && continue
          echo "lint-ui: $f:$hit  [$why]"; violations=$((violations + 1))
        done < <(grep -nE "$pat" "$f" | grep -v 'lint-ui:allow' | grep -vE '^[0-9]+:[[:space:]]*(//|///|\*)' )
      done
    done < <(find "$d" -name '*.swift' | sort)
  done
}

# Color.sh.brand 在 HiDesign 里只许 ShDot.swift（以及 Tokens / 令牌文件本身）
brand_in_hidesign() {
  local f
  while IFS= read -r f; do
    case "$f" in */ShDot.swift) continue ;; esac
    grep -nE 'Color\.sh\.brand|\.brand\b' "$f" | grep -v 'lint-ui:allow' | grep -vE '^[0-9]+:[[:space:]]*(//|///)' | while IFS= read -r hit; do
      echo "lint-ui: $f:$hit  [红色只属于 ShDot / logo（A10）]"
    done
  done < <(find Packages/HiDesign/Sources/HiDesign/Components Packages/HiDesign/Sources/HiDesign/Charts -name '*.swift' | sort)
}

# FocusState 绑定不许传给 UIViewRepresentable（规格 10.1 项 7）：UITextView 不是 SwiftUI 焦点目标，绑定永远是 false，
# 下一次更新就会 resign（中文输入被打断）。两条：1) UIViewRepresentable 所在文件里出现 FocusState；
# 2) 把 `@FocusState` 声明的名字以 `focus: $name` 传给 ShTextarea / ShTextView / 任何 *Representable 构造器。
focus_into_representable() {
  local f names n
  while IFS= read -r f; do
    if grep -qE ':[[:space:]]*UIViewRepresentable|:[[:space:]]*UIViewControllerRepresentable' "$f"; then
      grep -nE 'FocusState' "$f" | grep -v 'lint-ui:allow' | grep -vE '^[0-9]+:[[:space:]]*(//|///)' | while IFS= read -r hit; do
        echo "lint-ui: $f:$hit  [FocusState 不许进入 UIViewRepresentable]"
      done
    fi
  done < <(find App/Sources Packages/HiDesign/Sources -name '*.swift' | sort)
  while IFS= read -r f; do
    names=$(grep -hoE '@FocusState[[:space:]]+(private[[:space:]]+)?var[[:space:]]+[A-Za-z0-9_]+' "$f" | awk '{print $NF}' | sort -u)
    for n in $names; do
      grep -nE "(ShTextarea|ShTextView|Representable)\(.*(focus|isFocused)[A-Za-z]*:[[:space:]]*[$]${n}\b" "$f" | grep -v 'lint-ui:allow' | while IFS= read -r hit; do
        echo "lint-ui: $f:$hit  [FocusState 绑定 $n 传给 UIViewRepresentable]"
      done
    done
  done < <(find App/Sources Packages/HiDesign/Sources -name '*.swift' | sort)
}

# 范围 D：字面动画曲线与旧动效令牌
motion_curves() {
  local f
  while IFS= read -r f; do
    case "$f" in */Motion/*) continue ;; esac
    grep -nE '(withAnimation|\.animation|\.motion|Motion\.animate)(\(|\(.*[ (])\.(linear|easeIn|easeOut|easeInOut|spring|interactiveSpring|bouncy|snappy|smooth)([^A-Za-z]|$)|Motion\.(smoothOut|smooth|snappy|bouncy|bounce|lift|fast|base|medium|slow|slower)([^A-Za-z]|$)' "$f" \
      | grep -v 'lint-ui:allow' | grep -vE '^[0-9]+:[[:space:]]*(//|///)' | while IFS= read -r hit; do
      echo "lint-ui: $f:$hit  [动效只用 Motion.td.*，不写字面曲线]"
    done
  done < <(find App/Sources Packages/HiDesign/Sources -name '*.swift' | sort)
}

if [[ "${1:-}" == "--self-test" ]]; then
  tmp=App/Sources/Home/__lint_selftest.swift
  mkdir -p App/Sources/Home
  printf 'import SwiftUI\nstruct X: View { var body: some View { RoundedRectangle(cornerRadius: 4); Text("Hello") ; Image(systemName: "star") } }\nstruct R: UIViewRepresentable { @FocusState var f: Bool }\nstruct T: View { var body: some View { Color.clear.onTapGesture {}.animation(.easeOut(duration: 0.2), value: 1) } }\n' > "$tmp"
  out=$("$0" 2>&1); rc=$?
  rm -f "$tmp"
  if [[ $rc -ne 0 ]] && grep -q "RoundedRectangle" <<<"$out" && grep -q "SF Symbols" <<<"$out" && grep -q "FocusState 不许进入" <<<"$out" && grep -q "假控件" <<<"$out" && grep -q "不写字面曲线" <<<"$out"; then echo "lint-ui self-test: ok (planted violations were caught)"; exit 0; fi
  echo "lint-ui self-test: FAILED"; echo "$out"; exit 1
fi

scan A_RULES "${A_DIRS[@]}"
scan B_RULES "${B_DIRS[@]}"
fo=$(focus_into_representable); if [[ -n "$fo" ]]; then echo "$fo"; violations=$((violations + $(echo "$fo" | wc -l))); fi
mc=$(motion_curves); if [[ -n "$mc" ]]; then echo "$mc"; violations=$((violations + $(echo "$mc" | wc -l))); fi
b=$(brand_in_hidesign); if [[ -n "$b" ]]; then echo "$b"; violations=$((violations + $(echo "$b" | wc -l))); fi

if [[ $violations -gt 0 ]]; then echo "lint-ui: $violations violation(s)"; exit 1; fi
echo "lint-ui: ok"
