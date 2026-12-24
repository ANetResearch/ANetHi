#!/usr/bin/env bash
# End-to-end test of the ring tier (design push-live 7.4): a real local anet-hub, three real anet
# nodes (A for ANet Inbox 0.4.1, B a phone that declares the feature ring, C a phone without it),
# anet-push 0.3.0 with a fake APNs, and anet-push 0.2 for the step "relay 0.2 gives unsupported".
# The Go driver (e2e/ring_test.go) acts as both phones. Own rig directory and port, so it does not
# disturb another rig. Needs go 1.26, git, curl.
#
# The hub and anet binaries are those the rig already holds ($ANET_RIG_DIR/bin/anet-hub, 0.4.0 or
# later, and $ANET_RIG_DIR/bin/anet); this script never builds them. The Inbox is the binary given:
#
#   ANET_INBOX_BIN=/path/to/anet-inbox server/push/scripts/e2e-ring.sh
#   KEEP_RIG=1 ...                         leave the rig running afterwards
#   RING_E2E_OUT=<dir>                     where ring-e2e.json goes (default $ANET_RIG_DIR/ring-e2e-out)
#   RELAY_02_REV=<git revision>            the anet-push 0.2 source (default c2cb1e3, the last 0.2)
#
# The run takes about 25 minutes: scenarios wait out the phones' 30-second wake interval, a request
# waits in quiet hours, and the relay stays stopped for 3 minutes.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
export PATH="$PATH:/home/ink/.local/go/bin"
[ -n "${ANET_INBOX_BIN:-}" ] || { echo "e2e-ring: set ANET_INBOX_BIN to an ANet Inbox 0.4.1 binary" >&2; exit 2; }
[ -x "$ANET_INBOX_BIN" ] || { echo "e2e-ring: $ANET_INBOX_BIN is not executable" >&2; exit 2; }
export ANET_INBOX_BIN="$(cd "$(dirname "$ANET_INBOX_BIN")" && pwd)/$(basename "$ANET_INBOX_BIN")"
export ANET_RIG_DIR="${ANET_RIG_DIR:-/tmp/anet-rig-ring}"
export HUB_PORT="${HUB_PORT:-18288}"
export ANET_RIG_SCRIPT="$ROOT/scripts/anet-rig.sh"
export ANET_RIG_HUB_URL="http://127.0.0.1:$HUB_PORT"
export RING_E2E_OUT="${RING_E2E_OUT:-$ANET_RIG_DIR/ring-e2e-out}"
RIG="$ANET_RIG_DIR"
for b in anet-hub anet; do
  [ -x "$RIG/bin/$b" ] || { echo "e2e-ring: $RIG/bin/$b is missing; copy the rig's release binaries there (this script builds neither)" >&2; exit 2; }
done

# anet-push 0.3.0 from this tree, and 0.2 from its last revision.
BIN="$RIG/anet-push"
(cd "$HERE" && CGO_ENABLED=0 go build -trimpath -ldflags "-X main.Version=0.3.0" -o "$BIN" ./cmd/anet-push)
export ANET_PUSH_BIN="$BIN"
REV="${RELAY_02_REV:-c2cb1e3}"
SRC02="$RIG/src-anet-push-0.2"
rm -rf "$SRC02" && mkdir -p "$SRC02"
git -C "$ROOT" archive "$REV" server/push | tar -x -C "$SRC02"
(cd "$SRC02/server/push" && CGO_ENABLED=0 go build -trimpath -ldflags "-X main.Version=0.2-$REV" -o "$RIG/anet-push-0.2" ./cmd/anet-push)
export ANET_PUSH_02_BIN="$RIG/anet-push-0.2"

bash "$ANET_RIG_SCRIPT" up

# Node C, the phone without the feature ring: the rig's own steps for a third node.
C="$RIG/node-c"
anetc() { ANET_HOME="$C" "$RIG/bin/anet" "$@"; }
aid_of() { ANET_HOME="$1" "$RIG/bin/anet" identity status --json | grep -o '"aid": *"[^"]*"' | head -1 | cut -d'"' -f4; }
stop_c() { [ -d "$C" ] && anetc stop >/dev/null 2>&1 || true; }
trap '[ -n "${KEEP_RIG:-}" ] || { stop_c; bash "$ANET_RIG_SCRIPT" down; }' EXIT
mkdir -p "$C"
[ -f "$C/config.json" ] || anetc init >/dev/null
anetc up >/dev/null
anetc hub-register "$ANET_RIG_HUB_URL" --name node-c --passphrase-later >/dev/null 2>&1 || true
"$RIG/bin/anet-hub" --data "$RIG/hub-data" admit "$(aid_of "$C")" >/dev/null
for _ in $(seq 120); do anetc status 2>/dev/null | grep -q "Registered at" && break; sleep 2; done
anetc status 2>/dev/null | grep -q "Registered at" || { echo "e2e-ring: node c did not finish joining" >&2; exit 1; }
A_AID="$(aid_of "$RIG/node-a")"; C_AID="$(aid_of "$C")"
grep -qx "$A_AID" "$C/peers.allow" 2>/dev/null || echo "$A_AID" >>"$C/peers.allow"   # rig only, as anet-rig.sh allow
grep -qx "$C_AID" "$RIG/node-a/peers.allow" 2>/dev/null || echo "$C_AID" >>"$RIG/node-a/peers.allow"

cd "$HERE"
go test -tags e2e -count=1 -v -timeout 50m -run TestRingEndToEnd ./e2e/ "$@"
