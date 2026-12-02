#!/usr/bin/env bash
# WP2 截图批处理：scripts/wp2-shots.sh  （先 export ANETHI_REMOTE_DIR / ANETHI_SIM 并 run-sim）
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST=/data/projs/anet-ios/artifacts/ux-v3/wp2
mkdir -p "$DEST"
shot() { # scene lang mode [args...]
  "$ROOT/scripts/shots.sh" wp2 "$@" >/dev/null 2>&1
  local tag=en; [[ "$2" == zh* ]] && tag=zh
  cp "$ROOT/artifacts/ux-v3/wp2/$1.$tag.$3.png" "$DEST/" && echo "$1.$tag.$3"
}
FX="-HiFixture typical-day"
for m in light dark; do
  for s in composer-rest typing-keep typing-ask typing-hand typing-six-lines attach-menu recording-hold recording-locked recording-live-mixed recording-live-fail; do
    shot $s en $m $FX
  done
  shot recording-chip-zh zh-Hans $m $FX
  shot recording-live-mixed zh-Hans $m $FX
  shot composer-rest zh-Hans $m $FX
  shot typing-ask zh-Hans $m $FX
  shot recording-ax3 en $m $FX -HiDynamicType ax3
  shot send-lift en $m $FX -HiPause send-lift:0.5
done
shot attach-with-items en light $FX
shot typing-slash en light $FX
