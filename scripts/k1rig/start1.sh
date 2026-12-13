#!/usr/bin/env bash
# Starts one rig hub again on its data directory (after stop1.sh), with the rig's federation key and host map.
# usage: start1.sh RUNDIR BINDIR NAME PORT [P1 P2]
set -euo pipefail
RUN=$1; BIN=$2; n=$3; p=$4; P1=${5:-18401}; P2=${6:-18402}
export ANET_RIG_FEDKEY="$(cat "$RUN/fedpub")"
export ANET_RIG_HOSTS="h1.k1.test=127.0.0.1:$P1,h2.k1.test=127.0.0.1:$P2"
nohup "$BIN/anet-hub" --addr "127.0.0.1:$p" --data "$RUN/$n" --public-url "https://$n.k1.test" >> "$RUN/$n.log" 2>&1 &
echo $! > "$RUN/$n.pid"
for _ in $(seq 1 100); do curl -sf -H 'X-ANet-Wire: 4' "http://127.0.0.1:$p/hub/identity" > /dev/null && exit 0; sleep 0.1; done
echo "hub $n did not start" >&2; exit 1
