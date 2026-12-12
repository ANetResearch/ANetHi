#!/usr/bin/env bash
# anet-rig.sh - a local ANet hub plus Go anet nodes, for interop tests of the Swift ANet node.
#
# Never talks to the public hub. Never writes inside the reference repos. Everything lives in
# $ANET_RIG_DIR (default /tmp/anet-rig). Needs: go 1.26 (build only), python3, curl, tar.
#
#   anet-rig.sh build [linux|darwin]    go build anet-hub and anet into $RIG/bin (or bin-darwin-arm64)
#   anet-rig.sh up                      start the hub and Go nodes A and B, admit them, wait until joined,
#                                       and let B accept tasks from A (rig only: edits peers.allow)
#   anet-rig.sh down                    stop everything (data kept)
#   anet-rig.sh clean                   down, then delete hub-data, node-* and logs (binaries kept)
#   anet-rig.sh status                  hub /healthz, /stats, queued mailbox rows, both nodes' one-line state
#   anet-rig.sh aid <a|b|hub>           print an AID
#   anet-rig.sh admit <aid>             admit an external AID (e.g. the Swift node) on the hub
#   anet-rig.sh allow <a|b> <aid>       let node a|b accept tasks from <aid> (rig only)
#   anet-rig.sh send <a|b> <aid> <text> delegate a task from node a|b to <aid>; prints the interaction id
#   anet-rig.sh inbox <a|b>             tasks received by node a|b (id, requester, goal, state)
#   anet-rig.sh thread <a|b> <ix>       the whole conversation of one task, as that node sees it
#   anet-rig.sh reply <a|b> <ix> <text> send another message on a task
#   anet-rig.sh stop-node <a|b>         stop a Go node (to make it "asleep"; its mailbox keeps filling)
#   anet-rig.sh start-node <a|b>        start it again
#   anet-rig.sh mailbox [aid]           rows queued in the hub's relay_message table (read-only SQL)
#   anet-rig.sh mac-install             copy the darwin/arm64 binaries to the Mac (ssh alias "mac")
#   anet-rig.sh mac-hub-up|mac-hub-down run / stop a hub on the Mac at 127.0.0.1:$HUB_PORT
#   anet-rig.sh mac-tunnel-up|-down     alternative: keep ONE rig on Linux and make the Mac's
#                                       127.0.0.1:$HUB_PORT reach it (ssh -R); Swift tests on the Mac then
#                                       use http://127.0.0.1:$HUB_PORT unchanged
#
# Ports: hub 127.0.0.1:$HUB_PORT (default 18088); each Go node picks a random free control port at
# `anet init` and writes it to $RIG/node-*/config.json (control_addr); nodes only dial out to the hub.
set -euo pipefail

RIG="${ANET_RIG_DIR:-/tmp/anet-rig}"
REF="${ANET_REF:-/data/projs/anet-ref}"
GO="${GO:-$(command -v go || echo /home/ink/.local/go/bin/go)}"
HUB_PORT="${HUB_PORT:-18088}"
HUB_URL="http://127.0.0.1:$HUB_PORT"
MAC="${MAC_HOST:-mac}"
MAC_RIG="${MAC_RIG_DIR:-/tmp/anet-rig}"
BIN="$RIG/bin"

die() { echo "anet-rig: $*" >&2; exit 1; }
node_home() { case "$1" in a|b) echo "$RIG/node-$1";; *) die "node must be a or b";; esac; }
anetn() { local n="$1"; shift; ANET_HOME="$(node_home "$n")" "$BIN/anet" "$@"; }
hubcli() { "$BIN/anet-hub" --data "$RIG/hub-data" "$@"; }
aid_of() { anetn "$1" identity status --json | grep -o '"aid": *"[^"]*"' | head -1 | cut -d'"' -f4; }
hub_aid() { curl -fsS "$HUB_URL/hub/identity" | grep -o '"aid":"[^"]*"' | head -1 | cut -d'"' -f4; }

build() {
  local target="${1:-linux}" out env=()
  case "$target" in
    linux)  out="$BIN" ;;
    darwin) out="$RIG/bin-darwin-arm64"; env=(GOOS=darwin GOARCH=arm64) ;;
    *) die "build linux|darwin" ;;
  esac
  mkdir -p "$out"
  # Pure Go (modernc sqlite): CGO off, so cross-compiling needs nothing else. Module cache must
  # hold ANetCore (go.mod pins it); GOFLAGS=-mod=readonly keeps go.sum untouched in the ref repos.
  (cd "$REF/ANetHub" && env "${env[@]}" CGO_ENABLED=0 "$GO" build -trimpath -ldflags '-s -w' -o "$out/anet-hub" ./cmd/anet-hub)
  (cd "$REF/ANet"    && env "${env[@]}" CGO_ENABLED=0 "$GO" build -trimpath -ldflags '-s -w' -o "$out/anet"     ./cmd/anet)
  echo "built $out/anet-hub $out/anet"
}

hub_up() {
  mkdir -p "$RIG/hub-data" "$RIG/logs"
  if curl -fsS "$HUB_URL/healthz" >/dev/null 2>&1; then echo "hub already up"; return; fi
  # ANET_RIG_HUB_ARGS: extra hub flags, e.g. --mailbox-events unix:///<path> for the anet-push event sink (hub 0.4.0).
  # shellcheck disable=SC2086
  nohup "$BIN/anet-hub" --addr "127.0.0.1:$HUB_PORT" --data "$RIG/hub-data" --public-url "$HUB_URL" ${ANET_RIG_HUB_ARGS:-} \
    >"$RIG/logs/hub.log" 2>&1 </dev/null &
  echo $! >"$RIG/hub.pid"
  for _ in $(seq 50); do curl -fsS "$HUB_URL/healthz" >/dev/null 2>&1 && return; sleep 0.2; done
  die "hub did not start; see $RIG/logs/hub.log"
}

node_init() {  # idempotent
  local h; h="$(node_home "$1")"
  mkdir -p "$h"
  [ -f "$h/config.json" ] || anetn "$1" init >/dev/null
  anetn "$1" up >/dev/null
}

node_join() {
  local n="$1" name="node-$1"
  # --passphrase-later: the recovery passphrase prompt needs a terminal; the rig has none.
  anetn "$n" hub-register "$HUB_URL" --name "$name" --passphrase-later >/dev/null 2>&1 || true
  hubcli admit "$(aid_of "$n")" >/dev/null
}

wait_joined() {
  local n="$1"
  for _ in $(seq 120); do   # first retry after admit is 15 s, then 30 s: allow 4 minutes
    anetn "$n" status 2>/dev/null | grep -q "Registered at" && return 0
    sleep 2
  done
  die "node $n did not finish joining"
}

allow() { # rig only: the supported path is `anet peers allow`, which wants a terminal
  local h; h="$(node_home "$1")"; echo "$2" >>"$h/peers.allow"   # read on every decision, no restart
}

up() {
  [ -x "$BIN/anet-hub" ] || build linux
  hub_up
  for n in a b; do node_init "$n"; done
  for n in a b; do node_join "$n"; done
  for n in a b; do wait_joined "$n"; done
  allow b "$(aid_of a)"; allow a "$(aid_of b)"
  echo "hub   $HUB_URL  aid $(hub_aid)"
  echo "node a  $(aid_of a)"
  echo "node b  $(aid_of b)"
}

down() {
  for n in a b; do [ -d "$(node_home "$n")" ] && anetn "$n" stop >/dev/null 2>&1 || true; done
  if [ -f "$RIG/hub.pid" ]; then kill "$(cat "$RIG/hub.pid")" 2>/dev/null || true; rm -f "$RIG/hub.pid"; fi
}

mailbox() {
  python3 -I - "$RIG/hub-data/hub.db" "${1:-}" <<'PY'
import sqlite3, sys
db, aid = sys.argv[1], sys.argv[2]
c = sqlite3.connect("file:%s?mode=ro" % db, uri=True)
q = "select id, to_aid, class, size, created_at, exp from relay_message"
rows = c.execute(q + (" where to_aid=?" if aid else ""), (aid,) if aid else ()).fetchall()
print("relay_message rows:", len(rows))
for r in rows: print(" id=%d to=%s class=%d size=%d created_at=%d exp=%s" % r)
PY
}

status() {
  curl -fsS "$HUB_URL/healthz"; echo
  curl -fsS "$HUB_URL/stats"; echo
  mailbox
  for n in a b; do echo "--- node $n"; anetn "$n" status 2>&1 | head -4; done
}

mac_install() {
  [ -x "$RIG/bin-darwin-arm64/anet-hub" ] || build darwin
  # ~14 MB gzipped; the link to the Mac is slow, so compress and stream, never scp the raw files.
  (cd "$RIG/bin-darwin-arm64" && tar czf - anet-hub anet) |
    ssh -o ConnectTimeout=10 "$MAC" "rm -rf $MAC_RIG && mkdir -p $MAC_RIG/bin $MAC_RIG/hub-data && cd $MAC_RIG/bin && tar xzf -"
}
mac_hub_up() {
  ssh -n "$MAC" "cd $MAC_RIG && mkdir -p hub-data && (nohup bin/anet-hub --addr 127.0.0.1:$HUB_PORT --data $MAC_RIG/hub-data --public-url $HUB_URL >hub.log 2>&1 </dev/null & echo \$! >hub.pid); sleep 2; curl -fsS $HUB_URL/healthz; echo"
}
mac_tunnel_up() {
  mkdir -p "$RIG"
  ssh -f -N -M -S "$RIG/mac.sock" -o ExitOnForwardFailure=yes -o ConnectTimeout=10 \
    -R "127.0.0.1:$HUB_PORT:127.0.0.1:$HUB_PORT" "$MAC"
}
mac_tunnel_down() { ssh -S "$RIG/mac.sock" -O exit "$MAC"; }
mac_hub_down() { ssh -n "$MAC" "kill \$(cat $MAC_RIG/hub.pid) && rm -f $MAC_RIG/hub.pid"; }

cmd="${1:-}"; shift || true
case "$cmd" in
  build) build "$@" ;;
  up) up ;;
  down) down ;;
  clean) down; rm -rf "$RIG/hub-data" "$RIG"/node-* "$RIG/logs" ;;
  status) status ;;
  aid) case "${1:-}" in hub) hub_aid ;; a|b) aid_of "$1" ;; *) die "aid a|b|hub" ;; esac ;;
  admit) hubcli admit "${1:?aid}" ;;
  allow) allow "${1:?a|b}" "${2:?aid}" ;;
  send) anetn "${1:?a|b}" delegate "${2:?to aid}" "${3:?text}" | grep -m1 '"id"' | cut -d'"' -f4 ;;
  inbox) anetn "${1:?a|b}" inbox ;;
  thread) anetn "${1:?a|b}" thread "${2:?interaction id}" ;;
  reply) anetn "${1:?a|b}" message "${2:?interaction id}" "${3:?text}" ;;
  stop-node) anetn "${1:?a|b}" stop ;;
  start-node) anetn "${1:?a|b}" up ;;
  mailbox) mailbox "$@" ;;
  mac-install) mac_install ;;
  mac-hub-up) mac_hub_up ;;
  mac-hub-down) mac_hub_down ;;
  mac-tunnel-up) mac_tunnel_up ;;
  mac-tunnel-down) mac_tunnel_down ;;
  *) sed -n '2,/^set -euo/p' "$0" | sed 's/^# \{0,1\}//' | head -40; exit 2 ;;
esac
