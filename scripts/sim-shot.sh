#!/usr/bin/env bash
# 用法：scripts/sim-shot.sh <out.png> [appearance light|dark] [launch args...]
# 模拟器名取 $ANETHI_SIM（默认 iPhone 18 Pro）；并行开发时各用各的模拟器。
set -euo pipefail
out=$1; ap=${2:-light}; shift 2 || true
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIM="${ANETHI_SIM:-iPhone 18 Pro}"
TMP="/tmp/anethi-shot-$$.png"
"$ROOT/scripts/mac.sh" sh "xcrun simctl ui '$SIM' appearance $ap; xcrun simctl launch --terminate-running-process '$SIM' chat.anet.hi $* >/dev/null; sleep 3; xcrun simctl io '$SIM' screenshot $TMP >/dev/null 2>&1"
scp -q "${ANETHI_MAC:-mac}:$TMP" "$out"
