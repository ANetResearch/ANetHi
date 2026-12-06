# 17 - Agent presence: a persistent agent, honest background execution, Dynamic Island

Status: kernel controls (section 11) and the app wiring (section 14, phase 2, branch `p2/wire`) are implemented and unit-tested; phase 2b (branch `p2b/presence`, section 14.8) adds the two-tap Stop, in-app Pause and redirect, and a simulator end-to-end run with the real kernel, journal and Live Activity (pause, kill, relaunch, resume; network loss). Nothing here has run on a device yet (section 9.1 is the device checklist). Delegation hand-off is NOT implemented (section 14.6). The widget-extension views written in parallel by the UI worker are Appendix A at the end of this file.
Scope: iOS 26 deployment target (`project.yml:5`), checked against the Xcode 27.2 / iPhoneOS 27.2 SDK on the Mac.
Supersedes one rule of doc 13: "do not also start our own Live Activity for the same continued run" (13 s2.6) is replaced by section 9 below. Everything else in doc 13 stands.

## 0. Claim tags and sources

Every factual claim carries `[verified: source]` (read in a primary source during this work) or `[unverified]` (memory, secondary reports, or not testable here).
Sources used:

- SDK = `iPhoneOS27.2.sdk` on the Mac (`ssh mac; xcrun --show-sdk-path --sdk iphoneos`, Xcode 27.2, build 27B52). Headers: `BackgroundTasks.framework/Headers/{BGTask,BGTaskRequest,BGTaskScheduler}.h`. Swift interfaces: `ActivityKit.framework/Modules/ActivityKit.swiftmodule/arm64e-apple-ios.swiftinterface`, `WidgetKit...swiftinterface`, `AppIntents...swiftinterface`.
- DOC = Apple documentation pages fetched on 2026-12-03 as `developer.apple.com/tutorials/data/documentation/<path>.json` through the Mac proxy (`HTTPS_PROXY=http://127.0.0.1:1087`; port 1089 named in the task is not listening, 1087 is the xray HTTP port). Pages: `backgroundtasks/{bgcontinuedprocessingtask, bgcontinuedprocessingtaskrequest, bgtaskscheduler, performing-long-running-tasks-on-ios-and-ipados}`, `activitykit/{displaying-live-data-with-live-activities, starting-and-updating-live-activities-with-activitykit-push-notifications, activitycontent, activity}`, `appintents/liveactivityintent`, `widgetkit/{adding-interactivity-to-widgets-and-live-activities, animating-data-updates-in-widgets-and-live-activities, linking-to-specific-app-scenes-from-your-widget-or-live-activity}`, `design/human-interface-guidelines/live-activities` (HIG).
- WWDC25-227 = transcript of "Finish tasks in the background" (`developer.apple.com/videos/play/wwdc2025/227/`).
- BRAND = `/data/projs/anet-ref/brand/{brand.html, anet-brand-colors.md, anet-smiley-dark.svg, anet-smiley-light.svg, smiley.py}`.
- CODE = this repository at `jev/presence` (cited by path and symbol).

Limits of the research: the Mac has only the iOS 27.2 SDK and simulator runtime (`xcodebuild -showsdks` lists no iOS 26) [verified: xcodebuild -showsdks], so iOS 26 behaviour cannot be exercised here and an SDK header diff 26 -> 27 is not possible. No device was used. Nothing below about how the system draws its own UI was observed on a screen.

## 1. What iOS allows (the facts the design stands on)

### 1.1 BGContinuedProcessingTask

- iOS 26.0+, user-initiated, "must report progress via NSProgressReporting", "subject to expiration based on changing system conditions and user input. Tasks that appear stalled may be forcibly expired" [verified: SDK BGTask.h:121-128].
- Starts in the foreground and only in response to an action such as a button tap; can use network and CPU in the background, GPU on supported devices [verified: DOC performing-long-running-tasks].
- The system shows the task in "a Live Activity"; the person can cancel it there; cancel invokes the task's expiration handler; otherwise the completion handler gets success [verified: DOC bgcontinuedprocessingtask, performing-long-running-tasks]. BGTask.h:136 says `updateTitle:subtitle:` updates "the live activity displayed to the user" [verified: SDK BGTask.h:136].
- Whether that Live Activity sits in the Dynamic Island, only on the Lock Screen, or both, and how it coexists with an app's own Live Activity, is not stated anywhere I could read [unverified]. WWDC25-227 says the Journal export shows progress "through the system UI" and that on completion "the system briefly updates, then automatically dismisses the UI" [verified: WWDC25-227].
- The system cancels running tasks when the person closes the app in the app switcher, with no indication to the app [verified: DOC performing-long-running-tasks, note]. Queued requests are cancelled the same way [verified: SDK BGTaskRequest.h:110-112].
- Tasks that report no progress "will be expired"; if progress is slower than expected "the system will prompt the initiator, asking if they want the work to continue"; a task must call `setTaskCompleted` [verified: WWDC25-227].
- Submission: `BGContinuedProcessingTaskRequest(identifier:title:subtitle:)` is created "on behalf of the currently foregrounded app"; `earliestBeginDate` is ignored in favour of now; the identifier uses wildcard notation `<bundle>.<context>.*` [verified: SDK BGTaskRequest.h:155-164]. `strategy` default `.queue`, `.fail` fails the submit when there is no room or the system is under load [verified: SDK BGTaskRequest.h:106-114, 145-148]. Error codes: `notPermitted` (also for unavailable resources or a denied user), `tooManyPendingTaskRequests`, `unavailable`, `immediateRunIneligible` (strategy `.fail` only) [verified: SDK BGTaskScheduler.h:24-56].
- Registration of a continued-processing handler is exempt from "before launch finishes" and may happen when the intent is expressed; registering the same identifier twice kills the app [verified: SDK BGTaskScheduler.h:80-90, WWDC25-227].
- Priority: lower in the background, boosted on return to the foreground [verified: WWDC25-227].
- Time limit: not stated by Apple [verified: absent from DOC and SDK]. Doc 13 s2.3 reports forum threads about unpredictable expiry and an iOS 26 handler regression [unverified].
- iOS 27 delta seen in the SDK: `submitTaskRequest:error:` (Swift `submit(_:)`) is deprecated at 27.0 and replaced by `submitTaskRequest(_:completionHandler:)` / `try await submitTaskRequest(_:)`, "do not call from the main thread", completion on an arbitrary queue after an arbitrary delay [verified: SDK BGTaskScheduler.h:106-146]. No other change to `BGContinuedProcessingTask*` is visible in the 27.2 headers (class still `API_AVAILABLE(ios(26.0))`) [verified: SDK BGTask.h:127]. `ContinuedRunController.start` still calls the deprecated `submit` (CODE `App/Sources/Harness/ContinuedRunController.swift`); the next phase must move to the async call behind `#available(iOS 27, *)`.
- Limits for the other task types: one pending refresh task and ten processing tasks [verified: SDK BGTaskScheduler.h:99-100].

### 1.2 ActivityKit and Live Activities

- Active up to 8 h; the Dynamic Island entry is removed at once at the limit, the Lock Screen entry stays up to 4 h more (12 h in total) [verified: DOC displaying-live-data]. After `end`, default dismissal is up to 4 h; `.immediate`, `.after(date)` within the 4 h window [verified: DOC; SDK ActivityKit.swiftinterface:455-459].
- Static plus dynamic data, including updates and push payloads, must not exceed 4 KB combined [verified: DOC displaying-live-data, important note]. `ActivityAuthorizationError.attributesTooLarge`, `.globalMaximumExceeded`, `.targetMaximumExceeded`, `.denied`, `.visibility` exist [verified: SDK ActivityKit.swiftinterface:560-575]. The number of simultaneous activities per app and device "may depend on a variety of factors" and scheduled ones count [verified: DOC displaying-live-data]. A device shows one activity in compact form; with several apps, minimal form (up to three) or reduced-width compact [verified: HIG].
- Lock Screen / expanded presentation: system may truncate above 160 pt; height range 84-160 pt [verified: DOC; HIG iOS dimensions]. iPhone 393 x 852: compact element 52.33 x 36.67, minimal 36.67-45 x 36.67, expanded 371 x 84-160, limited width 28 x 28 [verified: HIG Specifications]. Dynamic Island background is opaque black and cannot be customised; Lock Screen background can be [verified: HIG Choosing colors].
- Images: "image assets for a Live Activity [must be] smaller or equal to the size of the presentation"; a larger asset "might fail to start the Live Activity" [verified: DOC displaying-live-data]. A Live Activity "can't access the network or receive location updates" and runs in its own sandbox [verified: DOC].
- Start: normally only while the app is in the foreground; update and end are allowed while the app runs in the background (the doc names BackgroundTasks); a `LiveActivityIntent` may start one from the background [verified: DOC displaying-live-data]. A scheduled start exists from iOS 26.0 (`request(..., style:, alertConfiguration:, start:)`, needs an alert) [verified: SDK ActivityKit.swiftinterface:62-68; DOC]. `ActivityStyle.transient` request from iOS 18.0 ends when the device locks or the island collapses [verified: SDK :55-61; DOC].
- `ActivityContent(state:staleDate:relevanceScore:)`: `staleDate` flips `activityState` to `.stale` and `context.isStale` to true; `relevanceScore` picks which of an app's activities shows in the island and the Lock Screen order, equal scores favour the first started [verified: SDK :408-412; DOC]. States: `pending, active, ended, dismissed, stale` [verified: SDK :379-395].
- Alerts: `update(_:alertConfiguration:)` shows the expanded island (or a banner on devices without an island) and plays the sound; HIG: alert only for essential updates and do not pair with a push for the same update [verified: DOC; HIG].
- Update budget for local `Activity.update`: not documented [verified: absent]; HIG: "Update a Live Activity only when new content is available" [verified: HIG]. Budget for ActivityKit pushes exists and is not published as a number; priority 5 does not count against it, priority 10 does; `NSSupportsLiveActivitiesFrequentUpdates` raises it and the person can turn it off (`frequentPushesEnabled`) [verified: DOC starting-and-updating].
- Animation: SwiftUI transitions `opacity, move(edge:), slide, push(from:)` and combinations, `contentTransition(_:)`, `transition(_:)`, `animation(_:value:)`, `numericText(countsDown:)` for timers; "maximum duration of two seconds"; no animation at all on an Always-On display with reduced luminance (check `isLuminanceReduced`); text changes blur-transition by default, absent views fade [verified: DOC animating-data-updates; HIG; DOC displaying-live-data]. The statement "system ignores animation modifiers" applies to iOS 16 and earlier [verified: DOC animating-data-updates]. `Transaction` is not available in Live Activities [verified: same page].
- Buttons and toggles may appear in the expanded and Lock Screen presentations, not in compact or minimal [verified: DOC adding-interactivity]. They need an App Intent; a `LiveActivityIntent` runs in the app's process (the system launches the process without opening the app); on a locked device buttons "are inactive and the system doesn't perform actions unless a person authenticates and unlocks"; in CarPlay they do nothing [verified: DOC adding-interactivity, liveactivityintent, displaying-live-data]. `LiveActivityIntent` is iOS 17.0; `LiveActivityStartingIntent` is deprecated at 17 [verified: SDK AppIntents.swiftinterface:16581-16590]. Intent time budget: [unverified] (doc 13 assumes about 30 s).
- Deep links: one `widgetURL(_:)` per hierarchy ("more than one: behaviour undefined") plus `Link` controls; `DynamicIsland` itself has `widgetURL` and `keylineTint` [verified: DOC linking-to-specific-app-scenes; SDK WidgetKit.swiftinterface:346-347]. The app already registers `hi://` and `anethi://` (CODE `project.yml:97-99`, comment "hi://run/<runID>: agent-presence Live Activity deep link").
- `isDynamicIslandLimitedInWidth` (landscape, many activities) exists only from iOS 27.0 [verified: SDK WidgetKit.swiftinterface:614-621]; `isActivityFullscreen` (StandBy) is available from 16.1, back-deployed before 17 [verified: SDK :412-428]. On iOS 26 the reduced width cannot be detected, only designed for (28 x 28).
- Remote: push-to-start token (`Activity.pushToStartToken`, iOS 17.2), update token per activity, `apns-push-type: liveactivity`, topic `<bundle>.push-type.liveactivity`, event `start|update|end`, `stale-date`, `relevance-score`, `dismissal-date`, payload within 4 KB [verified: SDK :127-141; DOC starting-and-updating].

### 1.3 What this phone has today

- Live Activity code: `App/Sources/LiveActivityBridge.swift` (recording activity and one `AgentActivityAttributes` activity per task, phases `running|approve`), widget side `Extensions/Widgets/HiLiveActivities.swift`, shared types `Shared/HiShared.swift` [verified: CODE]. `NSSupportsLiveActivities: true`; no push entitlement (`aps-environment`), no `NSSupportsLiveActivitiesFrequentUpdates` [verified: CODE project.yml, grep]. Interface of the new presence views: Appendix A.
- `BGTaskSchedulerPermittedIdentifiers` already has `chat.anet.hi.run.*`; `UIBackgroundModes: [audio, screen-capture, fetch, processing]` [verified: CODE project.yml:84-85].
- The raster mark in the app is `App/Resources/Assets.xcassets/AnetSmile.imageset/anet-smile.png`, whose red is documented as about `#F52717`, and `Color.sh.brand` is `#F52717` / `#FF3B2B` (`Packages/HiDesign/.../Theme/Tokens.swift:34`) [verified: CODE]. Neither is the official logo red `#E93024` or interface red `#E60000` (section 8.1). `scripts/check-red.py` detects `#F52717`-like pixels only (R >= 235, G 25-75) so it would not see either official red [verified: CODE].

## 2. Where a run executes: the place state machine

A run has a presence (what it is doing, section 3) and a place (where code runs). They are separate: a run can be `thinking` in `localForeground` or in `localWakeWindow`. The kernel knows presence; the app knows place. The pure table below is implemented as `ExecutionPlace` / `PlaceMachine.next` in `Packages/HiKit/Sources/HiCore/Agent/ExecutionPlace.swift` and tested row by row (`ExecutionPlaceTests`).

| Place | Meaning | Bound | Network | Who may start model requests / tools |
|---|---|---|---|---|
| `localForeground` | app on screen | none | yes | kernel, full speed |
| `localBackgroundContinued` | a user-started `BGContinuedProcessingTask` runs, app off screen | minutes, system decides [verified: 1.1] | yes [verified: DOC] | kernel, until expiry; progress must keep moving |
| `localWakeWindow` | grace period after backgrounding, `BGAppRefresh`, `BGProcessing`, intent, (future) silent push | seconds to tens of seconds [unverified] | yes | kernel until `Deadline`; no request with < 10 s left (`HarnessSchedule.minProviderTimeInRefresh`) |
| `delegatedRemote` | the rest runs on an authorized ANet agent | by the remote | phone only waits | nobody local; a drain is not execution |
| `suspendedCheckpointed` | nothing runs; everything is in `harness.sqlite` | until the next wake | no | nobody |
| `completed` / `failed` | terminal (`failed` includes the owner's Stop) | | | |

Transitions (event -> from -> to) and who raises the event:

| Event | Raised by | Transitions |
|---|---|---|
| `sceneActive` | SwiftUI `scenePhase == .active` (existing hook `ANetHiApp`) | any local or suspended -> `localForeground`; `delegatedRemote` stays |
| `sceneBackground(continuedTaskActive)` | scene `.background` (not `.inactive`: Face ID and system alerts make the scene inactive, doc 00 s4.1) | `localForeground` -> `localBackgroundContinued` if a continued task owns a run, else `localWakeWindow` (grace) |
| `continuedTaskStarted` | `BGTaskScheduler` handler call, after the owner's tap | `localForeground` unchanged (it takes over at the next `sceneBackground`) |
| `continuedTaskExpired` | expiration handler: system expiry, or Cancel in the system UI (the two cannot be told apart [verified: DOC]) | `localBackgroundContinued` -> `suspendedCheckpointed` |
| `wakeGranted` / `wakeEnded` | `BackgroundTaskCoordinator`, `WakeCoordinator`, intent | `suspendedCheckpointed` <-> `localWakeWindow` |
| `delegated` | `DelegationPolicy.decide == .delegate` and the handoff was accepted by the node | any local place -> `delegatedRemote` (never from `suspendedCheckpointed`: a handoff needs a live process) |
| `delegateReturned(sceneActive)` | inbound ANet result or failure mirrored into the kernel (signal `task:<ix>`) | `delegatedRemote` -> `localForeground` or `localWakeWindow` |
| `runFinished(success)` | kernel `HarnessEvent.runEnded` | any non-terminal -> `completed` / `failed` |

```
  sceneActive: any state except delegatedRemote ------------------------------> localForeground
  localForeground --sceneBackground(continued: false)--> localWakeWindow --wakeEnded--> suspendedCheckpointed
  localForeground --sceneBackground(continued: true)---> localBackgroundContinued --continuedTaskExpired--> suspendedCheckpointed
  suspendedCheckpointed --wakeGranted--> localWakeWindow
  any local place --delegated--> delegatedRemote --delegateReturned--> localForeground | localWakeWindow
  any non-terminal place --runFinished--> completed | failed
```

Rules that follow from iOS and are not negotiable:

1. Never assume indefinite background execution. `localForeground` is the only unbounded place; the others end on the system's schedule, so entering any of them must be paired with the next place already persisted (the journal is, by section 5).
2. On leaving a local place the app calls `engine.quiesce()` (cancels the request in flight, marks the run `quiesced`, no restart counted) before it returns control to iOS (existing: `WakeCoordinator`, `ContinuedRunController.expireNow`).
3. A system Cancel in the continued-task UI is treated as the owner's wish: the app calls `HarnessControl.pause(run)` right after the quiesce (section 4) so the run never silently restarts at the next wake. System expiry cannot be told from Cancel, so it is paused too; the Live Activity then offers Resume. This is a decision the owner may flip (section 12, D2).
4. Resume from a background context cannot start a new continued task ("on behalf of the currently foregrounded app" [verified: SDK BGTaskRequest.h:155-157]); the Resume button therefore opens the app (section 7.4).

## 3. Presence: the seven states plus Failed, and where each comes from

`PresenceState` (HiCore `HarnessPresence.swift`): `thinking, working, delegating, waiting, needsAttention, paused, completed, failed`. The owner listed seven; `failed` is the eighth because a run can end without a result, and `stopped` is a `RunEnding` of `failed` (no card is shown for it, section 7.2).

The kernel derives presence; it never stores it. Source of truth in `HarnessKernel.computeStatus` (`Durable/KernelStatus.swift`):

| Presence | `RunStep` | Derived from | Kernel event that moves into it |
|---|---|---|---|
| `thinking` | `.model` | run `running`, a driver is active, no tool executing | drive starts; request starts; assistant message committed; tool result committed |
| `working` | `.tool(name)` | `LiveRun.tool` set | `toolExecutionStart` (and the recovery replay of a pending call) |
| `delegating` | `.delegate(name)` | tool name in `HarnessKernelConfig.delegatingTools` (default `send_task`) is executing, or the run is parked on a `task:` signal | same, or `commitPark` with a `task:` key |
| `waiting` | `.queued` | run `running` with no driver in this process (suspended, or waiting for the next wake) | `drive` ended without finishing (deadline, quiesce) |
| `waiting` | `.sleeping(until)` | run `parked` on a sleep, a `schedule_wake`, or the provider-retry row | transient provider failure (`offline`, timeout, 429, 5xx) |
| `needsAttention` | `.approval(id)` / `.question` | run `parked` with an `approval:` or `ask:` key (or outcome `needsInput`) | `commitPark` |
| `paused` | `.paused` | durable `h_control.paused` | `pause(_:)` |
| `completed` | `.finished(.done)` | run `done` | `closeRun` |
| `failed` | `.finished(.failed(reason))` / `.finished(.stopped)` | run `failed`; reason `aborted` is the owner's Stop | `closeRun`, `abort`, restart limit, retry limit |

Precedence: finished states first, then `paused`, then parked kinds, then live work. `paused` beats a pending approval on purpose: the owner stopped the run, so it does not ask for them. `RunStatus.stopping` is true while a pause is requested and a request or tool call is still finishing (the UI says "Pausing" and keeps the state `paused`).

`delegating` has two sources and only one exists today: the `send_task` tool call (a task is drafted and handed to the node) and, once a handoff API exists, a park on `task:<ix>`. There is no tool that waits for the remote result yet (section 12, G3). While the model works after `send_task` returned, presence is `thinking`/`working` again, which is accurate for the phone.

Progress (`RunProgress`): steps are model turns committed plus tool calls settled. `planned` is `done` plus the calls the model announced and has not finished plus one more turn; it never decreases while the run works and equals `done` when the run ends. This is an estimate and is labelled so; the system progress for a continued task and the Live Activity use the same two numbers (`HarnessEvent.progress` is emitted from the same function). A run with no tools shows `0 of 1`, then done. Doc 13's floor of 5 units for the BG task stays an app-side choice (`ContinuedRunController`).

The kernel never emits user-facing text. The step line ("Searching your notes") is built in the app from `RunStep` and the tool name, from `.xcstrings` (lint-copy, en + zh-Hans, no emoji).

## 4. Interrupt semantics

API (`HarnessControl` in HiCore, implemented by `HarnessKernel`; `abort` stays on `HarnessEngine`):

```swift
func pause(_ run: HarnessRunID) async -> ControlResult
func resume(_ run: HarnessRunID) async -> ControlResult
func steer(_ run: HarnessRunID, text: String, requestID: String) async -> ControlResult     // redirect
func followUp(_ run: HarnessRunID, text: String, requestID: String) async -> ControlResult  // inject
func status(of run: HarnessRunID) async -> RunStatus?
func activeStatuses() async -> [RunStatus]
func statusUpdates(for run: HarnessRunID?) -> AsyncStream<RunStatus>    // snapshot first, then every change
// ControlResult: applied | duplicate | ended | notFound | invalid
```

| Action | Meaning | When it takes effect | Durable how | Survives kill |
|---|---|---|---|---|
| Pause | stop at the next safe point | a model request in flight is cancelled and discarded (commits nothing, repeated on resume); a tool call in flight finishes and commits; then the drive stops before the next call or request; the rest of a multi-call message is refused with an internal marker that is never committed, so those calls keep no row and run normally on resume; a turn that has no tool calls (the final answer) is allowed to conclude | `h_control.paused`, written before the call returns | yes: relaunch reports `paused`, no wake drives it, wake rows of a paused run are only alarms |
| Resume | clear the flag, drive again | immediately if `autoStart`, else at the next `wake` | same row | yes |
| Redirect (`steer`) | new instruction replaces the course | delivered as a user message at the next turn boundary, before the next model request. It does not cancel anything: the calls of the current assistant message still run first (to hold those back, Pause, then redirect) | `h_queue` row (kind `steer`), idempotent by `requestID` | yes |
| Inject (`followUp`) | add work without cutting the current task | delivered when the agent would otherwise stop (after its final answer), as another user message, then one more turn | `h_queue` row (kind `followUp`) | yes |
| Stop (`abort`) | end the run, keep what is done | cancels request and call in flight; a call that ends up with no result gets an error result ("aborted") so the transcript stays valid; run `failed(aborted)`, presence `failed` with ending `stopped` | `h_run` | yes; completed steps and their results stay in the session |

Delivery is exactly once: the transcript entry and `h_queue.delivered_entry_id` are written in one transaction (`HarnessQueue.markDelivered` inside `SessionStore.append(also:)`); a crash before it re-offers the row, a crash after it leaves nothing to redeliver (`aCrashRightAfterTheDeliveryCommitDoesNotDeliverTwice`). A message queued after the loop's last poll and before the run closes is picked up by one more round (bounded to four) instead of being stranded.

Redirect on a run parked for approval does not resolve the approval: the message waits until the approval is answered or expires; the UI should show the approval first. A follow-up or steer for a finished run returns `.ended` (the app starts a new run; reopening finished runs is not done because a peer already got its answer, G5). Owner text is prefixed in the transcript with a short bracketed tag so the model can tell a redirect from the original goal; the tag is model-facing English, not UI copy.

Pause cannot hold a tool that must not be interrupted mid-effect, so it never interrupts one; a hard stop is `abort`. Stop pressed while a pause is still draining wins: the drive ends the run as stopped instead of leaving it paused (`stopWhilePausingEndsTheRunAndKeepsTheFinishedCall`). The tools' replay policy then decides what recovery does (section 5).

Who drives after a control call: with `HarnessKernelConfig.autoStart` (the default) `resume` and a `steer` on an idle run start an unbounded driver, which `engine.quiesce()` cuts at the grace handler. A control call that arrives from a background `LiveActivityIntent` has no grace handler, so the app wiring must run such a call as a bounded wake (`HarnessRuntime.wake(reason: .intent, deadline:)` then `quiesce`) instead of relying on `autoStart`, otherwise iOS suspends the process mid-request and the stop is counted as an unclean restart.

## 5. Checkpoints and exactly-once

### 5.1 What the journal already guaranteed (unchanged)

`harness.sqlite` (WAL, `synchronous=FULL`): `h_run` (state, phase, restarts, quiesced), `h_entry` (the transcript, a session tree), `h_tool_call` (intent committed before the effect, with final args, replay policy and idempotency key `hi:` + sha256(session:toolCallId), then `settled` in the same transaction as the result entry), `h_signal`, `h_wake`, `h_queue`, `h_redaction` [verified: CODE `Session/Schema.swift`, `Durable/Journal.swift`, `Durable/DurableTool.swift`, `Durable/Recovery.swift`].

Recovery of the last assistant message's calls (`Recovery.plan`): result present -> skip; no row -> gate and run; parked -> wait for its signal; intent or settled-without-result -> replay only if the stored policy AND the current tool say `safe` (same key), otherwise write an error result "Tool X was interrupted and may have partially run" [verified: CODE Recovery.swift].

| Crash point (`CrashPoint`) | What is on disk | After restart | Tool effect runs again? |
|---|---|---|---|
| `afterUserCommit` | goal or steer entry stored | request is made | no effect existed |
| `midRequest` | nothing of the reply (partial stream is not stored) | request repeated (costs tokens) | no |
| `afterAssistantCommit` | calls announced, no rows | gate and run | no |
| `afterIntent` | row `intent` | `safe`: run; `never`: "interrupted" result | no, it never ran |
| `afterEffectBeforeResult` | row `intent`, effect done | `safe`: run again under the SAME key (the tool must upsert); `never`: "interrupted" | **possibly, by design** for `safe` tools |
| `afterResultBeforeNextRequest` | result entry + `settled` | request is made | no |
| `duringPark` | park row, run `parked`, wake row | waits for the signal, wake row re-armed from disk | no |
| `afterSignalBeforeWake` | signal delivered | wake picks it up | no |

The one window the kernel cannot close is "effect done, result not recorded". It is closed by the tool: the four write tools (`capture_note`, `create_task`, `schedule_wake`, `request_approval`) derive their object id from the idempotency key, so a replay overwrites the same row; `send_task` is `.never` until the ANet submit is proven idempotent on the task id (`HiToolEnv.sendTaskReplaySafe`) [verified: CODE `Tools/HiToolSet.swift:109,124,135,153,182`]. A completed call (result recorded) is never executed again; that is the property the new `ExactlyOnceTests` pin per phase, with a two-call run where the first call completed before the crash (`aCompletedCallIsNeverRunAgain`: 8 cases, `twoCrashesInARowStillRunAOnce`, `aCrashBetweenTwoCallsOfOneMessageKeepsTheFirstAndRunsTheSecondOnce`). Mutation check run on the Mac copy only: making `Recovery.plan` ignore an existing result makes the batch test fail.

### 5.2 What was missing and what changed

| Owner requirement (1) | State before | Now |
|---|---|---|
| state independent of the UI lifecycle | yes: `HarnessKernel` is a process-level object, journal on disk | unchanged |
| interrupt, pause, resume | `abort` only; `quiesce` is system-driven | `pause`/`resume` durable, per run |
| redirect and inject without terminating | `HarnessQueue` (`h_queue`) and the loop's polling existed, nothing exposed them | `steer`/`followUp`, journaled, idempotent, tested across kill |
| context, tool calls, intermediate results persisted | yes (`h_entry`, `h_tool_call`) | unchanged |
| task plans | no plan object exists; the model's plan lives only in the transcript | still none (G2); progress is derived |
| pending operations | parks, signals, wake rows, outbox in the node store | unchanged; `delegating` added to status |
| recover from the last valid checkpoint, not restart | yes for crash and quiesce | extended to long offline: a provider failure parks the run with doubling delay (60 s, 120 s, ... capped at 900 s) and only fails after 12 consecutive failed attempts with no progress (was 5 attempts at a flat 60 s), `HarnessKernelConfig.transientRetryLimit/Cap`; `goingOfflineParksOnTheCheckpointAndNothingIsRedone` |
| completed operations not executed again | yes (above) | proven per phase |
| observable status | `HarnessEvent.progress(done, planned = done + 1)` (always one more) | `RunStatus` stream with presence, step, honest progress, queued messages; `HarnessEvent.progress` now carries the same numbers |

Also fixed while here: `WakeReport.nextWake` could still include the wake row the same call had just served (the app uses `engine.nextWake`, which was right); the report is now computed after the rows are settled.

Remaining risks, not fixed: (a) five unclean terminations without progress between them fail the run with `restart_limit`; a long single request that iOS keeps killing counts the same as a crash loop (the grace handler's quiesce is clean and does not count); (b) the partial model stream is never checkpointed, so a kill mid-request repeats the request; (c) `abort` of a run with a call in flight synthesizes a settled row, so `progress.done` can rise by one at Stop; (d) the restart counter is per run, not per day.

## 6. Delegate to an authorized ANet agent, or suspend

Delegation means: when this phone is about to lose its local place, hand the rest of the task to an ANet agent the owner already authorized (a paired computer), park the local run on `task:<ix>`, and finish the run from the remote result. Suspension means: do nothing, the journal keeps the state and the next wake continues. Delegation is optional and off by default.

Decision function `DelegationPolicy.decide(DelegationInput)` (pure, HiCore, tested in `ExecutionPlaceTests`), evaluated when a local place is about to end (scene leaves the screen, continued task expiry, wake window closing). First match wins, in the order the owner would be told:

1. run is `paused` -> suspend (`paused`)
2. run `needsAttention` (approval or question) -> suspend; the owner is on the phone and must answer there
3. owner policy `never` (default) -> suspend (`ownerPolicy`)
4. no paired, authorized, recently seen computer agent -> suspend (`noAuthorizedAgent`). Authorized means the existing first-controller trust of the pairing flow (spec 3.5), not any peer.
5. any remaining step needs a phone-only tool (memory, approvals, this phone's wakes) -> suspend (`needsPhoneOnlyTools`). The app computes it from the tools the run has used and the calls the model has announced; marking tools phone-only is a one-line metadata addition in the next phase.
6. the checkpoint summary that would travel does not pass the privacy guard (`RedactingRequestGuard` / outbound verify) -> suspend (`privacy`)
7. a model request or tool call is in flight -> suspend now, ask again at the boundary (`retryAtBoundary`); never mid-call
8. otherwise `delegate(askFirst: policy == .ask)`

The owner is told every time: a step line "Handing this to <computer>" in the Live Activity, a row in Tasks, never silent. Copy must not claim delivery before the hub accepted the envelope (P9, same rule as `task.queued`).

Mechanics (next phase, existing pieces): the handoff is a normal ANet `delegate` task created by `create_task`/`send_task` machinery with the original goal plus the privacy-checked summary of the steps done (the compaction summarizer already produces one); the local run then parks with a `task:<ix>` key (the `Park.signal` mechanism, durable, wake row optional); `InboundMirror` delivers the result as `signals.deliver(key: "task:<ix>")`; the next wake finishes the run. Nothing in the kernel waits on a remote result today (G3). `delegateReturned` while the run is not `needsAttention` re-enters a local place only to produce the final reply.

What delegation does not promise: the remote agent's own limits and trust (it is another party; its answer is data, not instructions, same framing as peer input), and that a computer is awake. If the computer never answers the run stays `delegating` until its `until` deadline expires, then falls back to `waiting` locally.

## 7. Live Activity lifecycle and budget (design)

### 7.1 One activity for the agent

Replace "one activity per task" (`LiveActivityBridge.agent: [taskID: Activity]`) by one `AgentPresenceAttributes` activity that represents the agent: HIG prefers a single activity that rotates through events, and several activities push each other into minimal form [verified: HIG]. The activity shows the most urgent unfinished run; `others` says how many more exist. (The UI worker's current type is per run, Appendix A and section 12a, open decision D6.)

```swift
struct AgentPresenceAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var runID: String            // deep link and intents
        var presence: String         // PresenceState.rawValue
        var place: String            // ExecutionPlace.rawValue
        var title: String            // short task line, already localized and, by default, generic
        var step: String             // short step line, localized, <= 40 characters
        var done: Int; var planned: Int
        var since: Date              // presence started; drives Text(timerInterval:)
        var others: Int              // other unfinished runs
        var stopArmed: Bool          // second tap needed for Stop
    }
    var agentName: String            // static, "Hi"
}
```

Size: about 300 bytes encoded, far below 4 KB [verified: 4 KB limit]. Nothing is shown from the task text unless the owner opted in (HIG: avoid sensitive information; Lock Screen is visible to others) [verified: HIG]; default title is the generic "Working on your task" family.

### 7.2 Start, update, end

| Moment | Action | Notes |
|---|---|---|
| owner starts a run (composer `task`, Stage Run) | `Activity.request` in the foreground, `relevanceScore` by presence, `staleDate = now + 5 min` | foreground start is the normal path [verified: DOC]. Only if `areActivitiesEnabled`; else a local notification for `needsAttention` only (existing `LocalNotifier`) |
| presence changes | `update` at once, with `alertConfiguration` only on entering `needsAttention` | alert = expanded island or banner [verified: DOC]; no alert for completion |
| step or progress changes | coalesce to at most one update per 5 s | local update budget is not published [verified: absent]; 5 s is our choice, one step takes 10-60 s anyway |
| elapsed time | `Text(timerInterval: since...)`, no updates | the system drives it; existing capture activity does the same |
| leaving the last local place | final update before the grace window closes: presence `waiting`, step "Continues when iOS allows", `staleDate = nil` | the island must not keep claiming "Working" when no process runs |
| app killed or suspended with no time | nothing can update; `staleDate` (now + 5 min, renewed by every update) flips the view to a stale layout | `context.isStale` [verified: DOC]; stale layout says "Not updating", never "Working" |
| run ends `completed` / `failed` | `end(finalContent, .after(now + 15 min))` | HIG: 15-30 min [verified: HIG] |
| run ends `stopped` | `end(finalContent, .immediate)` | the owner just pressed it |
| next launch | `Activity<AgentPresenceAttributes>.activities`: end orphans whose run is finished, re-sync the rest | system can stop the app with an activity running [verified: DOC "Observe active Live Activities"] |
| 8 h limit | the island entry disappears by itself; the app re-requests on next foreground if a run is unfinished | [verified: DOC] |

Runs that begin while the app is not in the foreground (a peer task arriving on a refresh wake) cannot get an activity: start needs the foreground or a `LiveActivityIntent`, or a push-to-start [verified: DOC]. They get the existing generic local notification, and the activity appears when the app is next opened with a run still unfinished.

### 7.3 Push and what is blocked without a server

We have no push server: the hub has no APNs code and the app has no `aps-environment` entitlement (doc 13 s6, project.yml). Therefore: (1) no push-to-start, so no island for background-started runs; (2) no update while the process is suspended, only the stale flip; (3) no remote end, so a run that finishes on a computer while the phone is asleep shows `delegating` until the phone wakes (section 6) or the stale date passes; (4) no use of `NSSupportsLiveActivitiesFrequentUpdates` (it only concerns pushes). When the hub grows `push-register`, the phone sends `Activity.pushToStartToken` and per-activity `pushToken` to it (opaque, revocable), the hub forwards `liveactivity` pushes with priority 5 for routine updates and 10 only for `needsAttention`, payload within 4 KB, `stale-date` set, no task text in it unless the owner allowed it. Until then the design works without it and says so.

### 7.4 Controls: Pause, Resume, Stop

- Placement: expanded and Lock Screen only [verified: DOC]. HIG asks for few, direct actions and ideally one [verified: HIG]: expanded shows one primary (Pause when running, Resume when paused) and one secondary text button (Stop); needs-attention shows "Open" only (decisions stay in the app, Face ID rules unchanged; the UI worker's card additionally offers Deny / Allow once for risk 0-1 through the existing approval intent, Appendix A); completed shows none.
- Implementation: `PauseRunIntent`, `ResumeRunIntent`, `StopRunIntent` as `LiveActivityIntent` in the app target; they run in the app process [verified: DOC], where the kernel lives (single writer), and call `HarnessControl`. If the process was gone, the system launches it without opening the app; `HarnessHost` assembles lazily today.
- Locked device: the system does not perform a button's action unless the person authenticates and unlocks [verified: DOC adding-interactivity]. I found no API to read the lock state from the extension [unverified], so the card does not change its copy; a Pause tapped on a locked phone is simply not executed until the person unlocks, and the card keeps showing the true state because it is driven by `RunStatus`.
- Resume: opens the app (intent with a foreground mode, `supportedModes` / `openAppWhenRun` [verified: SDK AppIntents.swiftinterface:7222-7224 exist]) because a continued task must be submitted from the foreground app [verified: SDK BGTaskRequest.h:155-157]; whether the combination `LiveActivityIntent` + foreground mode behaves is [unverified] (spike S5). Pause and Stop run in the background.
- Stop uses two taps: the first sets `stopArmed` and the button reads "Tap again to stop" for 5 s, then disarms. Stop keeps completed steps; it cannot be resumed.
- Deep link: one `widgetURL(URL("hi://run/<runID>"))` on the whole hierarchy; compact leading and trailing both link to the same screen (HIG) [verified: HIG]. The app opens the Stage run card for that run (Stage owned by the agentux worker; routing is wiring for the next phase).

### 7.5 Animation budget

Meaningful transitions, not decoration [owner requirement 3]. Allowed: state glyph cross-fade (`.transition(.opacity)`, 0.2 s), step text change with the default blur transition, `numericText(countsDown: false)` for `done of planned`, the progress bar value (system-animated), the system's expanded flash on an alert. Total never above 2 s [verified: HIG]. Not allowed: any repeating animation (spinner, pulse, breathing smiley): the system caps animation at two seconds and stops all of it on an Always-On display [verified: DOC], so a looping effect would be wrong in exactly the state where it matters. Check `isLuminanceReduced` and render the static final state. The mark itself never moves, scales, rotates or fades.

## 8. Dynamic Island layout per state

### 8.1 Brand rules applied [verified: BRAND]

- Use the official SVG geometry only; the dark-face version "works on any background" and is the only one used (the island is opaque black [verified: HIG]; on the Lock Screen the background varies). Light-face version is for light backgrounds only and is not used.
- Minimum 24 px, clear space at least 1/4 of the width, no recolour, stretch, rotate, outline, shadow, glow or gradient; never substitute `#E60000` for the logo red.
- Colours: Logo Red `#E93024` lives only inside the mark (it is part of the SVG); Interface Accent Red `#E60000`; Near Black `#0D0D0F`; Light Background `#F7F8FB`; White `#FFFFFF`. `#E60000` appears only as the Needs Attention accent (a 6 pt dot beside the label, and the word "Needs you" in `#E60000` on a light Lock Screen card, contrast checked). No other state uses red; the colours are not status colours (BRAND s5.3) and the app rule "red means something is waiting for you" holds. Failed is neutral. The supporting indigo and teal are for text on web only and are not used.
- Mark at 24 pt: 24 / 1194 x 1210 px viewBox gives eye 1.65 pt, smile stroke 0.84 pt, node 1.73 pt, connector 0.46 pt, so at 3x the connectors are 1.4 px and the eyes 4.9 px: legible, and 24 pt is the brand minimum [verified: computed from `anet-smiley-dark.svg` geometry]. Compact height 36.67 pt holds a 24 pt mark with 6 pt clear space above and below (24 x 1.0134 + 12 = 36.3) [verified: arithmetic on HIG sizes], so 24 pt is the size in every presentation.
- Reduced width (landscape, iOS 27: 28 x 28 circle [verified: HIG]): 24 + 2 x 6 clear space does not fit in 28. Decision D3 (section 12): keep the mark at 24 pt (minimum size wins) and accept 2 pt clearance in that mode only, or show the trailing glyph alone; the owner chooses. On iOS 26 the mode cannot be detected [verified: 1.2].
- Drawing the mark: the UI worker ships the official SVG as a vector asset in `Assets/Brand.xcassets` (Appendix A). A SwiftUI `Shape` generated from the SVG constants is the alternative that removes the asset-size rule for widget images [verified: DOC 1.2]; whether a vector asset stays vector inside ActivityKit is [unverified] (spike). The existing raster `AnetSmile` (`#F52717`-ish) is not used here and should be replaced app-wide in a separate change.

### 8.2 State glyphs and words (ICON-STD v1)

Glyphs are the existing Lucide set at 16 pt (stroke 1.5), `Color.sh.foreground` or `mutedForeground`, no opacity on icons, icon swap = 150 ms cross-fade [verified: CODE `16-track-ui-notes.md` ICON-STD 1-5]; names exist in the catalogue (`scripts/gen_icons.py ICONS`) [verified: CODE]. Words are 1-2 words, localized, in `Extensions/Widgets/Localizable.xcstrings`. The UI worker picked `brain`, `network`, `hourglass` for Thinking, Delegating, Waiting (Appendix A); the table lists my proposal and the code is the source of truth.

| Presence | compact trailing | Expanded status | Lock Screen | Accent |
|---|---|---|---|---|
| Thinking | `circle-dashed` or `brain` | "Thinking" | same | none |
| Working | `loader-circle` (static) + `done/planned` | step line, e.g. "Searching your notes" + bar | same | none |
| Delegating | `laptop` or `network` | "With <computer name>" (name from pairing, 14 chars max) | same | none |
| Waiting | `clock` or `hourglass` | "Continues when iOS allows" or "Retrying shortly" | same | none |
| Needs Attention | `circle-alert` + 6 pt dot `#E60000` | "Needs you" + what (approval or question), button Open | label in `#E60000` on light cards | `#E60000` |
| Paused | `pause` | "Paused" + Resume, Stop | same | none |
| Completed | `circle-check` | "Done"; the first line of the result is NOT shown (privacy), button Open | same | none |
| Failed | `circle-x` | "Didn't finish" + reason class (offline, limit) | same | none (not red) |

### 8.3 Mockups (monospace; widths not to scale; `(:)` = the official ANet smiley, dark face, 24 pt)

Compact (one activity; the black island, the camera between leading and trailing):

```
 Thinking          Working            Delegating         Waiting
 [(:)  ..  o- ]    [(:)  ..  o 2/5]   [(:)  ..  lap ]    [(:)  ..  clk ]
 Needs Attention   Paused             Completed          Failed
 [(:)  ..  ! *]    [(:)  ..  ||   ]   [(:)  ..  ok  ]    [(:)  ..  x   ]
                                       * = 6 pt #E60000 dot (only this state)
```

Minimal (another app owns the compact slot): the mark only, 24 pt in a 36.67 pt circle. Needs Attention is carried by the island keyline tint (`DynamicIsland.keylineTint`, [verified: SDK WidgetKit.swiftinterface:347]) because there is no room for a dot outside the mark's clear space.

Expanded (touch and hold, or an alert update). Leading = mark, trailing = elapsed or count, bottom = line, bar, controls:

```
Working
+------------------------------------------------------------+
|  (:)                                      2 of 5   0:42    |
|  Searching your notes                                      |
|  [=========-----------------------]                        |
|  [ Pause ]                                       Stop      |
+------------------------------------------------------------+

Needs Attention                                   Delegating
+--------------------------------------------+   +--------------------------------------+
|  (:)                      * Needs you      |   |  (:)                       0:18      |
|  Approve sending the message?              |   |  With Studio Mac                     |
|  [ Open ]                                  |   |  [=====----------]  3 of 7           |
+--------------------------------------------+   |  [ Pause ]                  Stop     |
                                                 +--------------------------------------+
Paused                                            Completed
+--------------------------------------------+   +--------------------------------------+
|  (:)                          Paused       |   |  (:)                       Done      |
|  Stopped after step 3 of 5                 |   |  Your task is finished               |
|  [ Resume ]                          Stop  |   |  [ Open ]                            |
+--------------------------------------------+   +--------------------------------------+
```

Lock Screen / banner: the expanded layout at the Lock Screen width, height 84-160 pt, standard 14 pt margins, background `Color.sh.background` tint (not custom artwork), `activitySystemActionForegroundColor` set so the system dismiss button is legible [verified: HIG, SDK WidgetKit.swiftinterface:1346-1363]. StandBy: minimal, tap expands to the Lock Screen layout at 2x; the mark is vector so it stays sharp.

### 8.4 Behaviour per transition

- Entering `needsAttention`: one `update` with `alertConfiguration` (expanded flash), relevance highest, no push notification for the same event (HIG) [verified: HIG].
- Any state -> `paused`: glyph cross-fade to `pause`; the bar stops (no animation); button flips Pause -> Resume.
- `working` <-> `thinking`: glyph cross-fade only when the state has lasted at least 1 s, so a quick tool call does not flicker (the app applies a 1 s debounce before sending the update; presence itself is not delayed in the kernel).
- `completed`: the bar fills (system-animated), glyph -> `circle-check`, activity ends with a 15 min dismissal.
- Reduce Motion and Always-On: no transition; the final state is drawn.

### 8.5 Accessibility

- Every presentation has an `accessibilityLabel` that carries state, step and progress in words, e.g. "ANet Hi, working, searching your notes, step 2 of 5" [verified: DOC asks for labels on each presentation]; the compact leading mark is decorative to VoiceOver (label "ANet Hi"), the trailing glyph carries the state label. State is never conveyed by colour alone: glyph and word always change (Needs Attention is also a distinct glyph and label). Buttons carry the action as label ("Pause task", "Resume task", "Stop task, keeps finished steps"); hit target 44 pt in expanded and Lock Screen (system layout of `Button` in expanded regions; to be measured, [unverified]). Text uses medium weight or heavier and large sizes (HIG) [verified: HIG].
- Contrast of `#E60000` computed with the WCAG formula: 4.36:1 on `#000000` (the island), 4.04:1 on `#0D0D0F`, 4.53:1 on `#F7F8FB`, 4.81:1 on `#FFFFFF` [verified: computed]. Normal text needs 4.5:1, so red text is allowed only on the light card and the white card, and not on the black island: there the state is the dot (a non-text mark needs 3:1) plus white text. The Lock Screen card in dark appearance is dark, so its red label has the island's 4.04-4.36:1 and is therefore also dot plus white text; `scripts/check-contrast.py` must be run on the final colours before shipping.
- Dynamic Type inside Live Activities: [unverified] (system layout is fixed height; test at the largest sizes on a device).
- Language: the extension sets `hiLanguage()` today (CODE `HiLiveActivities.swift`); copy for both locales.

## 9. Reconciling with the system UI of BGContinuedProcessingTask

Facts: the system draws its own Live Activity for the continued task, with the title and subtitle we provide, the progress we report and a Cancel [verified: 1.1]. Whether it uses the island, how it stacks with ours: [unverified]. Our own activity is mandatory (owner requirement 3), so both may appear for the same run.

Design (config A, default until the device spike says otherwise):

1. Ours is the primary surface. The system's is made redundant, not hidden: the request is created with `title` = the same generic title and `subtitle` = the same short step line as ours, and `updateTitle` is called from the same function that feeds our `ContentState` (`PresenceCopy(RunStatus) -> (title, step)`), so if the person sees two cards they say the same thing. `task.progress` is set from the same `RunStatus.progress` (`totalUnitCount = max(planned, 1)`, `completedUnitCount = min(done, total)`), never faked [verified: HIG/DOC require accurate progress].
2. The two have different roles: the system's is the safety surface (Cancel, "looks stuck" prompt, guaranteed by iOS); ours is the product surface (smiley, states, Pause/Resume/Stop, needs-attention). We never remove or fight the system's.
3. Ownership flag: `LiveActivityBridge.agentSuppressed` (set today by `ContinuedRunController.onOwnership`, which currently ends our agent activities during a continued run) is removed. The old "no second surface" rule becomes: exactly one of OUR activities per run (or per agent, D6), whatever the place.
4. Cancel in the system UI -> expiration handler -> `engine.quiesce()` -> `pause(run)` -> our activity moves to `paused` with Resume. They stay consistent because our state is driven by `RunStatus`, not by the BG task callbacks.
5. Completion: both end; ours uses the 15 min dismissal, the system dismisses its own shortly after [verified: WWDC25-227].
6. If a continued task is not granted (`notPermitted`, `unavailable`, `.fail` strategy `immediateRunIneligible`) the run continues in the foreground only and our activity says `waiting` once the app leaves ("Continues when iOS allows"); no pretence.

Fallback B if the spike shows the duplicate cards confusing or one suppressing the other: keep ours while the app is foreground or wake-windowed, and while a continued task runs let the system card own the screen but still update our activity silently (it stays on the Lock Screen list). Fallback C if both cannot coexist at all: the old rule (system only during the continued run) and the smiley appears only outside it. The owner requirement asks for the smiley while working, so C is a regression and needs their decision.

Spikes to run on a device (iOS 26 and 27), in order: S1 start a continued task and our activity, background the app, photograph the island and Lock Screen (do both appear; which is in the island; relevance score effect); S2 Cancel in the system UI: expiration handler time and what our activity shows; S3 force-quit: both vanish, no callback; S4 `Activity.update` from a process running only because of the continued task: delivered while locked?; S5 Resume intent with foreground mode from the Lock Screen, and Pause and Stop in the background; S6 stale flip with the process suspended; S7 reduced width on iOS 27 landscape; S8 three presentations with VoiceOver on; S9 Pause and Stop with `authenticationPolicy = .alwaysAllowed` tapped on the locked Lock Screen card.

### 9.1 Device checklist after the phase 2 wiring (for the lead; nothing below has been run on a device)

Build with the debug scene `-HiScene presence-wire` for a scripted walk through every state with the REAL bridge and the REAL Live Activity (5 s per step; `-HiPresenceState <state>` holds one state), or start a real run from the composer (hold send, "Do it on this phone"). Log lines are `PRESENCEWIRE ...`. Test on iOS 26 and on iOS 27 if both are available (`submitTaskRequest` takes the `#available(iOS 27, *)` path only there).

| # | What to do | Pass if | Spike |
|---|---|---|---|
| S1 | Start a local run, go to the Home Screen, then lock | ONE activity (ours) in the island and on the Lock Screen, plus iOS's own continued-processing card. Note whether both show, which one the island keeps, and whether the two cards say the same title, step line and progress (they are fed from one function, `PresenceBridge.onStatus` -> `ContinuedRunController.mirror`). If two cards confuse: doc 17 s9 fallbacks B / C need the owner | S1 |
| S2 | Tap Cancel on the system card | Run ends up PAUSED (D2), our card says Paused with Resume, the Stage card says Paused with Resume. Time between Cancel and the card changing | S2 |
| S3 | Force-quit from the switcher while a run works | Both cards vanish with no callback. Relaunch: the run is on the Stage again (journal), no card is left behind (orphan cleanup), run state is the same as before the kill | S3 |
| S4 | With the continued task running and the phone locked, watch the card | Updates arrive (`Activity.update` from the continued task process), `others` and step text change at most every 5 s | S4 |
| S5 | Tap Resume on the Lock Screen card of a paused run | The app opens (`supportedModes: .foreground`), the run goes on, a new continued task starts (look for the system card). If the combination LiveActivityIntent + foreground does nothing, record it | S5 |
| S6 | Leave the phone with the app suspended for more than 5 minutes while a run waits | Card shows "Last update <time>", never "Working" (stale flip) | S6 |
| S7 | iOS 27, landscape, several activities | 28 pt reduced width; mark stays 24 pt | S7 |
| S8 | VoiceOver on all three presentations | Labels carry state, step, progress; buttons named | S8 |
| S9 | Pause and Stop on the LOCKED Lock Screen card | Run (`authenticationPolicy = .alwaysAllowed`); if iOS ignores the tap until unlock, the card stays true | S9 |
| N1 | Make the run need an approval (low risk) with Settings > Agents > "Allow once from the Lock Screen" ON | The card enters needs-attention with ONE alert expansion, shows Deny / Allow once; Allow once resumes the run for a few seconds in the background and then it quiesces (look in the log for `quiesce`); no alert on any other change | new |
| N2 | Same with the setting OFF | Card shows "Open Hi" and Stop only; tapping opens Home with the run card | new |
| N3 | Approval of risk 2 | Card shows "Open Hi to review" regardless of the setting; Allow once never reachable from the Lock Screen | new |
| N4 | Tap the card or the island | Home opens with THAT run's card on the Stage (`hi://run/<runID>`), warm and cold launch (cold: the run appears after the journal is read). `xcrun simctl openurl booted hi://run/<id>` reproduces it on a simulator | new |
| N5 | Two runs at once, one finishes | Still ONE card; "and 1 more" in the place line while two are open; no second activity at any moment; a card that finished lingers up to 15 min and is ended at once when a new run starts | new |
| N6 | Airplane mode while a run thinks (wait 3 s), then back online | Card says "Waiting for the network" within a few seconds, no failure; when the network returns the run continues within a second or two, not after the 60 s backoff | new |
| N7 | Settings > Agents "Show the task on the Lock Screen" ON/OFF | OFF: the Lock Screen, island and the system card never contain the task words (only "Working on your task"); ON: the task line appears (own runs only) | new |
| N8 | Settings > Agents "If this phone can't keep going": read the text under the choice, pick Ask, run a task with a computer paired, then leave the app and come back | The text says the hand-off is not available yet and every task stays on this phone. **No question is asked** (phase 2b: no question while no hand-off exists); the choice is saved with "Saved · Undo" like every other setting | new |
| N11 | Two-tap Stop on the Lock Screen and in the expanded island | First tap: the card shows only "Tap again to stop" (ink, not red) for 5 s and the run keeps going; second tap within 5 s stops it and the card ends at once. Wait more than 5 s instead: Pause and Stop come back, nothing stopped. VoiceOver reads "Stop task, keeps finished steps" | 2b |
| N12 | In the app, on a working run card: Pause; then type a reply in the composer while it is paused or working | Pause -> "Pausing" -> Paused with Resume, the Live Activity follows within a second. A reply while a task runs says "Told the task · used at the next step" and the next model turn uses it (paused: it also resumes). Force-quit while paused and relaunch: still Paused, no second card | 2b |
| N13 | Repeat the simulator E2E on the phone (section 14.8 recipe, but by hand): start "Save a note ... then check it is in my notes" as Task on this phone, Pause while it searches, force-quit, relaunch, Resume | One note in the stream (with its words, not an empty line), one card the whole time, the card went Working -> Paused -> (relaunch) Paused -> Thinking -> Completed | 2b |
| N9 | Background Pause tapped on the Lock Screen while a tool call runs | The tool call finishes and commits, the run pauses at the next safe point, the process quiesces; relaunch shows Paused | new |
| N10 | Date and language | Ask "what day is it" (and "明天星期几" with the app in Chinese): the answer uses today's weekday | new |

## 10. How the pieces connect (implemented in phase 2, section 14)

```
HarnessKernel (journal) --statusUpdates--> PresenceBridge (app, main actor)
        ^   pause/resume/steer/followUp/abort        |-- ExecutionPlace (PlaceMachine) <- scene, BG callbacks, ANet results
        |                                            |-- DelegationPolicy.decide at each place exit
   LiveActivityIntents (app process) <------------   |-- Activity<AgentPresenceAttributes>.request/update/end (coalesced)
                                                     |-- BGContinuedProcessingTask progress/title (same RunStatus)
```

App-side steps are section 14; the open items are in section 12.

## 11. Implemented in this change (all in `Packages/HiKit`)

New and changed, public surface only:

- HiCore `Agent/HarnessPresence.swift`: `PresenceState`, `RunEnding`, `RunStep` (+ `presence`, `isFinished`), `RunProgress`, `RunStatus`, `ControlResult`, `HarnessControl`.
- HiCore `Agent/ExecutionPlace.swift`: `ExecutionPlace`, `PlaceEvent`, `PlaceMachine`, `DelegationInput`, `DelegationDecision`, `DelegationPolicy`.
- HiAgent: `HarnessKernel` conforms to `HarnessControl`; `HarnessKernelConfig.delegatingTools`, `transientRetryLimit`, `transientRetryCap`; schema table `h_control` (created on open, no migration needed); `Journal.isPaused/setPaused/settledCalls/turns`.
- `HarnessEngine`, `HarnessEvent` and `WakeReport` are unchanged (frozen contract): consumers that only know the engine keep compiling; the app reaches the controls with `engine as? HarnessControl`.

Tests (`scripts/mac.sh test kit`): `KernelControlTests.swift` (`PauseResumeTests` 7, `SteerAndFollowUpTests` 5, `StatusStreamTests` 5, `PresenceMappingTests` 1), `KernelExactlyOnceTests.swift` (`ExactlyOnceTests`: 8 parameterized cases + 3), HiCore `ExecutionPlaceTests` (4). The new kernel suites were also run 25 times in a row on the Mac with no failure.

## 12. Open decisions, gaps, and what a human must test

Decisions for the owner:
- D1 Live Activity text on the Lock Screen: default generic title; opt-in to show the task line.
- D2 A system Cancel or expiry pauses the run (no silent restart). Alternative: let it continue at the next foreground wake.
- D3 Mark in reduced width (28 pt): minimum size with less clear space, or trailing glyph only.
- D4 Delegation default `never`, offering `ask`; whether `always` exists at all.
- D5 Failed shown neutral (no red) with the reason class; red stays "waiting for you".
- D6 One Live Activity per agent (section 7.1) or per run (sibling UI, 12a).

Gaps (not done):
- G1 Everything on the device and the system's drawing of the continued-task UI (section 9 spikes). iOS 26 behaviour untested; only iOS 27.2 SDK exists on the Mac.
- G2 No plan object; `planned` is an estimate.
- G3 No handoff API and no tool that waits on `task:<ix>`; `delegating` from a park cannot happen yet. Phone-only tool metadata is missing.
- G4 No push, so no background start and no update while suspended (7.3).
- G5 A finished run cannot be reopened by a follow-up.
- G6 (closed in phase 2) `BGTaskScheduler.submit` is deprecated at 27.0; `BackgroundTaskSubmitter` uses `submitTaskRequest(_:)` behind `#available(iOS 27, *)` for continued, refresh and processing requests. Not run on iOS 27 hardware.
- G7 `check-red.py` and `check-owners.sh` do not know the official reds / these new files (`owners.txt` lists WP-owned globs; the two new HiCore files are not in any WP list).
- G8 Unpaired devices: the presence bridge must keep the "unpaired never starts" rule of `LiveActivityBridge`. (Phase 2: NOT applied to the presence activity, because a local run on this phone needs no pairing; the old per-task ANet card keeps the rule.)
- G9 (closed in phase 2b) Two-tap Stop is built: `ContentState.stopArmed` (optional, so an older card decodes), `StopPresenceIntent(confirm:)`, the controller arms for 5 s (`PresenceStopArm.window`), section 14.8.
- G10 (phase 2) Delegation hand-off is not built (section 14.6); the setting, the decision and the "Ask" question are.
- G11 (phase 2) The ANet-task cards (`AgentActivityAttributes`, computer tasks and their approvals) still exist as a second kind of activity; they are suppressed whenever the presence activity exists, so they never appear together with it, but they are not folded into it. D6 says one activity for the agent: folding them in is the next step.
- G12 (phase 2) Peer runs (tasks from a computer) start no Live Activity when the app is in the background (start needs the foreground, s7.2) and have no Stage card; they show once the app is opened and the run is still unfinished (the bridge follows every kernel run).
- G13 (phase 2) `PlaceTracker` is one place per process; a run delegated to a computer is shown through its presence (`delegating`), not through `delegatedRemote`, because nothing delegates yet. (2b: the delegating card keeps the phone's place line and says "Sending a task to your computer"; it said "On <computer>" before, which was not true.)
- G14 (2b) The real Lock Screen and Dynamic Island cannot be drawn by the headless simulator; screenshots are of the same SwiftUI views in the app (`-HiScene gallery-island`) and of what the bridge sends (`-HiPresenceMirror`). ActivityKit accepted every request/update/end in the simulator (trace), but how the system draws them is device-only (S1-S9, N11).
- G15 (2b) `xcrun simctl openurl ... hi://run/<id>` from the host shows iOS's "Open in ANetHi?" confirmation in the simulator; the in-process route is unit-tested (N4 stays a device item).
- G16 (2b) In the simulator the first `capture_note` of the E2E run went through without an approval at the default trust; check on the phone which trust level a new install has and whether that is the owner's intent. **Decided 2026-12-04 (lead, owner informed): intended.** A note the agent saves stays on the phone and can be undone, so it needs no approval at the default trust.

Device checklist additions to `pr-body.md` item list: spikes S1-S9 above; one run killed during each of the three tool phases on a real phone with the app force-quit and relaunched (Stage shows the same status, no duplicate effect in the vault).

### 12.1 Owner decisions (2026-12-03)

- **D2 settled: pause.** A system Cancel or expiry of the continued-processing card pauses the run; the Live Activity offers Resume.
- **D6 settled: one Live Activity per agent** (the owner delegated the choice with the rule "less interruption for the user"). One presence activity for the phone agent shows the most urgent unfinished run (needs attention > working/thinking/delegating > waiting > paused) and says how many others exist; runs never start a second activity. The per-run type from the widget worker becomes the content of that single activity (`runID` = the run currently shown).
- **Lock Screen "Allow once" settled: keep it, behind a setting.** Settings > Agents > "Allow once from the Lock Screen" (default on). Off: the needs-attention card shows only "Open" and Stop; approving needs the app (and Face ID where the risk level already requires it). Risk 2 and above never offer Allow once outside the app, whatever the setting.
- D1, D3, D4, D5 keep the defaults above, chosen by the same "less interruption" rule (D1 generic title by default for privacy on a shared Lock Screen; D3 keep 24 pt and accept 2 pt clearance in the 28 pt circle; D4 delegation `ask` per run is not the default — `never` until the owner turns it on; D5 failed stays neutral).

## 14. Phase 2: what the app does now (branch `p2/wire`)

Everything below is app wiring on top of sections 2 to 11. Pure logic is in small types with unit tests (`ANetHiTests/PresenceWiringTests.swift`, `Packages/HiKit/Tests/HiAgentTests/KernelPresenceWiringTests.swift`); the system calls (ActivityKit, BGTaskScheduler, NWPathMonitor, UIApplication) sit behind protocols. All files are under `App/Sources/Presence/` unless noted.

### 14.1 One Live Activity for the agent (D6)

- `PresenceBridge` (main actor) follows `HarnessControl.statusUpdates(nil)` of the shared kernel (`LazyKernelEngine` now conforms to `HarnessControl`). `PresenceMapper.select` picks the run: needs attention > working / thinking / delegating > waiting > paused; the oldest run wins inside one rank, so the card does not flap between two busy runs. Finished runs are never selected. The rest are `others` (new `ContentState.others`, shown as "and N more" in the place line).
- Exactly one activity object exists. A finished card that is only lingering is ended at once when a new run needs a card. At launch `adoptOrEndLeftovers` keeps one leftover whose run is still unfinished and ends every other one; with no journal every leftover is ended. The old per-task `AgentLiveActivity` no longer handles harness runs (`hrun_` tasks and approvals are filtered) and steps aside while the presence activity exists (`LiveActivityBridge.presenceActive`); `agentSuppressed` / `setAgentSuppressed` / `ContinuedRunController.onOwnership` are gone.
- `PresenceCoalescer` (pure): first content, another run, a change into or out of needs-attention / paused / waiting / finished, a place change or a changed approval go out at once; flips between thinking, working and delegating only after the new value held 1 s; step, progress and `others` at most once per 5 s; an unchanged live card is refreshed every 4 min so `staleDate` (last update + 5 min) never flips a card the process still drives. `alertConfiguration` only on entering needs-attention. `staleDate` is nil when nothing executes here. End rules: completed or failed `end(final, .after(now + 15 min))`; the owner's Stop `.immediate`.
- Text (D1, D5): generic title by default ("Working on your task", "Hi needs you", "Your task is paused" ...), step lines from `RunStepNames` and `V4Home` (`presence.*`). Settings > Agents > "Show the task on the Lock Screen" (default off) puts the owner's own words in the title; a peer's task text never goes on the Lock Screen. Failed is neutral (`usesAccent` only for needs-attention).
- Approvals on the card: `approvalID` is set only while Settings > Agents > "Allow once from the Lock Screen" is on and the hub knows the approval's risk; risk 2 keeps the card's "Open Hi to review"; a question, risk 2 or the setting off all show "Open Hi" + Stop. Settings changes rebuild the card at once.

### 14.2 Buttons (`PresenceController`, registered in `ANetHiApp.init` through `PresenceWiring.installController`)

`HiRuntime.shared.presence` exists before any UI, because a Live Activity button can start the process in the background. Pause / Resume go to `HarnessControl`, Stop to `abort`, Allow once / Deny to `CommandHub.resolve(.remoteSurface)`. A control call that arrives while the app is not on screen waits (at most 20 s, polling `activeStatuses`) for work in flight to settle and then calls `engine.quiesce()`; in the foreground nothing is cut. Allow once is refused when the setting is off, when the risk is unknown or >= 2 (the hub refuses risk >= 2 from remote surfaces as well). Deny is always allowed. `ResumePresenceIntent` now has `supportedModes: .foreground` (it opens the app); the controller asks `HarnessLifecycle.startContinued` for a new continued task. `ApprovalDecisionIntent` goes through the controller so the card and the old per-task card obey the same setting.

### 14.3 Deep link

`AppDeepLink.parse` handles `hi://run/<runID>` (and `anethi://note`). `AppModel.openRun` -> `LocalAgent.focus(runID:)` (that run's card takes the Stage, finished runs too) and `pendingShellRoute = .go(.home)`. A link that arrives before `LocalAgent.resume()` has read the journal is remembered and applied afterwards. A run this phone has no card for (a peer's) lands on Home.

### 14.4 Place (`PlaceTracker`, HiCore `PlaceMachine`)

One place for the process. Raised by: scene `.active` / `.background` (`HarnessLifecycle.scenePhaseChanged`; `.inactive` raises nothing), `ContinuedRunController` (`continuedTaskStarted` / `continuedTaskExpired`), `LocalAgent` background time expiry and `WakeHost` grace end (`wakeEnded`), and `HarnessRuntime.run` for refresh / processing / intent / notification wakes (`wakeGranted` / `wakeEnded`). The card shows it as the place line (phone / background / saved, "Continues when iOS allows" with `staleDate` nil) and the Stage run card's label ("On this phone" / "In the background" / "Saved, resumes later"). `runFinished` is not raised: the run's own end is its presence.

### 14.5 Continued run for local runs, and pause on expiry (D2)

`ContinuedRunController` now sits behind `ContinuedRunDriving` (`RuntimeDriver` for the node, `KernelDriver` for the bare shared kernel). `LocalAgent.onRunSubmitted` asks for a `BGContinuedProcessingTask` for runs started from the composer, with or without `harness.enabled`; the submit is `try await BGTaskScheduler.shared.submitTaskRequest(_:)` behind `#available(iOS 27, *)` (`BackgroundTaskSubmitter`, also used for refresh / processing: G6 closed). The system card's title, subtitle and progress are mirrored from the same `RunStatus` words the Live Activity uses (`PresenceBridge.onStatus` -> `mirror`). Expiry or Cancel: raise `continuedTaskExpired`, quiesce once, then `pause(run)`; the controller state becomes `.paused`, the Stage card shows Paused + Resume (`LocalAgent.Phase.paused`, `StageRun.Phase.paused`), the Live Activity shows Paused + Resume. If the 10 min budget of the wake ends first the run is handed back unpaused.

### 14.6 Network loss (`NetworkResume`) and delegation (`DelegationCoordinator`)

- `NWPathMonitor` (via `ConnectivityProviding`) -> after 2 s without a path the card says "Waiting for the network". If a model request is in flight and no tool call is, the kernel is quiesced so the run sits on its checkpoint; tool calls are never cut for the network. When the path returns, `HarnessKernel.connectivityRestored()` makes provider-retry parks due now (so the 60 s doubling backoff is not waited out) and one wake continues: unbounded in the foreground, 20 s then quiesce in a background place, nothing when suspended.
- Delegation: Settings > Agents "If this phone can't keep going": Never (default) / Ask. At each place exit (app left the screen, continued task or wake window ended) `DelegationPolicy.decide` runs per unfinished run with real inputs (setting, reachable computer, tools used so far = phone-only unless none, call in flight -> asked again at the boundary, needs-owner, paused). `Ask` + a clear decision shows "Continue on your computer?" when the app is on screen again. **Accepting only says that handing a task to a computer is not available yet; nothing is sent and nothing is claimed.** What is left: a node API for the hand-off task (goal + privacy-checked summary), a park on `task:<ix>` with something that waits for it (G3), phone-only metadata on `HiTool` instead of the name list, the privacy guard on the summary, the "Handing this to <computer>" step line and `delegatedRemote` events.

### 14.7 Kernel prompt

`HarnessKernelConfig.promptEnvironment` (set by `HiKernelFactory.Configuration`, read by `HarnessHost.kernelConfiguration`) appends the date, weekday, time zone with UTC offset and the app's UI language to a run's system message when it is submitted (`KernelPrompt.environment`). The static prompt stays static (the audit test still holds); the environment text contains no user data (a test runs the redaction detector over it).

### 14.8 Phase 2b (branch `p2b/presence`): two-tap Stop, in-app Pause and redirect, races, simulator E2E

What was wrong, and what changed:
- **Stop was one tap** on a card the owner can brush in a pocket. Now two taps (s7.4): the first calls `armStop` (the `PresenceController` keeps the arm for 5 s with a token, so a late disarm from an older arm cannot cancel a newer one), the card shows only "Tap again to stop" with `StopPresenceIntent(confirm: true)`; a finished or missing run cannot be armed. Arm/disarm is an important change for the coalescer (goes out at once).
- **ActivityKit calls could interleave.** `request`, `update` and `end` were separate `Task`s, so an `end` could land before an earlier `update` and leave a card alive (seen as a race in a 25x test). All calls now go through one serial chain (`PresenceBridge.perform`), and `drain()` lets tests wait for it. `start` subscribes to `statusUpdates` before it reads `activeStatuses`, and `resync()` re-reads the open runs after the stream starts and whenever the scene becomes active, so a status emitted between the read and the subscription is not lost.
- **The app had no Pause** (only the card did), and after a kill a paused run came back as working on the Stage. `RunStage` now has Pause (and Resume / Stop when paused); `LocalAgent.resume()` applies the journal's statuses before listening, and `pausing` is shown while a pause drains.
- **A reply while a task runs** went to a new chat. `ReplyTarget.run(id)` (HiIntent `StageMapper`) routes it to `LocalAgent.redirect` -> `HarnessControl.steer` (delivered once at the next turn boundary, kernel-tested), copy "Told the task · used at the next step"; a paused run is resumed.
- **Settings > Agents bypassed the ledger**: the three Agents settings are now `SettingKey`s (`agentAllowOnce`, `agentShowTask`, `agentDelegation`) with SETTING events and the "Saved · Undo" toast, like every other setting.
- **Delegation copy promised a hand-off that does not exist.** The text now says "Not available yet: for now every task stays on this phone", and `DelegationCoordinator` raises no question while `handoffAvailable` is false (the decision is still recorded for when it exists).
- **Card mapping and coalescing** (found by the E2E run): "Pausing" stuck for 5 s after a kill (a reason change inside paused / waiting is now important); at start and after a resume the card flapped Waiting / Thinking for a queued run in the foreground (now shown as Thinking); the paused card said "Saved, resumes later" although only the owner resumes it ("Saved on this iPhone"); the completed card repeated "Done" under "Your task is done"; a failed run showed a full bar (2/2) that read as success (no bar now).
- **Designer pass on the screenshots**: the expanded island measured 204 pt for needs attention, over the 160 pt the system shows. It now has one line (the step, or the title when there is no step), the bar, and place + buttons on one row; before wrapping, "and 2 more" shortens to "+2" and then the place line goes. Needs attention shows its buttons only (the question is the point). The delegating card said "On Office Mac" while the phone ran `send_task`: it keeps the phone's place and names the step.
- **Stream**: notes the agent saved (`capture_note`, text in `contentText`) showed as an empty line and "Kept:" with nothing after it on Home. Agent text notes now fall back to `contentText` / title (HiCore `Projection`, tested).

Simulator E2E (real kernel, journal, bridge and Live Activity; scripted model, nothing on the network):
- Recipe: `ANETHI_REMOTE_DIR=... ANETHI_SIM=... scripts/presence-e2e.sh [testPauseKillRelaunchResumeFinishesWithoutRepeatingAStep|testNetworkLossWaitsThenGoesOnWhenItReturns] <tag>`. It uninstalls the app, runs one `PresenceE2EUITests` test, and copies the app's presence trace (`Library/Caches/presence-trace.log`: every ActivityKit call and model request), the journal tables and the vault counts to `artifacts/presence-e2e/<tag>/`. Debug hooks: `-HiHarnessScript e2e` (`ScriptedModelTransport`: capture_note, then a slow 8 s memory_search, then the answer), `-HiNetFault <on>:<off>` (cuts the model transport and the connectivity monitor in-process), `-HiPresenceMirror` (shows what the bridge last sent).
- Pause, kill, relaunch, resume: passed. Pause landed while the second model request was in flight (it never replied); after the relaunch the bridge **adopted** the existing activity (no second card), Resume repeated only that request, the run finished. Journal: `capture_note` and `memory_search` settled once each, one tool result per call id, one note in the vault. Card: working -> paused -> (relaunch) paused -> thinking -> completed.
- Network loss: passed. Offline at 3.55 s, card "Waiting for the network" at 5.57 s; online at 10.56 s, thinking at 10.57 s, the request repeated at 10.58 s (no 60 s backoff); finished; no duplicate tool result.
- Both runs were repeated on the final code of the branch (2026-12-03 17:07 UTC): the paused card goes straight to "Stopped at a safe point", the completed card has no second "Done", and Home says "Kept: E2E check: the weekly plan i..." (it said "Kept:" before the stream fix).
- Races: the ordering, two-tap, bridge, controller, coalescer, network-resume and pause/redirect suites (41 tests) passed 8 runs in a row.

### 14.9 Round 5: web tools for research, and the trust they need (branch `p5/research`)

The owner asked for "帮我调研一下康冠科技，形成一份报告" to run on the phone by itself. The local agent now has two web tools (`HiAgent/Tools/WebTools.swift`):

| Tool | What leaves the phone | Annotations | Replay | Trust floor |
|---|---|---|---|---|
| `web_search` | the query, to Gravitex (`POST {GRAVITEX_URL}/v1/responses`, built-in `web_search` tool, model `gpt-5.4-mini` by default, `HiGravitexSearchModel`) | read-only, open-world | safe | T1 (absent at T0 and while Hi is locked) |
| `web_fetch` | one GET of an http(s) URL, plus at most 5 redirect hops the tool checks one by one (no cookies, no URL cache, `WebHTTP.session`; cap 1.5 MB for HTML and text, 8 MB for PDFs; text only) | read-only, open-world | safe | T1 |

Trust rules (`PolicyEngine.authorize`, `HiToolSet.webTools`):

- **Owner-started runs** (`origin .user`, untainted): no approval at the default trust T1. The query leaving the phone is the point of a research task; the owner started it. This is the same answer as G16 for `capture_note`.
- **Runs started by content from another party** (attached OCR or shared text, and scheduled wakes, which the kernel marks `tainted`): every web call needs an approval (category `send`, reason "Started by content from another party"), with the query or URL in the preview. A planted instruction in a screenshot cannot send the owner's data out in a query.
- **Peer-origin runs** (a task from a computer over ANet): the tools are absent, whatever the peer's role or trust cap. A computer has its own browser; a peer must not be able to make the phone fetch arbitrary URLs.
- **Locked Hi / T0**: absent from the tool array and blocked by the gate (minTrust T1).

Guards inside the tools, whatever the trust:

- `web_fetch` reads only URLs that appear in the owner's own request or in a `web_search` result of the same run. The evidence is read from every entry of the run's session, not from the compacted context, so a URL from a search that compaction summarised away stays fetchable, and so does its replay after a kill (`HiKernelFactory.webEvidence`). A fetched page's links are not enough: a page can carry instructions, and an arbitrary URL is a channel out.
- No local or private hosts (loopback, RFC 1918, link-local, `.local`, single-label names, any IP literal), checked before the first request and before every redirect hop. URLSession never follows a redirect (`WebHTTP.NoRedirects`): the transport returns the 30x, and `web_fetch` checks the `Location` (http(s) only, not private) before it requests it, at most 5 hops, no cookies on any hop. Nothing is sent to a private host. The allow-list is not applied to a hop: the server chose the target, not the model, so a hop cannot carry the owner's data out, and refusing hops would break ordinary http-to-https and short-link redirects.
- A query or URL that contains a redacted credential, ID card, passport, bank card or account number (the run's redaction findings, rehydrated by the guard) is always refused. The owner's contact details (phone, email, address, IP address) are refused unless that value is in the owner's own request or in a `web_search` result of this run (a company hotline a search returned may be searched again): a note planted in memory cannot make the agent send the owner's phone or email to the search service. Amounts and names are not refused, because a research query legitimately repeats what it read on the web.
- `web_search` refuses URLs in the query (a search engine might open them).

Durability: both tools are replay-safe and **interruptible** (`HarnessKernelConfig.interruptibleTools`). A pause cancels the call in flight within 150 ms instead of waiting 20-40 s for it; the call records no result, keeps its intent row, and resume repeats it under the same idempotency key. The cut is tagged on the call (`ActiveRun.markCut`), and the journal listener drops the pause-marker result by that tag, not by reading the pause flag again, so a Resume tapped while the call is still unwinding cannot turn the marker into a committed error result; the drive also never sends the next request after a dropped result. HTML stripping checks for cancellation between its passes, and HTML is cut at 1.5 MB before decoding, so a pause during a large page is honoured promptly. Completed calls are never repeated (kernel tests `KernelResearchTests.pauseCancelsTheWebCallInFlightAndResumeRepeatsOnlyThatCall` and `aQuickResumeAfterAPauseStillRepeatsTheCutCall`, simulator E2E `PresenceE2EUITests.testResearchStartsByItselfPausesKillsResumesAndOpensTheReport`). Transient failures (timeout, offline, 429, 5xx) are retried twice (2 s, 6 s) inside the call. Only a refusal of the key itself (401, or a 403 whose error code or type names the key or authentication) marks the shared Gravitex key rejected (Settings and the cards say so too); any other 403 (the account may not use the model or the search tool) fails the call as "search is not allowed for this account" and leaves the key alone.

Presence: the step line says "Searching the web", "Reading a page", and "Writing the report" while the model writes the `capture_note` call of a run that used the web tools (`RunStepNames.writingReport`, derived from the streaming tool-call name; a status-only step, no tool runs). At the end the Stage shows the short answer with **Open** (the saved report, `HarnessKernel.savedNotes`) and Copy. Until the app knows whether the run saved a note (one journal and vault read), the primary button's place is held by an invisible stand-in, so Keep cannot save a duplicate; the real button fades in with `blurFade` and `Motion.td.easeInOut(quick)`.

## 12a. Sibling work in this worktree (read, not changed)

While this change was made, another worker added the app-side presence UI to the same worktree (untracked at the time of writing: `Shared/AgentPresence.swift`, `Shared/PresenceViews.swift`, `Shared/AnetSmiley.swift`, `Extensions/Widgets/HiPresenceActivity.swift`, `App/Sources/Intents/Shared/PresenceIntents.swift`, `ANetHiTests/PresenceTests.swift`, `Packages/HiDesign/.../BrandTokens.swift`) and wrote its own `17-agent-presence.md` over this file; both texts are kept in this file (that one as Appendix A). I read `AgentPresence.swift` and `PresenceIntents.swift` to keep the contracts aligned and did not edit them. How they meet the kernel types:

| App side (`Shared/AgentPresence.swift`) | Kernel side (HiCore) | Mapping |
|---|---|---|
| `PresenceState` (same eight raw values) | `PresenceState` | by `rawValue`; the app module's type shadows HiCore's where both are visible, so convert explicitly and pin the case sets equal in a test |
| `PresencePlace.Kind` `phone / background / remote / suspended` | `ExecutionPlace` | `localForeground` -> `phone`; `localBackgroundContinued`, `localWakeWindow` -> `background`; `delegatedRemote` -> `remote` (name = the computer); `suspendedCheckpointed` -> `suspended`; terminal places end the activity |
| `ContentState.Progress(done,total)` | `RunProgress(done, planned)` | `total = planned`; draw no bar for a run that has not reported a step |
| `controls` mask, `offeredControls` | `ControlResult` | a button's result `applied/duplicate` = accepted; `ended` = hide the buttons; the remote-delegated run offers Stop only until a remote pause exists |
| `AgentPresenceControlling.pause/resume/stop(runID:)` | `HarnessControl.pause/resume`, `HarnessEngine.abort` | `stop` = `abort`; `resume` of a run the system paused after Cancel needs a foreground app (section 7.4), the sibling stubs declare `.background` for it |
| one `AgentPresenceAttributes` activity per run | section 7.1 recommends one per agent | with one run both are the same; with several runs per-run stacks into minimal presentations (HIG). Open: D6 |

Two differences to settle in wiring. (1) `PausePresenceIntent` and `StopPresenceIntent` use `authenticationPolicy = .alwaysAllowed` (`IntentAuthenticationPolicy` exists in the SDK [verified: SDK AppIntents.swiftinterface:7284-7287]); Apple's page says a locked device does not perform widget or Live Activity button actions without unlock [verified: DOC adding-interactivity], and I could not read whether `.alwaysAllowed` lifts that for Live Activity buttons: spike S9. (2) Appendix A section 4 says Live Activities "do not honour custom SwiftUI animation curves"; Apple's current page says that holds for iOS 16 and earlier only, and from iOS 17 transitions, `contentTransition`, `animation(_:value:)` and `numericText` work, capped at two seconds and absent on an Always-On display [verified: DOC animating-data-updates]. The conclusion (no custom motion, never on the smiley, no loops) is unchanged.

## 13. Evidence index

Kernel behaviour is in tests, not prose: pause across relaunch (`pauseStopsAfterTheCallInFlightAndSurvivesRelaunch`), pause cancels only a request (`pauseCancelsARequestInFlightAndResumeRepeatsIt`), pause between two calls (`pauseBetweenTwoCallsOfOneMessageRunsNeitherTheRest`), pause beats a pending approval (`aParkedRunStaysPausedEvenWhenTheApprovalArrives`), Stop wins over a draining pause (`stopWhilePausingEndsTheRunAndKeepsTheFinishedCall`), steer once and across kill (`steerIsDeliveredAtTheNextTurnBoundaryAndOnlyOnce`, `aSteerSurvivesTerminationBeforeDelivery`, `aCrashRightAfterTheDeliveryCommitDoesNotDeliverTwice`), follow-up ordering (`aFollowUpWaitsUntilTheAgentWouldStopThenRunsAnotherTurn`), status sequence and progress (`aPlainRunReportsThinkingWorkingThinkingCompletedWithGrowingProgress`), delegating and needs attention (`aSendTaskCallIsDelegatingAndAnApprovalNeedsAttention`), offline backoff (`offlineParksTheRunAsWaitingWithBackoffAndOnlyFailsAfterTheRetryLimit`), Stop keeps steps (`stopKeepsTheCompletedStepsAndReportsStoppedNotFailed`), exactly-once per phase (`ExactlyOnceTests`). Phase 2b: app-side suites in `ANetHiTests/PresenceWiringTests.swift` (`PresenceTwoTapStopTests`, `PresenceOrderingTests`, `AppPauseAndRedirectTests`, `AgentSettingsLedgerTests`), simulator E2E evidence in `artifacts/presence-e2e/` (section 14.8) and screenshots in `artifacts/presence/scenes/`.

---

# Appendix A. Widget-extension implementation notes (UI worker)

The text below is the UI worker's own `17-agent-presence.md`, kept verbatim as found in this worktree at 05:48 on 2026-12-03 (it had replaced this file). Its section numbers are its own. Where it differs from the body above, section 12a says which one to follow.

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

- **Lock screen / banner** (`PresenceLockView`): smiley 24 pt top-left, task title (14, medium) and step line (14, muted, 2 lines) beside it, state badge (glyph + mono label) top-right, hairline progress with `done/total`, then place line and controls on one line (controls drop under the place line when they do not fit: `ViewThatFits`). Measured 145-156 pt tall in the gallery (the 2-line step + progress + two buttons case is the tallest) (Live Activity lock cards are capped around 160 pt [DOC]). Background `Color.anet.surface` (brand Light Background in light, Near Black in dark).
- **Compact**: leading = smiley, trailing = one state glyph (16 pt, no text). Needs attention puts the accent dot before the glyph.
- **Minimal**: smiley only. Needs attention is carried by `DynamicIsland.keylineTint(accentRed)` (`WidgetKit.swiftinterface`, `DynamicIsland.keylineTint(_:)`), the only way to say it there without crowding the mark.
- **Expanded**: leading smiley (28 pt), trailing state badge, bottom region = task, step, hairline progress, place, controls (`DynamicIslandExpandedRegion(.bottom)`).
- Tap anywhere that is not a button: `widgetURL` and `DynamicIsland.widgetURL` = `hi://run/<runID>` (`ContentState.deepLink`; scheme `hi` is registered in `project.yml`, handling is app-side).
- Stale (`ActivityViewContext.isStale`, driven by the `staleDate` the app sets): the place line becomes "Last update <time>" so a card that the app stopped updating (suspended, killed) does not look live.

### The smiley and the 24 pt rule

> Round 6 (owner approval 2026-12-05/06, doc 31 4.3 / 4.4, doc 33 "island"): superseded for the island. Compact and minimal draw the FULL light
> face (white body, black lines) at 20 pt via `AnetSmiley(face: .island)`, compact leading inset 2 pt from the rounded end; expanded 28 pt, same
> face. Compact trailing is one 16 pt glyph, never a dot or text. The mark nods on needs-attention and bounces on completed. Measured on the
> iPhone 18 Pro Max simulator: compact 147 x 36.7 pt (was 149 working / 158.7 needs attention), bare island 94.7 pt. The text below is history.

Asset: `Assets/Brand.xcassets/AnetSmiley.imageset/anet-smiley-dark.svg`, byte-identical to `anet-ref/brand/anet-smiley-dark.svg` (sha256 `d1fb180d...53ee`, pinned in `PresenceTests`), single universal scale, `preserves-vector-representation`. One catalog, compiled into both the app and `HiWidgets` (`project.yml`). The dark-face file is used on every background (brand.html).

`AnetSmiley(size:clearSpace:)` has no colour, rotation, scale, shadow or animation parameter, asserts `size >= 24`, keeps the SVG aspect 1194:1210, and `clearSpace: true` adds a 1/4-width margin to the layout frame.

Compact and minimal use **24 pt**, the brand minimum, not less. The Dynamic Island pill is 37 pt high, so a 24.3 pt-high mark leaves 6.3 pt above and below, which is 1/4 of the 24 pt width (6 pt): the clear-space rule is met by the pill itself (hence `clearSpace: false` there). Nothing in the compact design forces < 24 pt. The minimal circle (about 37 pt) holds the same 24 pt mark. Not verified on a device (section 9): the system's own padding inside compact regions.

## 4. Motion and colour (what a Live Activity allows)

> Round 6: the "never on the smiley" rule below is lifted for the island only (owner approval 2026-12-05): `PresenceMark` nods / bounces on two
> state changes with built-in transitions; the step line is a ticker (`PresenceTicker`) in the expanded island and on the Lock Screen. See doc 31
> 4.4. Simulator finding: an enum `.id(state)` (as on the state glyph and badge below) makes the system cross-fade that view on EVERY update,
> even when nothing changed; round 6 removed those ids (a String id, no id, or a structural branch do not).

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

(Round 6: `xcrun simctl io <sim> screenshot --mask=black` DOES draw the real island, compact and alert-expanded, with the app in the background, e.g. after `simctl launch <sim> com.apple.Preferences`; the lock screen still is not drawn. `BGContinuedProcessingTask` is not available on the simulator: "BGTaskScheduler is not available on this platform".)
Not verified: how the real system island and lock screen draw the activity. The headless simulator on the Mac does not draw the Dynamic Island or the lock screen in `simctl io screenshot`, and `Simulator.app` could not be started over SSH, so no real-island screenshot exists. Everything about the exact compact region padding, the system minimal circle, keyline rendering, the system's default content animation, and the second system card of `BGContinuedProcessingTask` needs a device. Also not done: `supplementalActivityFamilies([.small])` (Watch / CarPlay small layout, iOS 18 API in `WidgetKit.swiftinterface`): the small family would show the large lock layout.
