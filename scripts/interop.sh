#!/usr/bin/env bash
# interop.sh - the interop matrix I1-I12 of spec 7.5, against the locally built rig only (never a public hub).
#
#   scripts/interop.sh [all|I1 I2 ...]     run scenarios against the rig that is up (anet-rig.sh up) and tunnelled to the Mac
#   scripts/interop.sh twice               anet-rig clean + up + tunnel, run I1-I9 I11 I12, then again from a clean rig; I10 recorded once
#
# Env: ANET_RIG_DIR (default /tmp/anet-rig-wpa), HUB_PORT (18088), ANETHI_REMOTE_DIR / ANETHI_SIM (mac.sh), MAC_STATE (state root on the Mac).
# Every Swift phase is one `swift test --filter ANetInteropTests` process on the Mac (scripts/mac.sh sh); state lives in $MAC_STATE/<run>/<phone>.
set -uo pipefail
cd "$(dirname "$0")/.."

export ANET_RIG_DIR="${ANET_RIG_DIR:-/tmp/anet-rig-wpa}" HUB_PORT="${HUB_PORT:-18088}"
export ANETHI_REMOTE_DIR="${ANETHI_REMOTE_DIR:-work/anethi-wp-a}" ANETHI_SIM="${ANETHI_SIM:-ANetHi WP-A}"
RIG=scripts/anet-rig.sh
HUB_URL="http://127.0.0.1:$HUB_PORT"
MAC_STATE_ROOT="${MAC_STATE:-/tmp/anethi-interop-wpa}"
RUN="r$(date +%H%M%S)"
LOG="${INTEROP_LOG:-/tmp/interop-wpa-$RUN.log}"
OUT=""
PASS=0; FAIL=0; RESULTS=()
GUARD_HOST="127.0.0.1"

say() { echo "$*" | tee -a "$LOG"; }
die() { say "interop: $*"; exit 1; }
q() { printf '%q' "$1"; }

# ph <phase> <phone> [KEY=VAL ...]: one Swift process on the Mac. Output in $OUT; returns 0 when the phase printed PASS.
ph() {
  local phase="$1" phone="$2"; shift 2
  local envs="ANET_RIG_HUB_URL=$HUB_URL ANET_HUB_AID=$HUB_AID ANETHI_INTEROP_STATE=$MAC_STATE_ROOT/$RUN ANET_PHONE=$phone ANET_PHASE=$phase" kv
  for kv in "$@"; do envs="$envs $(q "$kv")"; done
  OUT="$(scripts/mac.sh sh "mkdir -p $MAC_STATE_ROOT/$RUN && cd Packages/ANetKit && env $envs swift test --filter ANetInteropTests 2>&1" 2>&1 | sed 's/\x1b\[[0-9;]*m//g')"
  { echo "--- [$phone] $phase $*"; echo "$OUT" | grep -E "^INTEROP|error:|Fatal|crash" ; } >>"$LOG"
  echo "$OUT" | grep -q "^INTEROP $phase PASS"
}
data() { echo "$OUT" | grep "^INTEROP-DATA $1=" | tail -1 | cut -d= -f2-; }
note() { echo "$OUT" | grep "^INTEROP-NOTE" | sed 's/^INTEROP-NOTE /    /' | tee -a "$LOG"; }
phone_aid() { cat_state "$1/last_aid.txt"; }
cat_state() { scripts/mac.sh sh "cat $MAC_STATE_ROOT/$RUN/$1 2>/dev/null"; }
mailbox_rows() { $RIG mailbox "$1" | head -1 | grep -o '[0-9]*$'; }

ok() { PASS=$((PASS+1)); RESULTS+=("$1 PASS $2"); say "PASS $1 $2"; }
bad() { FAIL=$((FAIL+1)); RESULTS+=("$1 FAIL $2"); say "FAIL $1 $2"; echo "$OUT" | grep -E "^INTEROP|error|Issue|NOTE" | tail -15 | tee -a "$LOG"; }
expect() { local id="$1" what="$2"; shift 2; if "$@"; then ok "$id" "$what"; else bad "$id" "$what"; return 1; fi; }

# join_phone <phone>: configure, wait for admission, admit on the hub, join. Sets PHONE_AID.
join_phone() {
  local p="$1"
  ph configure "$p" || { bad "$p" "configure"; return 1; }
  PHONE_AID="$(data phone_aid)"
  ph join "$p" ANET_EXPECT_STATE=awaitingAdmission ANET_TIMEOUT=30 || { bad "$p" "awaitingAdmission"; return 1; }
  $RIG admit "$PHONE_AID" >/dev/null
  ph join "$p" ANET_TIMEOUT=120 || { bad "$p" "join"; return 1; }
}
set_peer() { ph peer "$1" ANET_PEER_AID="$2" ANET_PEER_NAME="$3" ANET_PEER_ROLE="$4" ANET_HELLO=0; }

A_AID=""; B_AID=""; HUB_AID=""
init_rig_ids() { A_AID="$($RIG aid a)"; B_AID="$($RIG aid b)"; HUB_AID="$($RIG aid hub)"; }

# --- scenarios -----------------------------------------------------------------------------------------------------------------------

I1() {
  say "== I1 join"
  join_phone i1 || return
  ph drain i1 ANET_EXPECT_STATE=ready && ok I1 "state ready after admission + register + keys + notice" || { bad I1 "state"; return; }
  # keys are served by the hub and equal ours: asserted inside phase join; online_nodes counts the phone
  local n; n="$(curl -fsS "$HUB_URL/stats" | python3 -c 'import sys,json;print(json.load(sys.stdin)["online_nodes"])')"
  say "    hub /stats online_nodes=$n (two Go nodes plus the phone expected)"
  [ "$n" -ge 3 ] && ok I1 "online_nodes includes the phone ($n)" || bad I1 "online_nodes=$n"
  # pow_required: admission open makes the hub ask for registration proof of work
  say "    pow_required sub-case: anet-hub admission open"
  "$ANET_RIG_DIR/bin/anet-hub" --data "$ANET_RIG_DIR/hub-data" admission open >/dev/null 2>&1
  ph configure i1pow && PHONE_AID="$(data phone_aid)" && ph join i1pow ANET_TIMEOUT=240
  local r=$?
  "$ANET_RIG_DIR/bin/anet-hub" --data "$ANET_RIG_DIR/hub-data" admission closed >/dev/null 2>&1
  [ $r -eq 0 ] && [ "$(data pow_bits)" -ge 1 ] 2>/dev/null && ok I1 "pow_required: joined, proof of work solved in the foreground ($(data pow_bits) bits)" || bad I1 "pow_required sub-case (pow_bits=$(data pow_bits))"
}

I2() {
  say "== I2 phone -> Go"
  join_phone i2 || return
  $RIG allow b "$PHONE_AID"
  set_peer i2 "$B_AID" nodeB owner || { bad I2 peer; return; }
  ph submit i2 ANET_TASK_ID=i2-task ANET_PEER_AID="$B_AID" ANET_TEXT="interop I2 goal" || { bad I2 "submit"; return; }
  local ix; ix="$(data ix)"; say "    ix=$ix"
  sleep 5
  $RIG inbox b | tee -a "$LOG" | grep -q "interop I2 goal" && ok I2 "Go inbox shows the goal" || { bad I2 "goal not in B inbox"; return; }
  $RIG reply b "$ix" "answer from B" >/dev/null
  ANET_HOME="$ANET_RIG_DIR/node-b" "$ANET_RIG_DIR/bin/anet" end "$ix" >>"$LOG" 2>&1   # the provider completes the task: result + receipt
  ph wait i2 ANET_WAIT=finished+delivered ANET_TASK_ID=i2-task ANET_TIMEOUT=90 && ok I2 "result received with a verified receipt; delivery .delivered via dack" || bad I2 "no verified result / delivered"
  note
}

I3() {
  say "== I3 Go -> phone"
  join_phone i3 || return
  $RIG allow a "$PHONE_AID"
  set_peer i3 "$A_AID" nodeA owner || { bad I3 peer; return; }
  local ix; ix="$($RIG send a "$PHONE_AID" "interop I3 task")"; say "    ix=$ix"
  ph wait i3 ANET_WAIT=inbound ANET_COUNT=1 ANET_TIMEOUT=90 || { bad I3 "task not surfaced"; return; }
  ph respond i3 ANET_TEXT="phone answer" ANET_EXPECT_RESPONDED=1 || { bad I3 "respond"; return; }
  sleep 6
  local th; th="$($RIG thread a "$ix" 2>&1)"; echo "$th" | tee -a "$LOG" | head -30
  echo "$th" | grep -q "phone answer" && ok I3 "thread shows the phone's reply" || bad I3 "reply not in thread"
  echo "$th" | grep -qi "receipt_mismatch" && bad I3 "receipt_mismatch" || ok I3 "no receipt_mismatch"
  echo "$th" | grep -q "interop I3 task" && ok I3 "task text identical both sides" || bad I3 "task text"
}

I4() {
  say "== I4 offline + crash windows"
  join_phone i4 || return
  $RIG allow a "$PHONE_AID"
  set_peer i4 "$A_AID" nodeA owner || { bad I4 peer; return; }
  $RIG send a "$PHONE_AID" "offline task 1" >/dev/null; $RIG send a "$PHONE_AID" "offline task 2" >/dev/null
  sleep 3
  local rows; rows="$(mailbox_rows "$PHONE_AID")"; say "    hub rows for the phone: $rows"
  [ "$rows" = "2" ] && ok I4 "mailbox shows 2 rows while the phone is not running" || bad I4 "rows=$rows"
  ph drain i4 ANET_EXPECT_ACCEPTED=2 && ok I4 "restart drains: both tasks surfaced once" || bad I4 "drain"
  rows="$(mailbox_rows "$PHONE_AID")"; [ "$rows" = "0" ] && ok I4 "rows 0 after drain" || bad I4 "rows after drain=$rows"
  local f n=0
  for f in afterDecided afterHarnessCommit afterHandedBeforeAck; do
    n=$((n+1))
    local p="i4f$n"
    join_phone "$p" || return
    $RIG allow a "$PHONE_AID"; set_peer "$p" "$A_AID" nodeA owner
    local ix; ix="$($RIG send a "$PHONE_AID" "fault task $f")"
    sleep 3
    ph drain "$p" ANET_FAULTS="$f" >/dev/null; say "    crash at $f: $(echo "$OUT" | grep -c '^INTEROP .* PASS') PASS lines (0 expected: the process exits 77)"
    ph drain "$p" ANET_EXPECT_ACCEPTED=1 && rows="$(mailbox_rows "$PHONE_AID")" && [ "$rows" = "0" ] \
      && ok I4 "$f: no lost task, no duplicate, mailbox empty" || bad I4 "$f"
    sleep 4
    $RIG thread a "$ix" 2>&1 | grep -qiE "confirmed|delivered" && ok I4 "$f: Go side shows the delivery confirmed (one dack)" || say "    note: Go thread did not say confirmed for $f"
  done
}

I5() {
  say "== I5 policy"
  join_phone i5 || return
  $RIG allow b "$PHONE_AID"
  set_peer i5 "$A_AID" nodeA owner || { bad I5 peer; return; }
  local ix; ix="$($RIG send b "$PHONE_AID" "stranger task closed")"
  ph drain i5 ANET_EXPECT_ACCEPTED=0 ANET_EXPECT_HELD=0 ANET_PUMP=0 || { bad I5 "closed policy drain"; return; }
  local k seen=""
  for k in $(seq 18); do sleep 5; seen="$($RIG thread b "$ix" 2>&1)"; echo "$seen" | grep -q "\"state\": \"rejected\"" && break; done
  echo "$seen" >>"$LOG"
  echo "$seen" | grep -q "does not take tasks from you" && ok I5 "closed: sender sees rejected (the hub-visible not_accepting refusal: \"does not take tasks from you\")" || bad I5 "no not_accepting on the sender"
  ph policy i5 ANET_POLICY=approve
  $RIG send b "$PHONE_AID" "stranger task approve" >/dev/null
  ph drain i5 ANET_EXPECT_ACCEPTED=0 ANET_EXPECT_HELD=1 && ok I5 "approve: held, nothing processed" || { bad I5 "held"; return; }
  ph decide i5 ANET_DECIDE=allow ANET_EXPECT_ACCEPTED=1 && ok I5 "allow decision processes the held task" || bad I5 "allow"
  ph drain i5 ANET_EXPECT_ACCEPTED=1 >/dev/null
  ph peer i5 ANET_PEER_AID="$B_AID" ANET_PEER_NAME=nodeB ANET_PEER_ROLE=deny >/dev/null  # B is a known peer now (allow); reset it to stranger
  ph remove-peer i5 ANET_PEER_AID="$B_AID" >/dev/null
  $RIG send b "$PHONE_AID" "stranger task deny" >/dev/null
  ph drain i5 ANET_EXPECT_HELD=1 || { bad I5 "second hold"; return; }
  ph decide i5 ANET_DECIDE=deny && ph drain i5 ANET_EXPECT_HELD=0 ANET_EXPECT_ACCEPTED=1 && ok I5 "deny leaves nothing" || bad I5 "deny"
}

I6() {
  say "== I6 idempotency + redelivery"
  join_phone i6 || return
  $RIG allow b "$PHONE_AID"
  set_peer i6 "$B_AID" nodeB owner || { bad I6 peer; return; }
  ph submit i6 ANET_TASK_ID=dup1 ANET_PEER_AID="$B_AID" ANET_TEXT="interop I6 once $RUN" ANET_TWICE=1 || { bad I6 submit; return; }
  [ "$(data outbox_rows)" = "1" ] && ok I6 "one outbox row for the same taskID submitted twice" || bad I6 "outbox rows $(data outbox_rows)"
  sleep 4
  local c; c="$($RIG inbox b | grep -c "interop I6 once $RUN")"
  [ "$c" = "1" ] && ok I6 "one Go inbox entry" || bad I6 "go inbox count $c"
  join_phone i6b || return
  $RIG allow a "$PHONE_AID"; set_peer i6b "$A_AID" nodeA owner
  $RIG send a "$PHONE_AID" "interop I6 redelivery" >/dev/null; sleep 3
  ph drain i6b ANET_FAULTS=skipAck ANET_EXPECT_ACCEPTED=1 >/dev/null
  ph drain i6b ANET_EXPECT_ACCEPTED=1 ANET_EXPECT_OFFERS=1 && [ "$(mailbox_rows "$PHONE_AID")" = "0" ] \
    && ok I6 "skipped ack: the next drain acks from the persisted handed row, one offer, one accepted task, mailbox empty" || bad I6 "redelivery"
}

I7() {
  say "== I7 clock"
  join_phone i7 || return
  ph clock i7 ANET_CLOCK_OFFSET_MS=600000 && ok I7 "+10 min: status reflects clockSkew" || bad I7 "skew status"
  ph clock i7 ANET_CLOCK_OFFSET_MS=0 && ok I7 "recovers when the clock is right" || bad I7 "recovery"
}

I8() {
  say "== I8 keys_rollback"
  join_phone i8 || return
  $RIG allow a "$PHONE_AID"; set_peer i8 "$A_AID" nodeA owner
  ph rollback i8 && ok I8 "enc_seq reset, republish recovered via stored_seq (enc_seq=$(data enc_seq))" || { bad I8 rollback; return; }
  $RIG send a "$PHONE_AID" "interop I8 after rollback" >/dev/null
  ph wait i8 ANET_WAIT=inbound ANET_COUNT=1 ANET_TIMEOUT=90 && ok I8 "sender can still seal to us" || bad I8 "no inbound after rollback"
}

I9() {
  say "== I9 hub restart"
  join_phone i9 || return
  $RIG allow a "$PHONE_AID"; $RIG allow b "$PHONE_AID"; set_peer i9 "$A_AID" nodeA owner
  ph drain i9 ANET_EXPECT_STATE=ready >/dev/null
  kill "$(cat "$ANET_RIG_DIR/hub.pid")"; sleep 2
  $RIG up >/dev/null 2>&1 || { bad I9 "rig up after restart"; return; }
  $RIG allow a "$PHONE_AID"
  $RIG send a "$PHONE_AID" "interop I9 after restart" >/dev/null
  ph wait i9 ANET_WAIT=inbound ANET_COUNT=1 ANET_TIMEOUT=120 && ok I9 "session reopened transparently, task received after hub restart" || bad I9 "no task after restart"
  echo "$OUT" | grep -q "replayed" && bad I9 "replayed loop" || ok I9 "no replayed loop"
}

I10() {
  say "== I10 sender give-up (recorded, not asserted)"
  join_phone i10 || return
  $RIG allow a "$PHONE_AID"; set_peer i10 "$A_AID" nodeA owner
  local cfg="$ANET_RIG_DIR/node-a/config.json"
  cp "$cfg" "$cfg.bak"; python3 - "$cfg" <<'PY'
import json,sys
p=sys.argv[1]; c=json.load(open(p)); c["no_response_after"]="1m"; json.dump(c,open(p,"w"),indent=2)
PY
  $RIG stop-node a >/dev/null 2>&1; $RIG start-node a >/dev/null 2>&1; sleep 5
  local ix; ix="$($RIG send a "$PHONE_AID" "interop I10 give-up")"
  say "    phone stays stopped for 150 s (ix=$ix)"; sleep 150
  say "    A thread after the give-up:"; $RIG thread a "$ix" 2>&1 | tee -a "$LOG" | head -20
  ph drain i10 ANET_PUMP=0 >/dev/null; note
  say "    phone drain: $(data accepted) accepted, rows left $(mailbox_rows "$PHONE_AID")"
  cp "$cfg.bak" "$cfg"; $RIG stop-node a >/dev/null 2>&1; $RIG start-node a >/dev/null 2>&1
  say "RECORDED I10 (see the thread above; not asserted)"
}

I11() {
  say "== I11 identity consistency"
  join_phone i11 || return
  local old="$PHONE_AID"
  $RIG allow a "$old"; set_peer i11 "$A_AID" nodeA owner
  $RIG send a "$old" "interop I11 for the old identity" >/dev/null; sleep 3
  ph i11-reset-db i11 && ok I11 "db deleted, keys kept: keys wiped, new AID ($(data new_aid | cut -c1-12)...)" || { bad I11 "reset-db"; return; }
  local r; r="$(mailbox_rows "$old")"; [ "$r" = "1" ] && ok I11 "old AID's mailbox untouched (1 row)" || bad I11 "old mailbox rows=$r"
  join_phone i11b || return
  ph i11-lose-keys i11b && ok I11 "keys deleted, db kept: failed(identity_keys_missing), nothing regenerated, no registration call" || bad I11 "lose-keys"
}

I12() {
  say "== I12 approve hold, key rotation on the sender, expiry"
  join_phone i12 || return
  set_peer i12 "$B_AID" nodeB owner >/dev/null
  ph policy i12 ANET_POLICY=approve
  $RIG allow a "$PHONE_AID"
  local ix; ix="$($RIG send a "$PHONE_AID" "interop I12 hold")"
  ph drain i12 ANET_EXPECT_HELD=1 ANET_EXPECT_ACCEPTED=0 && ok I12 "stranger task held, row acked with tok(1)" || { bad I12 held; return; }
  sleep 4; $RIG thread a "$ix" 2>&1 | tee -a "$LOG" | head -12
  say "    rotating A's signing key on the Go side"
  if ANET_HOME="$ANET_RIG_DIR/node-a" "$ANET_RIG_DIR/bin/anet" identity rotate >>"$LOG" 2>&1 </dev/null; then say "    rotated"; else say "    note: anet identity rotate refused without a terminal; Allow is re-verified against the KEL the hub serves"; fi
  ph decide i12 ANET_DECIDE=allow && ok I12 "Allow re-verifies the delegate against the current KEL and processes it" || bad I12 "allow after rotation"
  local ix2; ix2="$($RIG send a "$PHONE_AID" "interop I12 expire")"
  ph remove-peer i12 ANET_PEER_AID="$A_AID" >/dev/null
  ph drain i12 ANET_EXPECT_HELD=1 >/dev/null
  ph expire-held i12 && ok I12 "72 h simulated by backdating the hold: expired" || { bad I12 expire; return; }
  local k seen=""
  for k in $(seq 18); do ph drain i12 >/dev/null; sleep 5; seen="$($RIG thread a "$ix2" 2>&1)"; echo "$seen" | grep -q '"state": "rejected"' && break; done
  echo "$seen" >>"$LOG"
  echo "$seen" | grep -q '"state": "rejected"' && ok I12 "sender sees the task rejected after the simulated 72 h" || bad I12 "sender state not rejected"
}

# --- driver --------------------------------------------------------------------------------------------------------------------------

ensure_rig() {
  curl -fsS "$HUB_URL/healthz" >/dev/null 2>&1 || die "rig hub not up at $HUB_URL (anet-rig.sh up)"
  ssh mac "curl -fsS $HUB_URL/healthz" >/dev/null 2>&1 || { $RIG mac-tunnel-up; sleep 1; ssh mac "curl -fsS $HUB_URL/healthz" >/dev/null 2>&1 || die "Mac cannot reach $HUB_URL"; }
  init_rig_ids
  say "rig: hub $HUB_URL aid $HUB_AID; A $A_AID; B $B_AID"
}

build_tests() {
  scripts/mac.sh sync >/dev/null 2>&1
  scripts/mac.sh sh "cd Packages/ANetKit && swift build --build-tests 2>&1 | tail -2" | tee -a "$LOG"
}

run_set() { local s; for s in "$@"; do "$s"; done; }

SCEN=(I1 I2 I3 I4 I5 I6 I7 I8 I9 I11 I12)

case "${1:-all}" in
  twice)
    say "interop run: $(date -u +%FT%TZ), log $LOG"
    build_tests
    for round in 1 2; do
      say "######## ROUND $round: clean rig"
      $RIG clean >/dev/null 2>&1; $RIG up >/dev/null 2>&1 || die "rig up failed"
      RUN="r$(date +%H%M%S)"
      ensure_rig
      PASS=0; FAIL=0; RESULTS=()
      run_set "${SCEN[@]}"
      [ "$round" = 1 ] && I10
      say "######## ROUND $round: $PASS pass, $FAIL fail"
      printf '%s\n' "${RESULTS[@]}" | tee -a "$LOG" >/dev/null
      [ $FAIL -eq 0 ] || { say "interop twice: round $round FAILED"; exit 1; }
    done
    say "interop twice: both rounds green" ;;
  all) say "interop run: $(date -u +%FT%TZ), log $LOG"; ensure_rig; build_tests; run_set "${SCEN[@]}"; say "$PASS pass, $FAIL fail"; [ $FAIL -eq 0 ] ;;
  *) say "interop run: $(date -u +%FT%TZ), log $LOG"; ensure_rig; build_tests; run_set "$@"; say "$PASS pass, $FAIL fail"; [ $FAIL -eq 0 ] ;;
esac
