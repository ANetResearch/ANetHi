#!/usr/bin/env bash
# End-to-end test of anet-push against a real local anet-hub and two real anet nodes.
# Own rig directory and port, so it does not disturb another rig. Needs go 1.26, python3, curl.
# The hub must be 0.4.0 or later (it sends the mailbox event sink this test listens on): put its
# binary at $ANET_RIG_DIR/bin/anet-hub, or let anet-rig.sh build it from $ANET_REF/ANetHub.
#
#   server/push/scripts/e2e.sh            run (builds the binary, starts the rig if it is down)
#   KEEP_RIG=1 server/push/scripts/e2e.sh leave the rig running afterwards
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
export PATH="$PATH:/home/ink/.local/go/bin"
export ANET_RIG_DIR="${ANET_RIG_DIR:-/tmp/anet-rig-push}"
export HUB_PORT="${HUB_PORT:-18188}"
export ANET_RIG_SCRIPT="$ROOT/scripts/anet-rig.sh"
export ANET_RIG_HUB_URL="http://127.0.0.1:$HUB_PORT"
# The hub's mailbox event sink (connectivity v2 3.1.9); anet-push binds this socket in the test.
# The event socket gets a directory of its own that only this user may write (events.Listen refuses
# any other, security review F1/F2).
mkdir -p "$ANET_RIG_DIR/events" && chmod 0700 "$ANET_RIG_DIR/events"
export ANET_RIG_EVENTS="$ANET_RIG_DIR/events/events.sock"
export ANET_RIG_HUB_ARGS="--mailbox-events unix://$ANET_RIG_EVENTS"
BIN="$ANET_RIG_DIR/anet-push"
mkdir -p "$ANET_RIG_DIR"
(cd "$HERE" && CGO_ENABLED=0 go build -trimpath -ldflags "-X main.Version=0.3.0" -o "$BIN" ./cmd/anet-push)
export ANET_PUSH_BIN="$BIN"
bash "$ANET_RIG_SCRIPT" up
trap '[ -n "${KEEP_RIG:-}" ] || bash "$ANET_RIG_SCRIPT" down' EXIT
cd "$HERE"
go test -tags e2e -count=1 -v -timeout 300s ./e2e/ "$@"
