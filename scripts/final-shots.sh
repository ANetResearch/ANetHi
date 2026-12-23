#!/usr/bin/env bash
# UX v4 最终截图矩阵（规格 12.4）：scripts/final-shots.sh [en-light|key|all]   先 export ANETHI_REMOTE_DIR/ANETHI_SIM 并 run-sim。
# 输出 artifacts/ux-v4/final/<scene>[.tag].<en|zh>.<light|dark>.png
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
S="$ROOT/scripts/shots.sh"
shot() { local tag="" ; [[ "$1" == tag=* ]] && { tag=${1#tag=}; shift; }; ANETHI_SHOT_TAG="$tag" "$S" final "$@" >/dev/null 2>&1 && echo "ok $*" || echo "FAIL $*"; }
mode=${1:-all}
T="-HiFixture typical-day"; A="-HiFixture ask-3-sources"
if [[ $mode != key ]]; then
 for l in en; do
  shot first-run $l light -HiFixture empty
  shot returning $l light -HiFixture returning
  shot kept-trace $l light $T
  shot typing $l light $A
  shot typing-keyboard-3lines $l light $A
  shot recording-live $l light $T
  shot recording-long-60s $l light $T -HiLiveScript long-60s-en
  shot recording-release-handoff $l light $T -HiPause handoff:0.5
  shot asking-thinking $l light $A
  shot ask-streaming $l light $A -HiPause stream:0.5
  shot ask-done $l light $A
  shot ask-sources-open $l light $A
  shot tag=preview ask-marker-preview $l light $A -HiDrawer marker:2
  shot source-drawer $l light $A -HiDrawer source:2
  shot source-drawer-deleted $l light -HiFixture ask-deleted-source -HiDrawer source:2
  shot what-was-sent $l light -HiFixture ask-with-redactions -HiDrawer sent
  shot answer-actions-menu $l light $A
  shot ask-long $l light -HiFixture ask-long
  shot ask-offline $l light -HiFixture ask-offline
  shot ask-failed $l light -HiFixture ask-failed
  shot ask-none $l light -HiFixture ask-none
  shot approval-low $l light -HiFixture approval-low
  shot approval-high $l light -HiFixture approval-high
  shot approval-queue-3 $l light -HiFixture approval-queue-3
  shot approval-hold-50 $l light -HiFixture approval-high -HiPause hold-approve:0.5
  shot approval-during-recording $l light $T
  shot approval-while-asking $l light $A
  shot task-draft $l light -HiFixture task-draft
  shot task-queued-unpaired $l light -HiFixture task-queued-unpaired
  shot mic-denied $l light -HiFixture mic-denied
  shot trace-peek $l light $A -HiDrawer peek:last
  shot trace-peek-coalesced $l light -HiFixture burst-screenshots -HiDrawer peek:last
  shot send-override-menu $l light $T
  shot attach-menu $l light $T
  shot tab-home $l light $T
  shot home-tasks $l light -HiInboxFake
  shot tab-memory $l light $T
  shot tab-anet $l light -HiFixture agents-3 -HiPaired 1
  shot tab-anet-unpaired $l light -HiFixture tasks-unpaired
  shot tab-pushed $l light -HiFixture tasks-mixed
  shot menu-approvals-badge $l light -HiFixture approvals-history -HiPaired 1
  shot language-switch $l light $T -HiLangSwitch en,zh
  shot toast-approval-review $l light -HiFixture approvals-history -HiPaired 1
  shot page-memory $l light $T
  shot page-memory-six-months $l light -HiFixture six-months
  shot memory-row-menu $l light $T
  shot calendar-drawer $l light -HiFixture six-months
  shot search-drawer $l light -HiFixture six-months
  shot search-ask-instead $l light -HiFixture six-months
  shot search-empty $l light -HiFixture six-months
  shot page-insights $l light -HiFixture insights-full
  shot page-tasks $l light -HiFixture tasks-mixed
  shot task-drawer $l light -HiFixture tasks-mixed
  shot page-tasks-unpaired $l light -HiFixture tasks-unpaired
  shot page-approvals $l light -HiFixture approvals-history -HiPaired 1
  shot page-approvals-empty $l light -HiFixture empty
  shot page-agents $l light -HiFixture agents-3
  shot agent-drawer-trust $l light -HiFixture agents-3
  shot trust-confirm-t2 $l light -HiFixture agents-3
  shot trust-t3-scope $l light -HiFixture agents-3
  shot page-settings $l light -HiFixture storage-1_2gb
  shot settings-about-licences $l light -HiFixture storage-1_2gb
  shot pair-drawer $l light -HiFixture tasks-unpaired
  shot pair-error-shake $l light -HiFixture tasks-unpaired
 done
fi
if [[ $mode != en-light ]]; then
 for m in dark; do
  shot returning en $m -HiFixture returning
  shot ask-sources-open en $m $A
  shot recording-live en $m $T
  shot tab-anet en $m -HiFixture agents-3 -HiPaired 1
  shot page-memory en $m $T
  shot page-settings en $m -HiFixture storage-1_2gb
  shot approval-high en $m -HiFixture approval-high
  shot page-insights en $m -HiFixture insights-full
 done
 for s in returning:-HiFixture:returning ask-sources-open:-HiFixture:ask-3-sources recording-live:-HiFixture:typical-day tab-home:-HiFixture:typical-day page-memory:-HiFixture:typical-day page-settings:-HiFixture:storage-1_2gb approval-high:-HiFixture:approval-high page-insights:-HiFixture:insights-full; do
  IFS=: read -r sc a b <<<"$s"; shot $sc zh-Hans light $a $b
 done
fi
