#!/usr/bin/env bash
# Linux → Mac 开发闭环。用法：
#   scripts/mac.sh sync                 同步代码到 Mac（含 Models/，不含 .git / build / artifacts）；慢链路上 ANETHI_RSYNC_EXTRA="--exclude Models/" 跳过模型（Mac 上已有的不删）
#   scripts/mac.sh test [kit|design|anet|app]  在 Mac 上跑测试：kit = HiKit（swift test）、design = HiDesign（xcodebuild test，模拟器）、
#                                       anet = ANetKit（swift test，宿主 macOS）、app = ANetHiTests（xcodebuild test，模拟器，App 内单测）；缺省全跑
#   scripts/mac.sh interop [filter]     在 Mac 上跑 ANetInteropTests（需先 anet-rig.sh up + mac-tunnel-up；ANET_RIG_HUB_URL 缺省 http://127.0.0.1:18088）
#   scripts/mac.sh test ui              App UI 测试（ANetHiUITests，键盘/IME；需软键盘）：KB_LANG=en|zh KB_TAG=<截图目录> KB_ONLY=<Class/test>；截图在 Mac 的 /tmp/anethi-kb-shots/<tag>/
#   scripts/mac.sh gen                  XcodeGen 生成工程
#   scripts/mac.sh build-sim            编译模拟器版
#   scripts/mac.sh run-sim [shot.png]   编译+装到模拟器+启动+截图回传
#   scripts/mac.sh check-device         编译真机 SDK（不签名）
#   scripts/mac.sh build-device         编译真机版（自动签名）
#   scripts/mac.sh run-device           编译+装到真机+启动
#   scripts/mac.sh log-device [secs]    抓真机上 ANet Hi 的日志
#   scripts/mac.sh provision [--app-groups]  用 ASC API 建 App ID/描述文件；provision --distribution 建 Apple Distribution 证书与 App Store 描述文件
#   scripts/mac.sh archive              App Store 归档（Release，Apple Distribution + App Store 描述文件，不含图像密钥）→ Mac 上 build/ANetHi.xcarchive
#   scripts/mac.sh testflight           归档 → 导出并上传 App Store Connect（API Key）→ 等处理完，加入内部测试组（asc_provision.py --testflight）
#   scripts/mac.sh shot-device [png]    真机截屏回传
#   scripts/mac.sh selftest [secs]      真机自检（记忆库/App Group/LLM/中文转写/OCR/SCK…）
#   scripts/mac.sh sim-ensure           确保 $ANETHI_SIM 模拟器存在并启动（并行开发各用各的模拟器）
#   scripts/mac.sh sh '<cmd>'           在 Mac 工程目录执行任意命令
# 并行开发：ANETHI_REMOTE_DIR=work/anethi-wp3 ANETHI_SIM="ANetHi WP3" scripts/mac.sh …（真机只允许一个人用）
set -euo pipefail
HOST="${ANETHI_MAC:-mac}"
REMOTE_DIR="${ANETHI_REMOTE_DIR:-work/anethi}"   # 并行开发时每个工作树用自己的远程目录
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ART="$ROOT/artifacts"
SCHEME="ANetHi"
BUNDLE="chat.anet.hi"
SIM_NAME="${ANETHI_SIM:-iPhone 18 Pro}"
SIMTMP="/tmp/anethi-sim-${SIM_NAME// /_}.png"
DEVICE="${ANETHI_DEVICE:-00008110-000E2446362A801E}"
TEAM="JDE8LX3UR4"
ASC_KEY="${ASC_KEY_ID:-L53J28JTMM}"                          # App Store Connect API key (file under ~/.appstoreconnect/private_keys/ on the Mac; never printed)
ASC_ISSUER="${ASC_ISSUER_ID:-725651f6-9ffd-48c9-97a1-94aba408ede6}"
mkdir -p "$ART"

remote() { ssh "$HOST" "export PATH=\$HOME/tools/xcodegen/bin:\$PATH; cd ~/$REMOTE_DIR && $*"; }

# Jev 意图模型（Models/HiIntent，gitignored，scripts/fetch-models.sh 取）：Mac 上存在时让 HiKit 的 Core ML 金样本测试找到它；没有则相关测试跳过。
intent_env() {
  echo "export HI_INTENT_MODEL_DIR=; if [ -f \$HOME/$REMOTE_DIR/Models/HiIntent/jev.json ]; then export HI_INTENT_MODEL_DIR=\$HOME/$REMOTE_DIR/Models/HiIntent; fi"
}

secrets() {
  # DeepSeek key 与图像服务（Gravitex，文档 31 §3.5）只在开发构建里注入；不进 git（.gitignore: Config/Secrets.xcconfig），从不打印。
  # ANETHI_NO_IMAGE_KEY=1（归档用）不写 GRAVITEX_API_KEY：project.yml 的归档闸门要求包里的图像密钥为空。
  # xcconfig 把 "//" 当注释：URL 里的 "//" 写成 "/$()/"。
  local f="$HOME/.config/anethi/secrets.env"
  if [[ -f "$f" ]]; then
    # shellcheck disable=SC1090
    . "$f"
    umask 077
    {
      printf 'DEEPSEEK_API_KEY = %s\n' "${DEEPSEEK_API_KEY:-}"
      if [[ "${ANETHI_NO_IMAGE_KEY:-0}" != 1 ]]; then printf 'GRAVITEX_API_KEY = %s\n' "${GRAVITEX_API_KEY:-}"; fi
      local url="${GRAVITEX_URL:-}"
      printf 'GRAVITEX_URL = %s\n' "${url//\/\//\/\$()\/}"
      printf 'GRAVITEX_IMAGE_MODEL = %s\n' "${GRAVITEX_IMAGE_MODEL:-}"
      printf 'GRAVITEX_SEARCH_MODEL = %s\n' "${GRAVITEX_SEARCH_MODEL:-}"
    } > "$ROOT/Config/Secrets.xcconfig"
  else
    : > "$ROOT/Config/Secrets.xcconfig"
  fi
}

sync() {
  secrets
  ssh "$HOST" "mkdir -p ~/$REMOTE_DIR"
  rsync -az --delete \
    --exclude '.git/' --exclude 'refs/' --exclude 'artifacts/' --exclude 'build/' --exclude '.build/' \
    --exclude '*.xcodeproj/' --exclude 'DerivedData/' --exclude '.claude/' --exclude '*.whl' ${ANETHI_RSYNC_EXTRA:-} \
    "$ROOT/" "$HOST:$REMOTE_DIR/"
}

# 真机签名：App Store Connect API Key（自动注册设备/生成描述文件）+ 独立钥匙串（避开 SSH 下锁住的登录钥匙串）。
SIGN_PRE='KC=$HOME/Library/Keychains/anethi-signing.keychain-db; security unlock-keychain -p "$(cat ~/.config/anethi/keychain-pass)" $KC; security default-keychain -d user -s $KC; trap "security default-keychain -d user -s $HOME/Library/Keychains/login.keychain-db" EXIT;'
# 描述文件由 scripts/asc_provision.py 用 ASC API 生成（新设备/新能力后重跑：scripts/mac.sh provision）。
# 若 App Group 不可用（新团队/新环境），设 ANETHI_NO_APPGROUP=1 去掉 entitlements。
ASC_AUTH="OTHER_CODE_SIGN_FLAGS=--keychain=\$HOME/Library/Keychains/anethi-signing.keychain-db"
GEN="xcodegen generate --quiet"
if [[ "${ANETHI_NO_APPGROUP:-0}" == 1 ]]; then
  GEN="$GEN && for f in App/ANetHi.entitlements Extensions/Share/HiShare.entitlements Extensions/Widgets/HiWidgets.entitlements Extensions/Notify/ANetHiNotify.entitlements; do printf '<?xml version=\"1.0\" encoding=\"UTF-8\"?><!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\"><plist version=\"1.0\"><dict/></plist>' > \$f; done"
fi

xb() { # xcodebuild 公共参数
  echo "xcodebuild -project ANetHi.xcodeproj -scheme $SCHEME -derivedDataPath build/DD $*"
}

case "${1:-}" in
  sync) sync ;;
  test)   # kit / design / anet / local / app；缺省全跑。每段结尾打印 `RESULT <mode> PASS|FAIL`，退出码也反映失败。
    sync
    mode="${2:-all}"; rc=0
    if [[ "$mode" == ui ]]; then
      remote "xcodegen generate --quiet && TEST_RUNNER_KB_LANG='${KB_LANG:-en}' TEST_RUNNER_KB_TAG='${KB_TAG:-after}' TEST_RUNNER_HI_LIVE='${HI_LIVE:-0}' xcodebuild test -project ANetHi.xcodeproj -scheme $SCHEME -only-testing:ANetHiUITests${KB_ONLY:+/$KB_ONLY} -destination 'platform=iOS Simulator,name=$SIM_NAME' -derivedDataPath build/DDui 2>&1 | grep -E 'Test Case .* (passed|failed)|error:|\\*\\* TEST|failed|XCTAssert' | tail -80"
      exit 0
    fi
    if [[ "$mode" == all || "$mode" == kit ]]; then
      remote "set -o pipefail; $(intent_env); cd Packages/HiKit && swift test 2>&1 | tail -40" && echo "RESULT kit PASS" || { echo "RESULT kit FAIL"; rc=1; }
    fi
    if [[ "$mode" == all || "$mode" == design ]]; then
      remote "cd Packages/HiDesign && xcodebuild test -scheme HiDesign -destination 'platform=iOS Simulator,name=$SIM_NAME' -derivedDataPath ../../build/DDpkg 2>&1 | grep -E 'Test run with|error:|\\*\\* TEST|failed|passed after' | tail -60"
    fi
    if [[ "$mode" == all || "$mode" == anet ]]; then
      # ANetKit：swift test 在 Mac 宿主上（platforms 含 macOS 26）。KeychainKeystore 的测试在 ANetHiTests（app 模式）。
      remote "set -o pipefail; cd Packages/ANetKit && swift test 2>&1 | tail -40" && echo "RESULT anet PASS" || { echo "RESULT anet FAIL"; rc=1; }
    fi
    if [[ "$mode" == all || "$mode" == local ]]; then
      # ANetLocalClient (vendored; ANet Local pairing): XCTest on the Mac host. The live test skips without ANETLOCAL_LIVE_URI.
      remote "set -o pipefail; cd Packages/ANetLocalClient && swift test 2>&1 | grep -E 'error:|Executed|failed' | tail -20" && echo "RESULT local PASS" || { echo "RESULT local FAIL"; rc=1; }
    fi
    if [[ "$mode" == all || "$mode" == app ]]; then
      # ANetHiTests：App 内单测（xcodebuild test，模拟器）。先确保模拟器存在。
      ssh "$HOST" "xcrun simctl list devices | grep -q \"$SIM_NAME (\" || xcrun simctl create \"$SIM_NAME\" \"${ANETHI_SIM_TYPE:-iPhone 18 Pro}\" >/dev/null; xcrun simctl boot \"$SIM_NAME\" 2>/dev/null; true"
      remote "xcodegen generate --quiet && mkdir -p build && $(xb -destination "'platform=iOS Simulator,name=$SIM_NAME'" -only-testing:ANetHiTests test) > build/app-test.log 2>&1; grep -E 'Test run with|Test case .* (passed|failed)|error:|\\*\\* TEST|passed after|failed after' build/app-test.log | tail -60; grep -q 'TEST SUCCEEDED' build/app-test.log" && echo "RESULT app PASS" || { echo "RESULT app FAIL"; rc=1; }
    fi
    case "$mode" in all|kit|design|anet|app|ui) ;; *) echo "usage: mac.sh test [kit|design|anet|app|ui]"; exit 2 ;; esac
    exit $rc ;;
  interop)   # ANetInteropTests 在 Mac 上跑，目标是 anet-rig.sh mac-tunnel-up 转进来的 127.0.0.1:$HUB_PORT；无 ANET_RIG_HUB_URL 时这些测试会被跳过。
    sync
    remote "export ANET_RIG_HUB_URL=${ANET_RIG_HUB_URL:-http://127.0.0.1:18088} ANETHI_INTEROP_STATE=${ANETHI_INTEROP_STATE:-/tmp/anethi-interop} ${ANET_FAULTS:+ANET_FAULTS=$ANET_FAULTS}; mkdir -p \$ANETHI_INTEROP_STATE; cd Packages/ANetKit && swift test --filter ${2:-ANetInteropTests} 2>&1 | tail -60" ;;
  gen) sync; remote "xcodegen generate --quiet" ;;
  build-sim)
    sync; remote "xcodegen generate --quiet && $(xb -destination "'platform=iOS Simulator,name=$SIM_NAME'" build) 2>&1 | grep -E 'error|warning: unre|BUILD' | tail -40" ;;
  run-sim)
    shot="${2:-$ART/sim.png}"
    sync
    remote "xcodegen generate --quiet && $(xb -destination "'platform=iOS Simulator,name=$SIM_NAME'" build) 2>&1 | grep -E 'error|BUILD' | tail -30
      xcrun simctl boot '$SIM_NAME' 2>/dev/null || true
      APP=\$(ls -d build/DD/Build/Products/Debug-iphonesimulator/ANetHi.app)
      xcrun simctl install '$SIM_NAME' \"\$APP\" && xcrun simctl launch '$SIM_NAME' $BUNDLE && sleep \${ANETHI_WAIT:-3} && xcrun simctl io '$SIM_NAME' screenshot $SIMTMP >/dev/null"
    scp -q "$HOST:$SIMTMP" "$shot" && echo "screenshot: $shot" ;;
  check-device)   # 只编译真机 SDK、不签名（验证 SCK 等真机专属代码能编过）
    sync; remote "xcodegen generate --quiet && $(xb -sdk iphoneos -destination "'generic/platform=iOS'" CODE_SIGNING_ALLOWED=NO build) 2>&1 | grep -E 'error|BUILD' | tail -40" ;;
  build-device)
    sync; remote "$SIGN_PRE $GEN && $(xb -destination "'id=$DEVICE'" $ASC_AUTH DEVELOPMENT_TEAM=$TEAM build) 2>&1 | grep -E 'error|BUILD|Signing|provision|warning: .*(sign|profile)' | tail -40" ;;
  run-device)
    sync
    remote "$SIGN_PRE $GEN && $(xb -destination "'id=$DEVICE'" $ASC_AUTH DEVELOPMENT_TEAM=$TEAM build) 2>&1 | grep -E 'error|BUILD' | tail -30
      APP=\$(ls -d build/DD/Build/Products/Debug-iphoneos/ANetHi.app)
      xcrun devicectl device install app --device $DEVICE \"\$APP\" 2>&1 | tail -3
      xcrun devicectl device process launch --device $DEVICE --terminate-existing $BUNDLE 2>&1 | tail -2" ;;
  log-device)
    secs="${2:-20}"
    remote "timeout $secs xcrun devicectl device process launch --device $DEVICE --console --terminate-existing $BUNDLE 2>&1 | tail -200" || true ;;
  provision) sync; remote "python3 scripts/asc_provision.py ${2:-}" ;;
  archive)   # App Store 归档：Release 配置的签名是 Apple Distribution + "ANetHi AppStore <bundle id>"（provision --distribution）；ANETHI_NO_IMAGE_KEY=1 过归档闸门
    ANETHI_NO_IMAGE_KEY=1 sync
    remote "$SIGN_PRE $GEN && mkdir -p build && rm -rf build/ANetHi.xcarchive && $(xb -configuration Release -destination "'generic/platform=iOS'" -archivePath build/ANetHi.xcarchive $ASC_AUTH archive) > build/archive.log 2>&1; grep -E 'error:|image key gate|\*\* ARCHIVE' build/archive.log | tail -30; grep -q 'ARCHIVE SUCCEEDED' build/archive.log" ;;
  testflight)   # 归档 → 用 Config/ExportOptions-AppStore.plist 导出并上传（destination upload，API Key 认证）→ 等 App Store Connect 处理完，加入内部测试组
    "$0" archive
    remote "$SIGN_PRE rm -rf build/export && xcodebuild -exportArchive -archivePath build/ANetHi.xcarchive -exportPath build/export -exportOptionsPlist Config/ExportOptions-AppStore.plist -authenticationKeyPath \$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY.p8 -authenticationKeyID $ASC_KEY -authenticationKeyIssuerID $ASC_ISSUER > build/export.log 2>&1; grep -E 'error|EXPORT|[Uu]pload' build/export.log | tail -30; grep -q 'EXPORT SUCCEEDED' build/export.log"
    remote "python3 scripts/asc_provision.py --testflight" ;;
  shot-device)   # 真机截屏回传
    shot="${2:-$ART/device.png}"
    remote "xcrun devicectl device capture screenshot --device $DEVICE --destination /tmp/anethi-dev.png >/dev/null 2>&1 || xcrun devicectl device screenshot --device $DEVICE /tmp/anethi-dev.png"
    scp -q "$HOST:/tmp/anethi-dev.png" "$shot" && echo "screenshot: $shot" ;;
  selftest)   # 真机自检：推送测试素材 → 带 --selftest 启动 → 读控制台
    remote "mkdir -p /tmp/st && cd /tmp/st && { [ -f selftest-zh.m4a ] || { say -v Tingting -o zh.aiff '明天下午三点和 AutoDL 讨论抢占式推理的 KV Cache 共享方案，然后让办公室的 Agent 把代码拉下来测一下。' && afconvert -f m4af -d aac zh.aiff selftest-zh.m4a; }; }
      for f in selftest-zh.m4a selftest-ocr.png; do [ -f \$f ] && xcrun devicectl device copy to --device $DEVICE --domain-type appDataContainer --domain-identifier $BUNDLE --source \$f --destination Documents/\$f >/dev/null 2>&1; done
      timeout ${2:-120} xcrun devicectl device process launch --device $DEVICE --console --terminate-existing $BUNDLE --selftest 2>&1 | grep -E 'SELFTEST' " || true ;;
  bench)   # 真机 Core ML 基准：编译 ~/work/anethi-coreml 下的变体 → 拷入 App Documents/bench → 带 --bench 启动
    remote "mkdir -p /tmp/bench && cd ~/work/anethi-coreml && for v in ${2:-pruned_128-256-512_int8 pruned_128-256-512_int4b32}; do [ -d /tmp/bench/\$v.mlmodelc ] || xcrun coremlcompiler compile \$v.mlpackage /tmp/bench >/dev/null; done
      xcrun devicectl device copy to --device $DEVICE --domain-type appDataContainer --domain-identifier $BUNDLE --source /tmp/bench --destination Documents/bench 2>&1 | tail -1
      timeout ${3:-900} xcrun devicectl device process launch --device $DEVICE --console --terminate-existing $BUNDLE --bench ${ANETHI_BENCH_ARGS:-} 2>&1 | grep --line-buffered -E 'BENCH'" || true ;;
  push-model)   # 把隐私模型（pruned_int8，编译后）+ 分词器拷进 App 的 Library/Application Support/PrivacyModel
    remote "mkdir -p /tmp/pm && cd ~/work/anethi-coreml && { [ -d /tmp/pm/privacy-fin.mlmodelc ] || { xcrun coremlcompiler compile pruned_128-256-512_int8.mlpackage /tmp/pm >/dev/null && mv /tmp/pm/pruned_128-256-512_int8.mlmodelc /tmp/pm/privacy-fin.mlmodelc; }; }
      cp tokexport/xlmr-tok.bin /tmp/pm/
      xcrun devicectl device copy to --device $DEVICE --domain-type appDataContainer --domain-identifier $BUNDLE --source /tmp/pm --destination 'Library/Application Support/PrivacyModel' 2>&1 | tail -1" ;;
  sim-ensure)
    ssh "$HOST" "xcrun simctl list devices | grep -q \"$SIM_NAME (\" || xcrun simctl create \"$SIM_NAME\" \"${ANETHI_SIM_TYPE:-iPhone 18 Pro}\" >/dev/null; xcrun simctl boot \"$SIM_NAME\" 2>/dev/null; xcrun simctl list devices | grep \"$SIM_NAME (\"" ;;
  sh) shift; sync; remote "$*" ;;
  *) sed -n '2,22p' "$0"; exit 1 ;;
esac
