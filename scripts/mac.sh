#!/usr/bin/env bash
# Linux → Mac 开发闭环。用法：
#   scripts/mac.sh sync                 同步代码到 Mac
#   scripts/mac.sh test                 在 Mac 上跑 HiKit 包测试
#   scripts/mac.sh gen                  XcodeGen 生成工程
#   scripts/mac.sh build-sim            编译模拟器版
#   scripts/mac.sh run-sim [shot.png]   编译+装到模拟器+启动+截图回传
#   scripts/mac.sh check-device         编译真机 SDK（不签名）
#   scripts/mac.sh build-device         编译真机版（自动签名）
#   scripts/mac.sh run-device           编译+装到真机+启动
#   scripts/mac.sh log-device [secs]    抓真机上 ANet Hi 的日志
#   scripts/mac.sh sh '<cmd>'           在 Mac 工程目录执行任意命令
set -euo pipefail
HOST="${ANETHI_MAC:-mac}"
REMOTE_DIR="work/anethi"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ART="$ROOT/artifacts"
SCHEME="ANetHi"
BUNDLE="chat.anet.hi"
SIM_NAME="${ANETHI_SIM:-iPhone 18 Pro}"
DEVICE="${ANETHI_DEVICE:-00008110-000E2446362A801E}"
TEAM="JDE8LX3UR4"
mkdir -p "$ART"

remote() { ssh "$HOST" "export PATH=\$HOME/tools/xcodegen/bin:\$PATH; cd ~/$REMOTE_DIR && $*"; }

secrets() {
  # DeepSeek key 只在开发构建里注入；不进 git（.gitignore: Config/Secrets.xcconfig）。
  local f="$HOME/.config/anethi/secrets.env"
  if [[ -f "$f" ]]; then
    # shellcheck disable=SC1090
    . "$f"
    umask 077
    printf 'DEEPSEEK_API_KEY = %s\n' "${DEEPSEEK_API_KEY:-}" > "$ROOT/Config/Secrets.xcconfig"
  else
    : > "$ROOT/Config/Secrets.xcconfig"
  fi
}

sync() {
  secrets
  ssh "$HOST" "mkdir -p ~/$REMOTE_DIR"
  rsync -az --delete \
    --exclude '.git/' --exclude 'refs/' --exclude 'artifacts/' --exclude 'build/' --exclude '.build/' \
    --exclude '*.xcodeproj/' --exclude 'DerivedData/' \
    "$ROOT/" "$HOST:$REMOTE_DIR/"
}

xb() { # xcodebuild 公共参数
  echo "xcodebuild -project ANetHi.xcodeproj -scheme $SCHEME -derivedDataPath build/DD $*"
}

case "${1:-}" in
  sync) sync ;;
  test) sync; remote "cd Packages/HiKit && swift test 2>&1 | tail -40" ;;
  gen) sync; remote "xcodegen generate --quiet" ;;
  build-sim)
    sync; remote "xcodegen generate --quiet && $(xb -destination "'platform=iOS Simulator,name=$SIM_NAME'" build) 2>&1 | grep -E 'error|warning: unre|BUILD' | tail -40" ;;
  run-sim)
    shot="${2:-$ART/sim.png}"
    sync
    remote "xcodegen generate --quiet && $(xb -destination "'platform=iOS Simulator,name=$SIM_NAME'" build) 2>&1 | grep -E 'error|BUILD' | tail -30
      xcrun simctl boot '$SIM_NAME' 2>/dev/null || true
      APP=\$(ls -d build/DD/Build/Products/Debug-iphonesimulator/ANetHi.app)
      xcrun simctl install '$SIM_NAME' \"\$APP\" && xcrun simctl launch '$SIM_NAME' $BUNDLE && sleep \${ANETHI_WAIT:-3} && xcrun simctl io '$SIM_NAME' screenshot /tmp/anethi-sim.png >/dev/null"
    scp -q "$HOST:/tmp/anethi-sim.png" "$shot" && echo "screenshot: $shot" ;;
  check-device)   # 只编译真机 SDK、不签名（验证 SCK 等真机专属代码能编过）
    sync; remote "xcodegen generate --quiet && $(xb -sdk iphoneos -destination "'generic/platform=iOS'" CODE_SIGNING_ALLOWED=NO build) 2>&1 | grep -E 'error|BUILD' | tail -40" ;;
  build-device)
    sync; remote "xcodegen generate --quiet && $(xb -destination "'id=$DEVICE'" -allowProvisioningUpdates DEVELOPMENT_TEAM=$TEAM build) 2>&1 | grep -E 'error|BUILD|Signing|provision' | tail -40" ;;
  run-device)
    sync
    remote "xcodegen generate --quiet && $(xb -destination "'id=$DEVICE'" -allowProvisioningUpdates DEVELOPMENT_TEAM=$TEAM build) 2>&1 | grep -E 'error|BUILD' | tail -30
      APP=\$(ls -d build/DD/Build/Products/Debug-iphoneos/ANetHi.app)
      xcrun devicectl device install app --device $DEVICE \"\$APP\" 2>&1 | tail -3
      xcrun devicectl device process launch --device $DEVICE --terminate-existing $BUNDLE 2>&1 | tail -2" ;;
  log-device)
    secs="${2:-20}"
    remote "timeout $secs xcrun devicectl device process launch --device $DEVICE --console --terminate-existing $BUNDLE 2>&1 | tail -200" || true ;;
  sh) shift; sync; remote "$*" ;;
  *) sed -n '2,13p' "$0"; exit 1 ;;
esac
