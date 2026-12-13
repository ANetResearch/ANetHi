#!/usr/bin/env bash
# Two local hubs built with -tags k1rig, federated by a test roster.
# usage: up.sh RUNDIR BINDIR [P1 P2]   (prints the federation public key; PIDs in RUNDIR/h?.pid)
# Stop with down.sh RUNDIR (by the recorded PIDs only).
set -euo pipefail
RUN=$1; BIN=$2; P1=${3:-18401}; P2=${4:-18402}
mkdir -p "$RUN/keys"; chmod 700 "$RUN" "$RUN/keys"
HUB="$BIN/anet-hub"
[ -f "$RUN/keys/fed.key" ] || "$HUB" roster keygen --out "$RUN/keys/fed.key" > "$RUN/keygen.txt"
FEDPUB=$(sed -n 's/.*Public key: \([A-Za-z0-9_-]*\);.*/\1/p' "$RUN/keygen.txt")
export ANET_RIG_FEDKEY="$FEDPUB"
export ANET_RIG_HOSTS="h1.k1.test=127.0.0.1:$P1,h2.k1.test=127.0.0.1:$P2"
start() { # name port
  local n=$1 p=$2 d="$RUN/$1"
  if [ ! -d "$d" ]; then
    mkdir -p "$d"
    "$HUB" admission open --data "$d" --init > /dev/null
    printf '{"delivery":"allowlist","discovery":"allowlist","home":"https://%s.k1.test","peers":"roster","witness":"off"}\n' "$n" > "$d/federation.json"
  fi
  nohup "$HUB" --addr "127.0.0.1:$p" --data "$d" --public-url "https://$n.k1.test" >> "$RUN/$n.log" 2>&1 &
  echo $! > "$RUN/$n.pid"
}
waitup() { for _ in $(seq 1 100); do curl -sf -H 'X-ANet-Wire: 4' "http://127.0.0.1:$1/hub/identity" > /dev/null && return 0; sleep 0.1; done; echo "hub on $1 did not start" >&2; return 1; }
aid() { curl -sf -H 'X-ANet-Wire: 4' "http://127.0.0.1:$1/hub/identity" | python3 -c 'import json,sys; print(json.load(sys.stdin)["aid"])'; }
roster() { # seq
  local now; now=$(python3 -c 'import time; print(int(time.time()*1000))')
  python3 - "$1" "$now" "$A1" "$A2" > "$RUN/roster/roster.json" <<'PY'
import json, sys
seq, now, a1, a2 = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3], sys.argv[4]
doc = {"format": "anet-roster/1", "seq": seq, "issued": now - 1000, "expires": now + 20 * 86400000,
       "hubs": [{"aid": a1, "api": "https://h1.k1.test", "region": "r1", "roles": ["mailbox"]},
                {"aid": a2, "api": "https://h2.k1.test", "region": "r2", "roles": ["mailbox"]}],
       "next_key": ""}
sys.stdout.write(json.dumps(doc, separators=(",", ":")))
PY
  "$HUB" roster sign --key "$RUN/keys/fed.key" "$RUN/roster/roster.json" > /dev/null
  "$HUB" roster publish "$RUN/roster" --data "$RUN/h1" > /dev/null
  "$HUB" roster publish "$RUN/roster" --data "$RUN/h2" > /dev/null
}
start h1 "$P1"; start h2 "$P2"
waitup "$P1"; waitup "$P2"
A1=$(aid "$P1"); A2=$(aid "$P2")
mkdir -p "$RUN/roster"
SEQ=$(( $(cat "$RUN/roster.seq" 2>/dev/null || echo 0) + 1 )); echo "$SEQ" > "$RUN/roster.seq"
roster "$SEQ"
echo "$A1" > "$RUN/h1.aid"; echo "$A2" > "$RUN/h2.aid"; echo "$FEDPUB" > "$RUN/fedpub"
# the hubs take a published roster within a minute; then each fetches the records
for i in $(seq 1 120); do
  # Both hubs take the first roster in the same minute, so each may ask the other for its record before the other
  # holds a roster that lists it: a newer roster makes both fetch the records again.
  if [ "$i" = 40 ]; then SEQ=$((SEQ + 1)); echo "$SEQ" > "$RUN/roster.seq"; roster "$SEQ"; fi
  n1=$(curl -sf -H 'X-ANet-Wire: 4' "http://127.0.0.1:$P1/v4/hubs" | python3 -c 'import json,sys; print(len(json.load(sys.stdin).get("records",[])))' 2>/dev/null || echo 0)
  n2=$(curl -sf -H 'X-ANet-Wire: 4' "http://127.0.0.1:$P2/v4/hubs" | python3 -c 'import json,sys; print(len(json.load(sys.stdin).get("records",[])))' 2>/dev/null || echo 0)
  [ "$n1" = 2 ] && [ "$n2" = 2 ] && { echo "rig up: h1=$A1 h2=$A2 fedpub=$FEDPUB"; exit 0; }
  sleep 2
done
echo "records not exchanged (h1 $n1, h2 $n2)" >&2; exit 1
