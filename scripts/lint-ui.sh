#!/usr/bin/env bash
# UX v4 UI 规则检查（规格 12.6）。WP0 只放骨架：目前 **未强制**。WP1 拥有并实现：
#   App/Sources/{Home,Menu,Pages}/** 里禁止：RoundedRectangle( Capsule( Circle() 填充 .background(Color 原始色值 Color(red: Color(hex
#   NavigationStack NavigationView Picker( DatePicker( Toggle( .contextMenu Menu { List { .sheet( .alert( .confirmationDialog(
#   带字母的 Text("…") 字面量 Image(systemName: Color.sh.brand（ShDot / logo 之外） .underline(
#   容器只允许出现在 Sh* 内部；原生例外按文件白名单：PhotosPicker 包装、分享面板包装、权限协调器。
set -euo pipefail
echo "lint-ui: not yet enforced (WP1 implements; see docs/design/ux-v4/00-spec.md 12.6)"
