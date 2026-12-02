#!/usr/bin/env bash
# UX v3 §1.4 容器白名单：Conversation/** 与 App/Sources/{Thread,Composer,Strip}/** 里，
# .background( / RoundedRectangle / .clipShape( / Capsule( / Circle() 只允许出现在 FramedThumb.swift、MicButton.swift、WaitingLine.swift。
# 纸色请用 `.conversationPaper()`。系统 sheet / 上下文菜单 / 原生日期选择器不受限。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
dirs=(Packages/HiDesign/Sources/HiDesign/Conversation App/Sources/Thread App/Sources/Composer App/Sources/Strip)
pat='\.background\(|RoundedRectangle|\.clipShape\(|Capsule\(|Circle\(\)'
bad=$(grep -rnE "$pat" "${dirs[@]}" --include='*.swift' 2>/dev/null | grep -vE '/(FramedThumb|MicButton|WaitingLine)\.swift:' | grep -vE '^[^:]+:[0-9]+:\s*//' | grep -vE '///' || true)
if [[ -n "$bad" ]]; then echo "lint-containers: FAIL"; echo "$bad"; exit 1; fi
echo "lint-containers: ok"
