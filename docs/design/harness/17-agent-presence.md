# 17 - Agent presence: Live Activity and Dynamic Island for a resident agent run

Status: widget-extension side implemented and verified in the simulator as far as the headless simulator allows (section 9). App-side wiring (starting, updating and ending the activity, the controller behind Pause / Resume / Stop, the `hi://run/<id>` route) is the next phase (section 8).
Authority for API availability: Xcode 27.2 SDK (`iPhoneOS27.2.sdk`) headers and `.swiftinterface` files, cited inline. Items marked [DOC] are Apple documentation or WWDC guidance that is not in the headers and was not re-verified here.

## 1. What it is

One Live Activity per agent run: `AgentPresenceAttributes` (`Shared/AgentPresence.swift`), rendered by `AgentPresenceLiveActivity` (`Extensions/Widgets/HiPresenceActivity.swift`) with views in `Shared/PresenceViews.swift` (shared with the DEBUG gallery, so the gallery shows what ships). It answers four questions at a glance: is Hi working for me, what on, where is it running, does it need me. It never claims to run forever: the *place* line says whether work is on the phone, in granted background time, on another ANet computer, or saved and waiting (spec 13 section 0; owner requirement 2).

## 2. States (closed set)

| state | glyph (Lucide, 16 pt) | meaning | controls offered | island relevance |
| --- | --- | --- | --- | --- |
| thinking | brain | model call in flight, nothing visible yet | Pause, Stop | 0.6 |
| working | loader-circle | a tool / step is executing | Pause, Stop | 0.6 |
| delegating | network | handed to another ANet agent, result pending | Pause, Stop (if the run supports it) | 0.6 |
| waiting | hourglass | waiting for a peer, a network, or a timer, not for the person | Pause, Stop | 0.4 |
| needsAttention | circle-alert + 6 pt accent dot | something is waiting for the person (approval, question, error that needs a choice) | Deny / Allow once (approval, risk 0-1), Open Hi (risk 2), Stop | 1.0 |
| paused | pause | person paused it; checkpoint saved | Resume, Stop | 0.4 |
| completed | circle-check | done | none (tap opens the run) | 0.2 |
| failed | circle-x | stopped with an error; checkpoint kept, can be resumed | none (tap opens the run) | 0.2 |

`PresenceControls` (pause / resume / stop) in the content state masks the buttons per run ("where supported"). `PresenceState` is the single table in code; `PresenceTests` pins it.

## 3. Presentations

- **Lock screen / banner** (`PresenceLockView`): smiley 24 pt top-left, task title (14, medium) and step line (14, muted, 2 lines) beside it, state badge (glyph + mono label) top-right, hairline progress with `done/total`, then place line and controls on one line (controls drop under the place line when they do not fit: `ViewThatFits`). Measured about 150 pt tall (Live Activity lock cards are capped around 160 pt [DOC]). Background `Color.anet.surface` (brand Light Background in light, Near Black in dark).
- **Compact**: leading = smiley, trailing = one state glyph (16 pt, no text). Needs attention puts the accent dot before the glyph.
- **Minimal**: smiley only. Needs attention is carried by `DynamicIsland.keylineTint(accentRed)` (`WidgetKit.swiftinterface`, `DynamicIsland.keylineTint(_:)`), the only way to say it there without crowding the mark.
- **Expanded**: leading smiley (28 pt), trailing state badge, bottom region = task, step, hairline progress, place, controls (`DynamicIslandExpandedRegion(.bottom)`).
- Tap anywhere that is not a button: `widgetURL` and `DynamicIsland.widgetURL` = `hi://run/<runID>` (`ContentState.deepLink`; scheme `hi` is registered in `project.yml`, handling is app-side).
- Stale (`ActivityViewContext.isStale`, driven by the `staleDate` the app sets): the place line becomes "Last update <time>" so a card that the app stopped updating (suspended, killed) does not look live.

### The smiley and the 24 pt rule

Asset: `Assets/Brand.xcassets/AnetSmiley.imageset/anet-smiley-dark.svg`, byte-identical to `anet-ref/brand/anet-smiley-dark.svg` (sha256 `d1fb180d...53ee`, pinned in `PresenceTests`), single universal scale, `preserves-vector-representation`. One catalog, compiled into both the app and `HiWidgets` (`project.yml`). The dark-face file is used on every background (brand.html).

`AnetSmiley(size:clearSpace:)` has no colour, rotation, scale, shadow or animation parameter, asserts `size >= 24`, keeps the SVG aspect 1194:1210, and `clearSpace: true` adds a 1/4-width margin to the layout frame.

Compact and minimal use **24 pt**, the brand minimum, not less. The Dynamic Island pill is 37 pt high, so a 24.3 pt-high mark leaves 6.3 pt above and below, which is 1/4 of the 24 pt width (6 pt): the clear-space rule is met by the pill itself (hence `clearSpace: false` there). Nothing in the compact design forces < 24 pt. The minimal circle (about 37 pt) holds the same 24 pt mark. Not verified on a device (section 9): the system's own padding inside compact regions.

## 4. Motion and colour (what a Live Activity allows)

Live Activities do not honour custom SwiftUI animation curves; the system animates content changes with its own transition [DOC: "Displaying live data with Live Activities" / WWDC23 "Meet ActivityKit"]. Therefore:

- Allowed and used: `contentTransition(.opacity)` on the state word and step line, `contentTransition(.numericText())` on `done/total`, `.id(state)` + `.transition(.opacity)` on the state glyph / badge. Those are the surrounding UI.
- Never on the smiley: no `.id`, no transition, no scale, rotation, offset, blur, shadow, tint. It is the constant on the card.
- No loops. "Working" is a state, not a spinner animation. `loader-circle` is drawn static. Reduce Motion needs no special case because nothing custom moves.
- Colour: ink ladder only (`Color.sh.*`). Interface red `Color.anet.accentRed` (#E60000) appears only for needsAttention: a 6 pt dot beside the glyph / label, and the island keyline. The logo red (#E93024) lives only inside the SVG; `Color.anet.logoRed` exists as a token for completeness but no view uses it, and `accentRed` is never used on the mark. The island content is forced to the dark scheme (`presenceIsland()`) because the island is always black.

## 5. Content contract and the 4 KB limit

`ContentState`: `state`, `taskTitle` (64 chars / 200 bytes), `stepLine` (96 / 300), `progress` (`done`, `total`, optional), `place` (`kind` phone / background / remote / suspended + optional name, 32 chars / 96 bytes), `runID` (64 bytes), `updatedAt`, `controls`, `approvalID?`, `risk`. Attributes: `startedAt`, `agent?`. Text is the agent's own, already localised and already redacted by the app; labels ("Thinking", "On this iPhone", ...) are looked up in the extension catalog (`hiL`), so an in-app language switch re-renders them.

ActivityKit refuses attributes + state above 4096 bytes [DOC; not stated in the headers]. The initialiser clips by characters *and* UTF-8 bytes (a family emoji is 25 bytes, so a character cap alone would not bound it; found by `worstCaseStaysUnderBudget`). Worst case with 200-character CJK and emoji inputs encodes to well under 2 KB (test asserts < 2048).

`ActivityContent` (`ActivityKit.swiftinterface`: `ActivityContent.init(state:staleDate:relevanceScore:)`): the app sets `staleDate` to about 5 minutes after the last time the run was known live (so a suspended phone shows the stale line) and `relevanceScore = state.relevance` (needsAttention 1.0 wins the compact island when several activities compete).

## 6. Place: the four things the owner asked to distinguish

| place.kind | where | typical state(s) | label |
| --- | --- | --- | --- |
| phone | app process, app on screen | thinking, working | On this iPhone |
| background | app process, running on granted background time (`BGContinuedProcessingTask`, grace period) | working, thinking | In the background |
| remote | an authorised ANet agent on another computer; `name` | delegating, waiting | On <name> |
| suspended | nothing executes; checkpoint saved; resumes on the next wake or when the person opens / resumes | paused, waiting, failed | Saved, resumes later |

When local execution ends (continued task expiry, grace expiry) the app moves the card to `suspended` (or `delegating` if an eligible step was handed off) before iOS suspends the process, and sets `staleDate`. Nothing implies the agent keeps running.

## 7. Relation to the existing `AgentLiveActivity` and to `BGContinuedProcessingTask`

**AgentLiveActivity (approvals, T3 revoke).** Kept, unchanged. Folding it in is not clearly better now: it carries the autopilot countdown and Revoke and is the reviewed approval path. The presence card covers the same ground for a harness run (needsAttention with `approvalID` and `risk` offers Deny / Allow once for risk 0-1 through the existing `ApprovalDecisionIntent`; risk 2 gets "Open Hi to review", same rule as before). Rule for the app phase: per run at most one card. `LiveActivityBridge.reconcile` skips a task whose run has a presence activity; `AgentLiveActivity` remains for non-harness tasks and is deleted once every task runs through the harness.

**BGContinuedProcessingTask.** The old rule in spec 13 ("do not also start our own Live Activity for the same continued run") is superseded by the owner requirement. Research result: the headers say continued tasks "will present UI while in progress" and `-[BGContinuedProcessingTask updateTitle:subtitle:]` updates "the live activity displayed to the user" (`BackgroundTasks.framework/Headers/BGTask.h`, `BGContinuedProcessingTaskRequest` in `BGTaskRequest.h`). So the system owns a second, system-drawn Live Activity-style card for the same run, and there is no API in the iOS 27.2 SDK to disable it or to attach our activity to it. Both surfaces would therefore appear (two lock-screen cards; two minimal bubbles in the island). Reconciliation designed:

1. Our presence activity is the primary surface and always exists for a run (owner requirement).
2. While a continued task runs, the app mirrors into the system card: `updateTitle(taskTitle, stepLine)` and `progress.completedUnitCount/totalUnitCount = done/total`, so the two cards never disagree.
3. `relevanceScore` makes ours (or Needs attention) the compact island when the two compete.
4. Fallback switch if the first device test shows two cards is unacceptable: `LiveActivityBridge.setAgentSuppressed(true)` style hook for presence while a continued task is active (the system card then stands alone, and ours returns when it ends). The switch is one boolean in the app phase; the views need no change.
Which of these is right depends on how the system card actually looks on a device with both present: not verifiable in the simulator (spec 13 section 9: continued processing is unreliable there). Decision deferred to the first device run.

## 8. App-side wiring (next phase)

1. A `PresenceCoordinator` that owns `Activity<AgentPresenceAttributes>` per runID: `request` on run start (only when paired and `ActivityAuthorizationInfo().areActivitiesEnabled`), `update` on kernel state change (coalesce to one update per state change, never per token; budget [DOC]), `end(.after(date))` for completed / failed (keep the card ~4 h on the lock screen), end on stop.
2. Map the kernel to `PresenceState` and `PresencePlace` (section 6) and progress from the plan.
3. Implement `AgentPresenceControlling` (pause / resume / stop through the run's checkpointed control row) and assign it to `HiRuntime.shared.presence` at launch; until then the buttons are no-ops.
4. Handle `hi://run/<id>` in `onOpenURL` (the `anethi` handler stays), route to the run in the Stage.
5. Reconcile with `BGContinuedProcessingTask` (section 7) and with `AgentLiveActivity`.
6. On launch, end orphaned presence activities with no live run (same as `endOrphanedRecordings`).
7. Push updates (APNs `liveactivity`) later; `pushType: nil` for now.

## 9. Verification status and gaps

Verified by running: build for the simulator and for the device SDK (`check-device`), `ANetHiTests` (PresenceTests: contract, budget, clipping, state table, controls, asset hash, geometry, copy en + zh-Hans in both catalogs, intents reach the controller), HiDesign tests (BrandTokensTests), lint-ui / lint-icons / lint-copy. Gallery screenshots (`-HiFixture gallery-island`) of every state in lock (light and dark cards), compact, minimal, expanded: `artifacts/presence/`. ActivityKit accepted `Activity.request` for the new attributes in the simulator and the activity stayed `active` across an app relaunch (`PRESENCE existing activities=[...:active]` in the debug log).

Not verified: how the real system island and lock screen draw the activity. The headless simulator on the Mac does not draw the Dynamic Island or the lock screen in `simctl io screenshot`, and `Simulator.app` could not be started over SSH, so no real-island screenshot exists. Everything about the exact compact region padding, the system minimal circle, keyline rendering, the system's default content animation, and the second system card of `BGContinuedProcessingTask` needs a device. Also not done: `supplementalActivityFamilies([.small])` (Watch / CarPlay small layout, iOS 18 API in `WidgetKit.swiftinterface`): the small family would show the large lock layout.
