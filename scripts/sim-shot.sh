#!/usr/bin/env bash
# 用法：scripts/sim-shot.sh <out.png> [appearance light|dark] [launch args...]
set -euo pipefail
out=$1; ap=${2:-light}; shift 2 || true
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/mac.sh" sh "xcrun simctl ui 'iPhone 18 Pro' appearance $ap; xcrun simctl launch --terminate-running-process 'iPhone 18 Pro' chat.anet.hi $* >/dev/null; sleep 3; xcrun simctl io 'iPhone 18 Pro' screenshot /tmp/x.png >/dev/null 2>&1"
scp -q mac:/tmp/x.png "$out"
