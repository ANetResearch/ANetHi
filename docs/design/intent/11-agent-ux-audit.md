# 11 · Agent UX audit: can the owner discover, start, watch, approve and stop agent work?

Date 2026-12-03. Stream AGENT-UX, branch `jev/agentux` (based on `harness/resident-node`). Contract: `00-spec.md` section 11.
Evidence: `artifacts/agentux/before/` (428 pt, iPhone 14 Plus simulator, en and zh-Hans, light) and `artifacts/agentux/after/`.

## Answer to the owner's question

"Am I just not using it deeply enough?" No. The local agent could not be used at all, and ANet was only visible after a long chain of setup. There was nothing for a deeper use to find:

- The on-phone pi kernel (`HarnessKernel`, `HiAgentCore`) ran only tasks that arrive from a paired computer over ANet (`InboundTaskRouter.accept` -> `engine.submit(origin: .peer)`). No UI code path called `engine.submit` with `origin: .user`.
- The kernel was only built when the "Reach this phone from my computer" switch (`harness.enabled`, off by default) was on: `HarnessHost.runtime()` returns nil otherwise.
- "Hand to agent" (`NoteSession.handToAgent`) never ran anything on the phone. It drafts an ANet task for a computer, and it only appears in the long-press send menu, and only when a hub exists.

## Every path, as found (before)

| Verb | Path found | What the owner sees | Verdict |
|---|---|---|---|
| Discover | Menu > Agents | Empty state "No agents yet. Agents you pair appear here." With nothing paired the page says nothing about the phone's own agent (`before/page-agents.empty.*`) | P0 |
| Discover | Home | Nothing. No hint that tasks exist; the send menu items Keep / Ask only (`before/send-override-menu.*`) | P0 |
| Start (phone) | none | No path | P0 |
| Start (computer) | long-press send > "Hand to agent" | Drafts a task and shows a Send/Edit notice. Hidden behind a long press, named "agent" without saying where it runs (`before/send-override-menu.en`) | P1 |
| Watch (phone) | none | A local run had no card; the only trace was a hidden pseudo task `hrun_*` (filtered from the Tasks list) | P0 |
| Watch (computer) | Tasks page; Stage notice | Rows say "For Mac mini". Works, but not marked as computer vs phone because there was only one place | P2 |
| Approve | Stage approval occupant; Approvals page | Works for ANet and (when a local run existed) for local. Summary read "Allow Hi to run capture_note": an internal tool name | P1 |
| Answer a question | none | The `ask` tool parks the run and emits `needsInput`; no UI delivered the answer (`HarnessKernel.deliverAnswer` unwired, noted in `pr-body.md`) | P1 |
| Stop | Task drawer "Cancel" (ANet only) | No stop for a local run | P0 |
| Come back later | none | `BGContinuedProcessingTask` controller built, not wired ("Run action not wired", `pr-body.md`); no background time requested for a local run | P1 |

## Findings, ranked

### P0 (the feature is not reachable)

1. **No way to start a local run.** Fixed: `NoteSession.startTask(_:place:context:)` -> `LocalAgent.start` -> `engine.submit(HarnessInput(origin: .user))`. Long-press send menu now has "Do it on this phone" and "Send to computer".
2. **The local agent needed the ANet switch.** `HarnessHost.runtime()` gates on `harness.enabled`. Fixed: one shared kernel `HarnessHost.kernelEngine`, built on first use, independent of the switch; the node assembly reuses it. The approval observer now always targets that kernel, so approving a local-run approval works with the switch off.
3. **Nothing to watch.** Fixed: Stage run card (task in the owner's words, one live step line with humanised tool names, result with Keep and Copy, Stop). New `StageOccupant.run`, arbitrated like an approval or recording: an active run is not pushed away by Keep, Ask yields to approvals and returns after them.
4. **The Agents page did not say the phone has an agent.** Fixed: two sections, "On this phone" (what it can do in one line, ready / needs a model, default trust, recent runs, one sentence on what happens when you give it a task) and "Your computers" (ANet, pairing, one sentence).
5. **No Stop.** Fixed: Stop on the card and in the run drawer; `cancelTask` answers "stopped before any effect" from what the kernel reported (reading tools are not effects).

### P1 (works but misleads or loses work)

6. **Unset agent trust read as T0 (look only).** `AgentTrust.level(for:)` returned 0 for an agent whose level was never set, so every new agent showed a "T0" badge and `handToAgent` created drafts with trust 0, while the UI's own default is T1 ("ask every step"). Fixed: unset = T1.
7. **Approval text was a tool name.** "Allow Hi to run capture_note" -> "Allow Hi to save a note to memory" (`HiToolSet.phrase(for:)`). Approvals page marks approvals that belong to the phone's agent ("On this phone").
8. **`ask` had no answer path.** The run card shows the question; the owner's next send is the answer (`NoteSession.send` hands it to `LocalAgent.answer` -> `HarnessKernel.deliverAnswer`). The intent router's `reply` mode can reuse `answerRun`.
9. **Background.** A run now holds a `beginBackgroundTask`; on expiry the kernel is quiesced (parks at its checkpoint, not a failure) and the run continues when the app is active again (`scenePhaseChanged`). A relaunch restores unfinished runs from the journal (`LocalAgent.resume`).
10. **Tasks page showed ANet only.** Fixed: local runs and ANet tasks in one list, each with a Phone / Computer mark; local rows open a run drawer.

### P2

11. The Agents page row for this phone's node ("This phone" under harness-on) read like the local agent. It is now under "Your computers" with the label that matches what it does (the ANet node).
12. The unpaired alert on the Tasks page (about ANet) still shows when only local runs exist. Left as is; it is true.
13. `BGContinuedProcessingTask` for a local run is not wired (see gaps in the stream report). The simulator cannot grant it, so it cannot be verified here.

## What happens now, in the owner's words

Hold the send button after typing a task and choose "Do it on this phone": the Stage shows the task, a line such as "Searching your notes", and Stop. Anything that writes asks first (the normal approval screen, red dot only when it waits). When it finishes the answer is on the Stage with Keep and Copy. The same run is in Tasks (marked Phone) and in Agents > On this phone.

## Trust and taint decisions

- Own runs use the "This phone" default trust (Agents > Hi on this phone), capped at T2. T3 needs Face ID per task and is never a default. The kernel then applies its own policy (`PolicyEngine`, `effective trust = min(cap, run task trust)`).
- A run that carries attachment text (OCR) is `tainted`: screenshot text is data, so every tool with a side effect asks first.
