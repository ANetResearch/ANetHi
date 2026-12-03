#!/usr/bin/env bash
# push-e2e.sh - the push loop on the local rig (design 18 section 10). Never talks to the production hub, never to APNs.
#
#   scripts/push-e2e.sh up        rig (hub + nodes A, B), relay with --apns-dry-run, tunnels to the Mac (hub and relay ports)
#   scripts/push-e2e.sh app       build, install and launch the app on the simulator, paired with node A, push on
#   scripts/push-e2e.sh admit     wait for the app's address in its log, admit it on the rig hub
#   scripts/push-e2e.sh wake      node A sends the phone a task; assert the relay produced a wake for the phone's token;
#                                 deliver the matching background push with `simctl push`; assert the app answered it
#   scripts/push-e2e.sh alert     same with visible notifications on: alert push -> extension words the banner (screenshot)
#   scripts/push-e2e.sh down      stop the relay, the tunnels, the rig
#
# Env: ANET_RIG_DIR (/tmp/anet-rig-p2p) HUB_PORT (18288) RELAY_PORT (19099) ANETHI_REMOTE_DIR (work/anethi-p2p) ANETHI_SIM ("ANetHi P2P")
# Evidence goes to artifacts/push-client/.
set -uo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:/home/ink/.local/go/bin"
export ANET_RIG_DIR="${ANET_RIG_DIR:-/tmp/anet-rig-p2p}" HUB_PORT="${HUB_PORT:-18288}"
RELAY_PORT="${RELAY_PORT:-19099}"
export ANETHI_REMOTE_DIR="${ANETHI_REMOTE_DIR:-work/anethi-p2p}" ANETHI_SIM="${ANETHI_SIM:-ANetHi P2P}"
RIG="bash scripts/anet-rig.sh"
OUT="artifacts/push-client"; mkdir -p "$OUT"
BUNDLE=chat.anet.hi
APPLOG=/tmp/p2p-app.log
HUB_URL="http://127.0.0.1:$HUB_PORT"
RELAYLOG="$ANET_RIG_DIR/logs/push.log"
say() { echo "[push-e2e] $*"; }
die() { echo "[push-e2e] FAIL: $*" >&2; exit 1; }
mac() { ssh -o ConnectTimeout=20 mac "$@"; }
simid() { mac "xcrun simctl list devices | grep -F '$ANETHI_SIM (' | head -1 | grep -o '[0-9A-F-]\{36\}'"; }
phone_aid() { mac "grep -h 'E2E phone-aid' $APPLOG | tail -1 | awk '{print \$3}'"; }
tag_of_token() { mac "grep -h 'PUSH registered token=' $APPLOG | tail -1 | sed 's/.*token=\\([0-9a-f]*\\).*/\\1/'"; }

up() {
  $RIG up || die "rig"
  (cd server/push && CGO_ENABLED=0 go build -trimpath -o "$ANET_RIG_DIR/anet-push" ./cmd/anet-push) || die "build relay"
  mkdir -p "$ANET_RIG_DIR/push-data"
  if ! curl -fsS "http://127.0.0.1:$RELAY_PORT/push/healthz" >/dev/null 2>&1; then
    nohup "$ANET_RIG_DIR/anet-push" serve --listen "127.0.0.1:$RELAY_PORT" --hub-url "$HUB_URL" --hub-db "$ANET_RIG_DIR/hub-data/hub.db" \
      --data-dir "$ANET_RIG_DIR/push-data" --service "127.0.0.1:$RELAY_PORT/push" --apns-dry-run \
      --wake-interval 5s --alert-interval 5s --watch-interval 500ms >"$RELAYLOG" 2>&1 </dev/null &
    echo $! >"$ANET_RIG_DIR/push.pid"
    sleep 1
  fi
  curl -fsS "http://127.0.0.1:$RELAY_PORT/push/healthz" || die "relay healthz"; echo
  [ -S "$ANET_RIG_DIR/mac.sock" ] || $RIG mac-tunnel-up || die "hub tunnel"
  [ -S "$ANET_RIG_DIR/mac-relay.sock" ] || ssh -f -N -M -S "$ANET_RIG_DIR/mac-relay.sock" -o ExitOnForwardFailure=yes -o ConnectTimeout=10 \
    -R "127.0.0.1:$RELAY_PORT:127.0.0.1:$RELAY_PORT" mac || die "relay tunnel"
  say "up: hub $HUB_URL relay 127.0.0.1:$RELAY_PORT (dry run), both reachable from the Mac"
}

down() {
  [ -f "$ANET_RIG_DIR/push.pid" ] && kill "$(cat "$ANET_RIG_DIR/push.pid")" 2>/dev/null; rm -f "$ANET_RIG_DIR/push.pid"
  ssh -S "$ANET_RIG_DIR/mac-relay.sock" -O exit mac 2>/dev/null; $RIG mac-tunnel-down 2>/dev/null; $RIG down
}

app() {
  local a hubaid invite
  a="$($RIG aid a)"; hubaid="$($RIG aid hub)"
  invite="$(bash scripts/anet-invite.sh "$a" "$HUB_URL" "$hubaid" "Rig computer")"
  scripts/mac.sh sh "xcodegen generate --quiet && xcodebuild -project ANetHi.xcodeproj -scheme ANetHi -derivedDataPath build/DD -destination 'platform=iOS Simulator,name=$ANETHI_SIM' build 2>&1 | grep -E 'error:|BUILD'" || die "build"
  mac "xcrun simctl boot '$ANETHI_SIM' 2>/dev/null; xcrun simctl bootstatus '$ANETHI_SIM' >/dev/null 2>&1; cd ~/$ANETHI_REMOTE_DIR && xcrun simctl uninstall '$ANETHI_SIM' $BUNDLE 2>/dev/null; xcrun simctl install '$ANETHI_SIM' build/DD/Build/Products/Debug-iphonesimulator/ANetHi.app" || die "install"
  # enable notifications permission for the alert phase without a prompt
  mac "xcrun simctl privacy '$ANETHI_SIM' grant notifications $BUNDLE 2>/dev/null; true"
  cat >"$OUT/launch.sh" <<LAUNCH
#!/bin/bash
exec xcrun simctl launch --console --terminate-running-process '$ANETHI_SIM' $BUNDLE -HiHarness 1 -HiHarnessFaux 1 -HiPush 1 -HiPushOrigin http://127.0.0.1:$RELAY_PORT -HiE2E 1 -HiE2EInvite '$invite' -HiE2ESeconds 900 ${EXTRA_ARGS:-}
LAUNCH
  scp -q "$OUT/launch.sh" mac:/tmp/p2p-launch.sh
  mac "rm -f $APPLOG; nohup bash /tmp/p2p-launch.sh >$APPLOG 2>&1 </dev/null & sleep 1; echo launched"
}

admit() {
  local aid=""
  for _ in $(seq 60); do aid="$(phone_aid)"; [ -n "$aid" ] && break; sleep 2; done
  [ -n "$aid" ] || die "the app printed no address"
  say "phone aid ${aid:0:12}..."; $RIG admit "$aid" >/dev/null || die "admit"
  for _ in $(seq 90); do mac "grep -q 'PUSH registered' $APPLOG" && break; sleep 2; done
  mac "grep -h '^PUSH\|^E2E' $APPLOG | grep -v phone-aid | head -30" | tee "$OUT/app-register.log"
  mac "grep -q 'PUSH registered' $APPLOG" || die "the app did not register with the relay"
}

wake() {
  local aid tag; aid="$(phone_aid)"; tag="$(tag_of_token)"; [ -n "$aid" ] && [ -n "$tag" ] || die "no phone / token tag"
  : >"$OUT/relay.log"; local before; before="$(grep -c 'dry-run push' "$RELAYLOG")"
  $RIG send a "$aid" "push e2e: please reply with one word" >/dev/null || die "send"
  for _ in $(seq 30); do [ "$(grep -c 'dry-run push' "$RELAYLOG")" -gt "$before" ] && break; sleep 1; done
  grep 'dry-run push' "$RELAYLOG" | tail -3 | tee "$OUT/relay-wake.log"
  tail -n +"$((before+1))" "$RELAYLOG" | grep "dry-run push type=${PUSH_TYPE:-background}" | grep -q "token=$tag" || die "the relay produced no ${PUSH_TYPE:-background} push for token tag $tag"
  say "relay produced a ${PUSH_TYPE:-background} push for the phone's token (tag $tag)"
}

deliver() {   # deliver <payload-file> : what the relay would have sent, through simctl
  scp -q "$1" mac:/tmp/p2p-payload.json
  mac "xcrun simctl push '$ANETHI_SIM' $BUNDLE /tmp/p2p-payload.json"
}

case "${1:-}" in
  up) up ;; down) down ;; app) app ;; admit) admit ;;
  wake) wake ;;
  *) sed -n '2,13p' "$0"; exit 2 ;;
esac
