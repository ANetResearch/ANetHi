#!/usr/bin/env bash
# push-e2e.sh - the push loop on the local rig (design 18 section 10). Never talks to the production hub, never to APNs.
#
#   scripts/push-e2e.sh up        rig (hub + nodes A, B), relay with --apns-dry-run, tunnels to the Mac (hub and relay ports)
#   scripts/push-e2e.sh app       build, install and launch the app on the simulator, paired with node A, push on
#   scripts/push-e2e.sh admit     wait for the app's address in its log, admit it on the rig hub
#   scripts/push-e2e.sh perm      grant notification permission by tapping Allow (UI test PushPermissionUITests); run before `app`
#   scripts/push-e2e.sh bg        send the app to the background (opens Settings) and wait until its grace period is over
#   scripts/push-e2e.sh wake      node A sends the phone a task; assert the relay produced a push for the phone's token
#                                 (PUSH_TYPE=background|alert); then `deliver-wake` / `deliver-alert`
#   scripts/push-e2e.sh deliver-wake   simctl push of exactly the relay's wake payload; assert the app answered the wake
#   scripts/push-e2e.sh deliver-alert  simctl push of the relay's alert(+wake) payload; screenshots of the banner; the extension's log
#   scripts/push-e2e.sh down      stop the relay, the tunnels, the rig
#
# Env: ANET_RIG_DIR (/tmp/anet-rig-p2p) HUB_PORT (18288) RELAY_PORT (19099) ANETHI_REMOTE_DIR (work/anethi-p2p) ANETHI_SIM ("ANetHi P2P")
#      KEEP=1 (app: install over the existing app, keeping the notification permission), EXTRA_ARGS (app: more launch arguments,
#      e.g. "-HiRemind 1" for the alert phase), OUT (evidence directory, default artifacts/push-client).
set -uo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:/home/ink/.local/go/bin"
export ANET_RIG_DIR="${ANET_RIG_DIR:-/tmp/anet-rig-p2p}" HUB_PORT="${HUB_PORT:-18288}"
RELAY_PORT="${RELAY_PORT:-19099}"
export ANETHI_REMOTE_DIR="${ANETHI_REMOTE_DIR:-work/anethi-p2p}" ANETHI_SIM="${ANETHI_SIM:-ANetHi P2P}"
RIG="bash scripts/anet-rig.sh"
OUT="${OUT:-artifacts/push-client}"; mkdir -p "$OUT"
BUNDLE=chat.anet.hi
STREAM_TAG="$(printf %s "$ANETHI_SIM" | tr -c "A-Za-z0-9" "_")"
APPLOG="/tmp/push-e2e-$STREAM_TAG-app.log"          # on the Mac; one per simulator, so parallel streams never share it
HUB_URL="http://127.0.0.1:$HUB_PORT"
RELAYLOG="$ANET_RIG_DIR/logs/push.log"
say() { echo "[push-e2e] $*"; }
die() { echo "[push-e2e] FAIL: $*" >&2; exit 1; }
mac() { ssh -o ConnectTimeout=20 mac "$@"; }
simid() { mac "xcrun simctl list devices | grep -F '$ANETHI_SIM (' | head -1 | grep -o '[0-9A-F-]\{36\}'"; }
phone_aid() { mac "D=\$(xcrun simctl get_app_container '$ANETHI_SIM' $BUNDLE data) && grep -h ' phone-aid ' \"\$D/tmp/e2e.log\" | tail -1 | awk '{print \$3}'"; }
tag_of_token() {   # the hashed token the relay holds for the phone: from the app's log, or the relay's own registration line
  local t; t="$(mac "grep -h 'push registered token=' $APPLOG | tail -1 | sed 's/.*token=\\([0-9a-f]*\\).*/\\1/'")"
  [ -n "$t" ] || t="$(grep -h '^.* register aid=' "$RELAYLOG" | tail -1 | sed 's/.*token=\([0-9a-f]*\).*/\1/')"
  echo "$t"
}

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
  mac "xcrun simctl boot '$ANETHI_SIM' 2>/dev/null; xcrun simctl bootstatus '$ANETHI_SIM' >/dev/null 2>&1; cd ~/$ANETHI_REMOTE_DIR && { [ '${KEEP:-0}' = 1 ] || xcrun simctl uninstall '$ANETHI_SIM' $BUNDLE 2>/dev/null; }; xcrun simctl install '$ANETHI_SIM' build/DD/Build/Products/Debug-iphonesimulator/ANetHi.app" || die "install"
  cat >"$OUT/launch.sh" <<LAUNCH
#!/bin/bash
SIMCTL_CHILD_NSUnbufferedIO=YES exec xcrun simctl launch --console --terminate-running-process '$ANETHI_SIM' $BUNDLE -HiHarness 1 -HiHarnessFaux 1 -HiPush 1 -HiPushOrigin http://127.0.0.1:$RELAY_PORT -HiE2E 1 -HiE2EInvite '$invite' -HiE2ESeconds ${E2E_SECONDS:-150} ${EXTRA_ARGS:-}
LAUNCH
  scp -q "$OUT/launch.sh" "mac:/tmp/push-e2e-$STREAM_TAG-launch.sh"
  mac "rm -f $APPLOG; nohup bash /tmp/push-e2e-$STREAM_TAG-launch.sh >$APPLOG 2>&1 </dev/null & sleep 1; echo launched"
}

admit() {
  local aid=""
  for _ in $(seq 60); do aid="$(phone_aid)"; [ -n "$aid" ] && break; sleep 2; done
  [ -n "$aid" ] || die "the app printed no address"
  say "phone aid ${aid:0:12}..."; $RIG admit "$aid" >/dev/null || die "admit"
  for _ in $(seq 90); do mac "grep -q 'push registered' $APPLOG" && break; sleep 2; done
  mac "grep -h '^PUSH\|^E2E' $APPLOG | grep -v phone-aid | head -30" | tee "$OUT/app-register.log"
  mac "grep -q 'push registered' $APPLOG" || die "the app did not register with the relay"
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
  scp -q "$1" "mac:/tmp/push-e2e-$STREAM_TAG-payload.json"
  mac "xcrun simctl push '$ANETHI_SIM' $BUNDLE /tmp/push-e2e-$STREAM_TAG-payload.json"
}

perm() {
  ANETHI_SIM="$ANETHI_SIM" KB_ONLY=PushPermissionUITests/testAllowNotifications scripts/mac.sh test ui | tee "$OUT/perm.log"
  grep -q "passed" "$OUT/perm.log" || die "permission UI test"
}

bg() {   # the app leaves the screen: Settings comes to the front; then wait out the background grace period so the app is suspended
  mac "xcrun simctl launch '$ANETHI_SIM' com.apple.Preferences >/dev/null"
  say "app in the background; waiting ${BG_WAIT:-45} s for its grace period to end"
  sleep "${BG_WAIT:-45}"
}

deliver_wake() {
  local before; before="$(mac "grep -c 'PUSH wake answered' $APPLOG; true")"
  printf '%s' '{"aps":{"content-available":1}}' >"$OUT/payload-wake.json"
  if ! deliver "$OUT/payload-wake.json" 2>"$OUT/simctl-wake.err"; then
    # simctl (Xcode 27.2) refuses a payload with nothing visible ("Notification has no user visible content", UNErrorDomain 1401;
    # badge-only is refused too, 2002), so the simulator cannot be handed the relay's exact wake. The nearest real relay payload it
    # accepts is the one a wake+alert device gets (AlertWakePayload): content-available plus the generic alert keys. It enters the app
    # through the same didReceiveRemoteNotification:fetchCompletionHandler:, and also runs the extension.
    say "simctl refused the bare wake ($(grep -o 'no user visible content' "$OUT/simctl-wake.err" | head -1)); sending the relay's alert+wake payload"
    printf '%s' '{"aps":{"alert":{"loc-key":"ANET_PUSH_BODY","title-loc-key":"ANET_PUSH_TITLE"},"content-available":1,"mutable-content":1,"thread-id":"anet"}}' >"$OUT/payload-wake-sim.json"
    deliver "$OUT/payload-wake-sim.json" || die "simctl push"
  fi
  for _ in $(seq 40); do [ "$(mac "grep -c 'PUSH wake answered' $APPLOG; true")" -gt "${before:-0}" ] && break; sleep 1; done
  mac "grep -h '^PUSH' $APPLOG | tail -6" | tee "$OUT/app-wake.log"
  mac "xcrun simctl spawn '$ANETHI_SIM' log show --last 2m --info --style compact --predicate 'subsystem == \"chat.anet.hi\" AND (category == \"push\" OR category == \"notify\")' | tail -12" | tee -a "$OUT/app-wake.log"
  mac "grep -h 'PUSH wake answered' $APPLOG | tail -1" | grep -q "answered" || die "the app did not answer the wake"
}

deliver_alert() {   # the relay's payload for a device registered for wake+alert (AlertWakePayload)
  printf '%s' '{"aps":{"alert":{"loc-key":"ANET_PUSH_BODY","title-loc-key":"ANET_PUSH_TITLE"},"content-available":1,"mutable-content":1,"thread-id":"anet"}}' >"$OUT/payload-alert.json"
  deliver "$OUT/payload-alert.json" || die "simctl push"
  local i
  for i in 1 2 3 4; do sleep 1.2; mac "xcrun simctl io '$ANETHI_SIM' screenshot /tmp/push-e2e-$STREAM_TAG-banner-$i.png >/dev/null 2>&1"; scp -q "mac:/tmp/push-e2e-$STREAM_TAG-banner-$i.png" "$OUT/${SHOT_PREFIX:-alert}-banner-$i.png"; done
  sleep 3
  mac "xcrun simctl spawn '$ANETHI_SIM' log show --last 2m --info --style compact --predicate 'subsystem == \"chat.anet.hi\" AND category == \"notify\"' | tail -5" | tee "$OUT/${SHOT_PREFIX:-alert}-nse.log"
  mac "grep -h '^PUSH' $APPLOG | tail -4" | tee -a "$OUT/${SHOT_PREFIX:-alert}-app.log"
}

case "${1:-}" in
  up) up ;; down) down ;; app) app ;; admit) admit ;; perm) perm ;; bg) bg ;;
  wake) wake ;; deliver-wake) deliver_wake ;; deliver-alert) deliver_alert ;;
  *) sed -n '2,19p' "$0"; exit 2 ;;
esac
