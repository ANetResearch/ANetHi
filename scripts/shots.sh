#!/usr/bin/env bash
# 用法：scripts/shots.sh <wp> <scene> [lang en|zh-Hans] [mode light|dark] [extra launch args...]
# 先 export ANETHI_REMOTE_DIR / ANETHI_SIM，并用 `scripts/mac.sh run-sim` 把 App 装到该模拟器。
# 输出：artifacts/ux-v3/<wp>/<scene>.<en|zh>.<light|dark>.png
# 流程：删除容器里的 tmp/hi-ready -> simctl launch（带 -HiScene/-HiLang/...）-> 轮询 ready 标记（DebugScenes.markReady）-> screenshot -> 回传。
# 额外的启动参数（如 -HiFixture typical-day -HiDynamicType ax3）原样追加。
set -euo pipefail
wp=$1; scene=$2; lang=${3:-en}; mode=${4:-light}; shift $(( $# < 4 ? $# : 4 )) || true
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIM="${ANETHI_SIM:-iPhone 18 Pro}"
tag=$([[ "$lang" == zh* ]] && echo zh || echo en)
out="$ROOT/artifacts/ux-v3/$wp/$scene.$tag.$mode.png"
mkdir -p "$(dirname "$out")"
TMP="/tmp/anethi-shots-$$.png"
"$ROOT/scripts/mac.sh" sh "
  xcrun simctl ui '$SIM' appearance $mode
  DATA=\$(xcrun simctl get_app_container '$SIM' chat.anet.hi data)
  rm -f \"\$DATA/tmp/hi-ready\"
  xcrun simctl launch --terminate-running-process '$SIM' chat.anet.hi -HiScene $scene -HiLang $lang -HiAppearance $mode $* >/dev/null
  for i in \$(seq 1 40); do [ -f \"\$DATA/tmp/hi-ready\" ] && break; sleep 0.5; done
  sleep 0.5
  xcrun simctl io '$SIM' screenshot $TMP >/dev/null 2>&1"
scp -q "${ANETHI_MAC:-mac}:$TMP" "$out"
echo "$out"
for chk in check-red.py check-contrast.py; do [[ -x "$ROOT/scripts/$chk" ]] && python3 "$ROOT/scripts/$chk" "$out" || true; done
