#!/usr/bin/env bash
# 用法：scripts/shots.sh <wp> <scene> [lang en|zh-Hans] [mode light|dark] [extra launch args...]
# 先 export ANETHI_REMOTE_DIR / ANETHI_SIM，并用 `scripts/mac.sh run-sim` 把 App 装到该模拟器。
# 输出：artifacts/ux-v4/<wp>/<scene>.<en|zh>.<light|dark>.png（UX v4；`ANETHI_ART=ux-v3` 改回 v3 目录；`ANETHI_SHOT_TAG=x` 给文件名加 `.x` 区分同场景的不同夹具/参数）
# v4 根是 DEBUG 默认；要截 v3 根（及 v3 场景/夹具）追加 `-HiV4 0`。
# 例：scripts/shots.sh wp0 stub-root en light -HiFixture empty
#     ANETHI_SHOT_TAG=open scripts/shots.sh wp0 stub-root en dark -HiFixture empty -HiMenu open
#     scripts/shots.sh wp0 typical en light -HiV4 0 -HiScene ...   （v3）
# 可用的 v4 启动参数见 App/Sources/Debug/DebugScenes.swift 头注释与 docs/design/ux-v4/20-contract.md。
# 流程：删除容器里的 tmp/hi-ready -> simctl launch（带 -HiScene/-HiLang/...）-> 轮询 ready 标记（DebugScenes.markReady）-> screenshot -> 回传。
# 额外的启动参数（如 -HiFixture typical-day -HiDynamicType ax3）原样追加。
set -euo pipefail
wp=$1; scene=$2; lang=${3:-en}; mode=${4:-light}; shift $(( $# < 4 ? $# : 4 )) || true
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIM="${ANETHI_SIM:-iPhone 18 Pro}"
tag=$([[ "$lang" == zh* ]] && echo zh || echo en)
ART_SUB="${ANETHI_ART:-ux-v4}"
name="$scene${ANETHI_SHOT_TAG:+.$ANETHI_SHOT_TAG}"
out="$ROOT/artifacts/$ART_SUB/$wp/$name.$tag.$mode.png"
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
