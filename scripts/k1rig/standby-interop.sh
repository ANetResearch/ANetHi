#!/usr/bin/env bash
# The K1 standby interop run, on the machine that runs `swift test` (the Mac): two rig hubs (up.sh), phase standby-setup, h1 stopped
# by its recorded PID, phase standby-failover, h1 started again, phase standby-recover, both hubs stopped by their recorded PIDs.
# usage (from the repository root): scripts/k1rig/standby-interop.sh RUNDIR BINDIR [P1 P2]
set -uo pipefail
RUN=$1; BIN=$2; P1=${3:-18401}; P2=${4:-18402}; HERE="$(cd "$(dirname "$0")" && pwd)"
STATE="$RUN/phones"; mkdir -p "$STATE"
trap 'bash "$HERE/down.sh" "$RUN"' EXIT
bash "$HERE/up.sh" "$RUN" "$BIN" "$P1" "$P2" || exit 1
export ANET_RIG_HUB_URL=https://h1.k1.test ANETHI_INTEROP_STATE="$STATE" ANET_RUN=k1sb
export ANET_RIG_HOSTS="h1.k1.test=127.0.0.1:$P1,h2.k1.test=127.0.0.1:$P2" ANET_RIG_FEDKEY="$(cat "$RUN/fedpub")"
phase() { ANET_PHASE=$1 swift test --package-path Packages/ANetKit --filter ANetInteropTests 2>&1 | grep -E '^INTEROP|error:' ; }
out=$(phase standby-setup); echo "$out"
echo "$out" | grep -q 'INTEROP standby-setup PASS' || exit 1
export ANET_A_AID=$(echo "$out" | sed -n 's/^INTEROP-DATA a_aid=//p') ANET_H2_AID=$(echo "$out" | sed -n 's/^INTEROP-DATA h2_aid=//p')
bash "$HERE/stop1.sh" "$RUN" h1
out=$(phase standby-failover); echo "$out"
echo "$out" | grep -q 'INTEROP standby-failover PASS' || exit 1
bash "$HERE/start1.sh" "$RUN" "$BIN" h1 "$P1" "$P1" "$P2" || exit 1
out=$(phase standby-recover); echo "$out"
echo "$out" | grep -q 'INTEROP standby-recover PASS' || exit 1
echo "K1 STANDBY INTEROP PASS"
