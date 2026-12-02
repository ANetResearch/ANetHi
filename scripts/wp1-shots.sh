#!/usr/bin/env bash
# UX v3 WP1：批量截图（一次 ssh 跑完整个矩阵，再 scp 回来）。
# 用法：scripts/wp1-shots.sh <lang:en|zh-Hans> <mode:light|dark> <scene>... [-- 额外启动参数]
# 例：   scripts/wp1-shots.sh en light typical ask-done -- -HiDynamicType ax3
# 需要先 `scripts/mac.sh run-sim` 装好 App，且 export ANETHI_REMOTE_DIR / ANETHI_SIM。输出到 artifacts/ux-v3/wp1/<scene>.<en|zh>.<mode>.png
set -euo pipefail
lang=$1; mode=$2; shift 2
scenes=(); extra=()
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "--" ]]; then shift; extra=("$@"); break; fi
  scenes+=("$1"); shift
done
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIM="${ANETHI_SIM:-iPhone 18 Pro}"
tag=$([[ "$lang" == zh* ]] && echo zh || echo en)
OUT="${WP1_OUT:-/data/projs/anet-ios/artifacts/ux-v3/wp1}"
mkdir -p "$OUT"
suffix="${WP1_SUFFIX:-}"
REMOTE_TMP="/tmp/wp1shots-$$"
cmd="mkdir -p $REMOTE_TMP; xcrun simctl ui '$SIM' appearance $mode; DATA=\$(xcrun simctl get_app_container '$SIM' chat.anet.hi data);"
for s in "${scenes[@]}"; do
  cmd+=" rm -f \"\$DATA/tmp/hi-ready\"; xcrun simctl launch --terminate-running-process '$SIM' chat.anet.hi -HiFixture $s -HiScene $s -HiLang $lang -HiAppearance $mode ${extra[*]:-} >/dev/null;"
  cmd+=" for i in \$(seq 1 40); do [ -f \"\$DATA/tmp/hi-ready\" ] && break; sleep 0.5; done; sleep 0.8; xcrun simctl io '$SIM' screenshot $REMOTE_TMP/$s.$tag.$mode$suffix.png >/dev/null 2>&1;"
done
"$ROOT/scripts/mac.sh" sh "$cmd"
scp -q "${ANETHI_MAC:-mac}:$REMOTE_TMP/*.png" "$OUT/"
"$ROOT/scripts/mac.sh" sh "rm -rf $REMOTE_TMP" || true
for s in "${scenes[@]}"; do echo "$OUT/$s.$tag.$mode$suffix.png"; done
