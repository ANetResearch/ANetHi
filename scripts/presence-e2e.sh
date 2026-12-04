#!/usr/bin/env bash
# End-to-end proof of the persistent agent in the simulator (doc 17 s9.1, s14): one UI test of PresenceE2EUITests on a fresh install, then the
# evidence from the app's own container: the presence trace (every ActivityKit call and every model request), the journal (tool calls,
# transcript results) and the memory vault (how many notes the write tool created).
# Usage: ANETHI_REMOTE_DIR=work/anethi-x ANETHI_SIM="ANetHi X" scripts/presence-e2e.sh [test] [tag]
#   test  testPauseKillRelaunchResumeFinishesWithoutRepeatingAStep (default) | testNetworkLossWaitsThenGoesOnWhenItReturns
#         | testResearchStartsByItselfPausesKillsResumesAndOpensTheReport | testResearchKeepsGoingWhenTheOwnerLeavesAndComesBack (KB_LANG=zh-Hans for zh-Hans)
#   tag   output folder name (default: the test name). Output: artifacts/presence-e2e/<tag>/ (screenshots, trace.log, journal.txt, xcodebuild.txt)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIM="${ANETHI_SIM:-iPhone 18 Pro}"
test="${1:-testPauseKillRelaunchResumeFinishesWithoutRepeatingAStep}"
tag="${2:-$test}"
out="$ROOT/artifacts/presence-e2e/$tag"
mkdir -p "$out"
ssh "${ANETHI_MAC:-mac}" "xcrun simctl boot '$SIM' 2>/dev/null; xcrun simctl uninstall '$SIM' chat.anet.hi 2>/dev/null; rm -rf /tmp/anethi-presence-e2e/$tag; true"
KB_ONLY="PresenceE2EUITests/$test" KB_TAG="$tag" "$ROOT/scripts/mac.sh" test ui 2>&1 | tee "$out/xcodebuild.txt"
ssh "${ANETHI_MAC:-mac}" "
  DATA=\$(xcrun simctl get_app_container '$SIM' chat.anet.hi data)
  cp \"\$DATA/Library/Caches/presence-trace.log\" /tmp/anethi-presence-e2e/$tag/trace.log 2>/dev/null || echo 'no trace' > /tmp/anethi-presence-e2e/$tag/trace.log
  DB=\"\$DATA/Library/Application Support/Harness/harness.sqlite\"
  {
    echo '## h_run'; sqlite3 -header \"\$DB\" 'SELECT id, request_id, origin, state, restarts, quiesced FROM h_run'
    echo; echo '## h_control'; sqlite3 -header \"\$DB\" 'SELECT run_id, paused, turns FROM h_control'
    echo; echo '## h_tool_call (one row per call; phase settled = its result is recorded)'; sqlite3 -header \"\$DB\" 'SELECT run_id, tool_call_id, name, phase, restarts FROM h_tool_call ORDER BY rowid'
    echo; echo '## tool results in the transcript, per call id (must be 1 each)'
    sqlite3 \"\$DB\" \"SELECT 'call_e2e_note', COUNT(*) FROM h_entry WHERE body LIKE '%toolResult%' AND body LIKE '%call_e2e_note%' UNION ALL SELECT 'call_e2e_search', COUNT(*) FROM h_entry WHERE body LIKE '%toolResult%' AND body LIKE '%call_e2e_search%'\"
    echo; echo '## research (round 5): tool results per call id (must be 1 each), web calls in the trace, report notes (must be 1)'
    sqlite3 \"\$DB\" \"SELECT 'call_r5_search', COUNT(*) FROM h_entry WHERE body LIKE '%toolResult%' AND body LIKE '%call_r5_search%' UNION ALL SELECT 'call_r5_fetch', COUNT(*) FROM h_entry WHERE body LIKE '%toolResult%' AND body LIKE '%call_r5_fetch%' UNION ALL SELECT 'call_r5_report', COUNT(*) FROM h_entry WHERE body LIKE '%toolResult%' AND body LIKE '%call_r5_report%'\"
    echo \"WEB search start: \$(grep -c 'WEB search start' /tmp/anethi-presence-e2e/$tag/trace.log 2>/dev/null)  (completed searches are never repeated: 1)\"
    echo \"WEB fetch start: \$(grep -c 'WEB fetch start' /tmp/anethi-presence-e2e/$tag/trace.log 2>/dev/null)  cancelled by pause: \$(grep -c 'WEB fetch cancelled' /tmp/anethi-presence-e2e/$tag/trace.log 2>/dev/null)  done: \$(grep -c 'WEB fetch done' /tmp/anethi-presence-e2e/$tag/trace.log 2>/dev/null)\"
    # Counted in the notes table itself (a .dump grep also counts the full-text index row of the same note).
    find \"\$DATA/Library\" -name '*.sqlite' -not -path '*Harness*' 2>/dev/null | while IFS= read -r v; do
      n=\$(sqlite3 \"\$v\" \"SELECT COUNT(*) FROM memories WHERE json LIKE '%康冠科技调研报告%'\" 2>/dev/null) || continue
      [ \"\$n\" = 1 ] && ok=OK || ok=FAIL
      [ -n \"\$n\" ] && [ \"\$n\" != 0 ] && echo \"\$(basename \"\$v\") report notes in memories: \$n (must be 1) \$ok\"
    done
    echo; echo '## h_queue (redirect / follow-up)'; sqlite3 -header \"\$DB\" 'SELECT kind, request_id, delivered_entry_id IS NOT NULL AS delivered FROM h_queue'
    echo; echo '## notes the write tool created (memory vault; must be 1 for the pause/kill and network tests, 0 for the research tests)'
    find \"\$DATA/Library\" -name '*.sqlite' -not -path '*Harness*' 2>/dev/null | while IFS= read -r v; do
      n=\$(sqlite3 \"\$v\" \"SELECT COUNT(*) FROM memories WHERE json LIKE '%E2E check: the weekly plan is ready%'\" 2>/dev/null) || continue
      echo \"\$(basename \"\$v\") weekly-plan notes in memories: \$n\"
    done
  } > /tmp/anethi-presence-e2e/$tag/journal.txt 2>&1
  true"
scp -q "${ANETHI_MAC:-mac}:/tmp/anethi-presence-e2e/$tag/*" "$out/" || true
echo "evidence: $out"; ls "$out"
grep -E 'Test Case .* (passed|failed)|TEST (SUCCEEDED|FAILED)' "$out/xcodebuild.txt" | tail -5 || true
