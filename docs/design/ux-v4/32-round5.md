# 32 · Round 5 (owner feedback 2026-12-04)

Each stream adds its own section below. Keep edits inside your own section.

## Research (owner item 1: the local agent researches by itself; stream `research`, branch `p5/research`)

### What was wrong

- **Routing.** Jev reads "帮我调研一下康冠科技，形成一份报告" as task p 0.999 with `where = computer` p 0.997 (verified again in `OwnerResearchCaseTests`). With no computer paired, `IntentPolicy.route` ran the task on the phone only when p(phone) >= 0.2. Otherwise it queued a draft "for pairing", so nothing ran and nothing appeared on the Stage or in the Dynamic Island.
- **A second cause, found in the simulator.** The router caches a decision per composer text. Text typed while Jev was still loading (the first seconds after a cold launch) kept the rules' decision. The rules see a task at 0.77, below the 0.8 threshold, so they guess Keep, and that guess was sent even after Jev was ready. Nobody listened to `IntentEngine.stateDidChange`.
- **No tools.** The local agent had no way to look anything up outside the phone.

### What changed

1. **Policy (spec `intent/00-spec.md` 8.2 rule 2, 8.3, 8.4).**
   - If no computer is paired, or the pairing is not active, and the local agent can run, the task runs on the phone **at once**. The new route is `TaskRoute.phoneUnpaired`, and there is no threshold on the `where` head.
   - The Trace says honestly "On this phone · no computer paired" (zh "在本机做 · 没有配对的电脑"). The Change menu lists both Task · phone and Task · computer. Task · computer is honoured and queued for pairing.
   - A paired computer keeps today's behaviour. A manual Task · computer is never re-routed.
   - When Jev becomes ready, the session drops the cached decision and decides again (`NoteSession.intentEngineChanged`). The mode word and the send then agree with Jev.
2. **Web tools in HiAgent** (`Tools/WebTools.swift`, `Tools/HTMLText.swift`, `Provider/WebTransport.swift`).
   - `web_search` calls the Gravitex Responses API with the built-in `web_search` tool. The model is `gpt-5.4-mini` unless `HiGravitexSearchModel` says otherwise. It returns the answer with inline links replaced by `[n]`, then a numbered "Sources" list, with `utm_*` removed.
   - `web_fetch` reads one http(s) page or PDF as text: HTML stripped, GBK and other charsets decoded, PDFs read with PDFKit. It uses a no-store session with no cookies that never follows redirects by itself; the tool follows at most 5 hops and checks each target before requesting it (never a private host). HTML and text are cut at 1.5 MB, PDFs at 8 MB, and it returns at most 8,000 characters.
   - Both tools are read-only, replay-safe and open-world. Transient failures (timeout, offline, 429, 5xx) are retried twice. A 401, or a 403 whose error names the key, marks the shared key rejected; other 403s leave it alone.
   - Trust and guards are in doc 17 section 14.9: no approval for owner-started runs, an approval for every call in runs started by content from another party, and absent from peer runs. `web_fetch` only reads URLs from the owner's request or this run's search results.
3. **Shared Gravitex credential.** `CardKey` is now `GravitexKey` (`CardKey` remains as an alias, so the cards code is unchanged). It has one Keychain item and one Settings row. `GravitexKey.webTools(transport:)` builds the agent's config from it.
4. **Interruptible tool calls.** `HarnessKernelConfig.interruptibleTools = [web_search, web_fetch]`. A pause cancels a call in flight within 150 ms instead of waiting 20-40 s. The call records nothing and is repeated on resume under the same key. Other tools still finish their call first (doc 17 s4).
5. **Deliverable and presence.**
   - The kernel prompt (static, no user data) tells the agent to search, read the best sources, and save the report once with `capture_note`. The report has a title, plain headings, figures with their dates, and a numbered Sources list cited as `[n]`. The agent then answers in two or three sentences.
   - Figures that the privacy guard redacted, which is often the case for amounts read on the web, are written as placeholders. The phone puts the real values back when it saves the note.
   - The step line shows "Searching the web", "Reading a page", and "Writing the report". "Writing the report" is a status-only step: the model is streaming a `capture_note` call in a run that used the web tools.
   - At the end the Stage shows the short answer with **Open**, which opens the saved report (`HarnessKernel.savedNotes`, newest note that still exists), and Copy.

### Evidence

- **Kit tests.** `scripts/mac.sh test kit` passes. The new suites are `WebSearchWireTests`, `HTMLTextTests`, `WebGuardTests`, `WebToolTests`, `KernelResearchTests` and `OwnerResearchCaseTests` (rules and real Jev). The router and policy tests were updated.
- **Simulator E2E** (`scripts/presence-e2e.sh`, `-HiHarnessScript research`: a scripted model and a scripted web, no network). Run in en and zh-Hans.
  - `testResearchStartsByItselfPausesKillsResumesAndOpensTheReport`:
    1. A plain send starts the task (no menu), and the Live Activity starts.
    2. The card shows "Searching the web".
    3. The card shows "Reading a page", and Pause is pressed during the 8 s page read. The read is cancelled at once ("WEB fetch cancelled").
    4. The app is killed, relaunched, and is still paused.
    5. On Resume, only the page read is repeated and the search is not ("WEB search start: 1").
    6. The card shows "Writing the report", and the run finishes.
    7. Open shows the report with its sources.
    8. Journal: one result per call id, and one report note.
  - `testResearchKeepsGoingWhenTheOwnerLeavesAndComesBack`: Home is pressed mid-run, and the app is reactivated 8 s later. The run finished, and the Stage offers Open.
- **Live in the simulator, opt-in** (`HI_LIVE=1 KB_LANG=zh scripts/presence-e2e.sh testLiveResearchWithRealModelAndWeb`, using the dev build's DeepSeek and Gravitex keys):
  - The task started on the phone by itself, with the Trace line "在本机做 · 没有配对的电脑".
  - It made four real searches and kept running in the background while the app was left (`place=background`). The card showed "正在网上搜索" and then "正在写报告".
  - The run finished in 46 s. Open showed the "康冠科技（001308）调研报告" note with real figures, such as 3.47亿元 of credit impairment; amount placeholders were restored on the phone.
  - The real Dynamic Island was captured from the Home Screen (`XCUIScreen`): the compact island shows the official smiley (dark face) and the working spinner (`l04-island-zh-Hans.png`).
- **Live on the Mac, opt-in** (`HI_LIVE_WEB=1` with the keys from the environment, never printed): `ResearchLiveTests`.
  - One real search took 6.3 s and cited cninfo PDFs. Reading that PDF took 0.6 s and gave 8,097 characters.
  - The whole task on the real kernel (DeepSeek + Gravitex) took 56-85 s, in this order: search, fetch, more searches and fetches, "write_report", `capture_note`. The saved report was 2.5-3.9 k characters with numbered sources.
- **Regression.** `scripts/mac.sh test app` passes. `IntentUITests` passes in en and zh-Hans (`testAppCommandLineShowsApp` failed once in zh-Hans and passed on the rerun; it also passes on the base branch). The original presence E2E `testPauseKillRelaunchResumeFinishesWithoutRepeatingAStep` passes.
- **KeyboardUITests: three Pinyin cases fail on this simulator.** The cases are `testPinyinComposing`, `testPlusWhileComposingKeepsTextAndOpensMenuAbove` and `testTapBlankWhileComposingCommitsAndDismisses`; the error is "pinyin keyboard was not selected". The same failure happens on the unchanged base branch on the same simulator, so it is the simulator setup and not this change. The other KeyboardUITests pass. This stream does not touch the composer.
- **Screenshots and traces** are in `artifacts/r5/research/` (en, zh-Hans, background, live).

### Review follow-ups (2026-12-04)

- **Redirects.** URLSession no longer follows redirects for the web tools (`WebHTTP.session` with a refusing delegate). `web_fetch` follows them itself, at most 5 hops, and checks each `Location` (http(s), not private) before anything is sent; test `redirectsAreFollowedHopByHopAndNeverToAPrivateHost` (127.0.0.1 and 10.0.0.1 are never requested). The allow-list is not applied to hops (doc 17 s14.9 says why).
- **Evidence after compaction.** What `web_fetch` may read comes from every session entry, not the compacted context (`fetchEvidenceSurvivesCompaction`).
- **Pause, then a quick Resume.** A call cut by a pause is tagged (`ActiveRun.markCut`); the listener drops its marker by the tag, and the drive does not send the next request without it. Test `aQuickResumeAfterAPauseStillRepeatsTheCutCall` resumes from inside the cancelled call: the page read is repeated, nothing is lost.
- **Byte caps.** HTML and text 1.5 MB, PDF 8 MB (also when a PDF is sent as octet-stream), and HTML stripping stops when the task is cancelled. A page cut inside a UTF-8 character is still decoded as UTF-8.
- **Contact details.** The owner's phone, email, address and IP go out in a query or URL only when the value is in the owner's request or in this run's search results.
- **Open versus Keep.** The Stage offers neither until the note lookup has finished (an invisible stand-in holds the place), then the button fades in; `keepRun` also refuses while the lookup is pending or when the run saved a note.
- **403.** Only a key error marks the shared key rejected (`a403ThatIsNotAboutTheKeyLeavesTheSharedKeyAlone`).
- **Prompt.** Runs of five spaces from a broken line join are gone; a test keeps it that way.
- **E2E evidence.** `presence-e2e.sh` counts report notes in the `memories` table (the old `.dump` grep also counted the full-text index row, so it printed 2) and prints OK or FAIL.
- **Jev-ready invalidation.** A router test caches the rules' decision, switches the decider to Jev, and shows the cached decision survives without `invalidate()` and becomes task, phone, `phoneUnpaired` with it (`aDecisionCachedFromTheRulesIsDroppedWhenJevBecomesReady`). The app-side hook is the one-line `onReceive` in `V4Root`.

### Open

- Rules-only window: a request sent in the first seconds after a cold launch, before Jev is ready, is still kept as a note. That is the likely path for a cold launch from the Action Button or voice. The rules stay conservative on purpose (task below 0.8 is never started on a guess). Not changed here: making send wait up to about 1 s for a Jev load in progress when the rules give a near-threshold task belongs with the intent and voice streams.
- The Live Activity budget (one step update per 5 s, `PresenceCoalescer`) hides steps shorter than about 5 s. Real search and writing calls take 20-60 s, so they show.
- The expanded island and the Lock Screen card on a real iPhone 18 Pro Max are device checks. The simulator showed the compact island and the in-app mirror (doc 17 G14).

## Voice (owner items 5 and 6)

### 5. The mic button did nothing: what was wrong

- **Symptom on the phones.** Pressing the mic gave a small tap of haptics and then nothing. Settings showed Microphone "not asked yet", so the system prompt had never been shown.
- **Cause.** The first press went through `PermissionCoordinator.gate(.mic)`. Since UX v2 that call did not ask the system. It wrote a `needed` stream mark and waited for an in-page priming slip, whose Continue button would call `requestRecordPermission`.
  - The mark is written through `PermissionCoordinator.model`. Only `OnboardingSlips.register` ever set that property, and the UX v3 integration (c3775b1) deleted it. From then on `model` was nil, `setMark` returned at its first line, no mark was written, and nothing asked the system.
  - Even with the mark written, the path was fragile. The v4 `StageDriver` only noticed a `needed` mark among the last six entries. Marks are unique per (kind, key) and keep their first id, and the driver treats every mark id it sees at launch as already handled. So one stale mark would block every later press.
  - The same dead path also blocked the camera (`+` > Camera) and Photos (Settings > Screenshots saved automatically) on a fresh install. Both now ask at the moment of use too, and when either is off they say so with Open Settings (the camera on the Stage: "Camera is off.", Photos as a toast on the Settings page).
- **Fix.**
  - `gate` now asks the system directly at the moment of use, for the mic, camera, Photos and notifications. This follows spec 5.7: the person's press is the consent step, and the system prompt carries our usage string. Screen recording has no system prompt and keeps its primed flag.
  - Any stale `needed` mark is cleared.
  - `AppModel` sets `PermissionCoordinator.shared.model` again, so `denied` marks (the Trace's mic line) work.
- **Denied or restricted** (Screen Time and profiles report as denied):
  - Every press shows the Stage line "Microphone is off. It is off for Hi." with **Open Settings**. Before, this line appeared once per launch and later presses looked dead.
  - The press gives an error haptic.
  - The mic glyph stays `mic-off`.
- **Tests.**
  - `VoiceUITests.testFirstPressAsksThenRecords`: reset the permission, press, check that the real SpringBoard prompt appears, tap Allow, and check that the recorder runs (Stop).
  - `testDeniedShowsOpenSettings`: tap Don't Allow and check for the line and Open Settings. Relaunch, press again, and check that they appear again.
  - Both ran on the simulator in en and zh-Hans.

### 6. Ask Hi / 问 Hi (Action Button, Control, Back Tap, Siri)

- **One intent: `ListenIntent`, titled "Ask Hi".** It uses `.foreground(.immediate)`.
  - It calls `AppModel.listen.press()` in `perform`. `ListenCapture` is owned by `AppModel`, not by a view, so the microphone starts before Home has drawn. That includes a cold launch: the runtime hook is installed in `AppModel.init`.
  - Home adopts the running recorder as a locked recording through the new `MicGesture` input `externalStart`, so Stop, Done and Discard behave as usual.
  - Haptics: rigid on start, success on end.
  - On a cold launch the audio session can refuse to start until the scene is active. In that case the capture waits for the app to become active (up to 1.5 s) and tries once more.
- **Locked phone.** The press asks for Face ID, then listening starts. Apple does not let a third-party app start the mic on the Lock Screen (doc 20 section 3), so nothing pretends otherwise.
- **Ending a capture.**
  - **Second press:** running the intent again while listening ends the capture. A second press during an ordinary mic recording saves that recording.
  - **End of speech:** `HiCore.SpeechEndpointer`, a pure value type with unit tests:
    - If nothing is said within 4 s, the capture stops and nothing is kept.
    - After speech, it ends once there has been enough silence: about 1 s after a short sentence, growing to 2 s in a long recap.
    - New words in the live transcript, fillers included, count as speech.
    - The noise floor rises only on samples that are not speech, so a fan does not count as talking.
    - This is the first version. The audio and text turn models in doc 20 section 4 will replace the decision but keep its type.
  - Stop, Done or the Live Activity's stop also end the capture, and the transcript is still routed.
- **Routing.** What was said goes through the normal router (`NoteSession.routeDictation`, `via: .voice`). It does not touch the draft or its attachments.
  - **Note:** the voice memory is the note: audio plus transcript, saved before it was understood. Nothing else is created.
  - **Any other mode** (remind, recall, chat, task, reply, app): the router acts on the transcript, and the voice memory goes to Recently deleted (7 days). One thing said leaves one thing behind.
  - **Router failure** (no agent, nothing to reply to): the voice memory stays, with the usual toast.
- **Entry points.**
  - **Control `AskHiControl`** (kind `chat.anet.hi.control.listen`), for Settings > Action Button > Controls > ANet Hi > Ask Hi. It is also available in Control Center and on the Lock Screen.
  - **App Shortcuts:** "Ask ANet Hi / 问 ANet Hi" and "Note with ANet Hi / 用 ANet Hi 记一下". `INAlternativeAppNames: Hi` lets Siri also accept "Ask Hi" and "用 Hi 记一下".
  - **The old question-to-answer intent** is now titled "Ask Hi a question / 问一下 Hi", so the two no longer collide.
  - **`anethi://listen`** runs the same code path, in debug builds only (the UI tests use it). In a release build the link does not exist: any app or web page could otherwise bring Hi up recording with no gesture in Hi, and the routed transcript can act.
- **Settings > Capture.**
  - On phones with an Action Button (15 Pro and later, and the whole 16 family), an "Action Button / 操作按钮" row gives the exact path. Its value reads "Press it now to test / 现在按一下试试" until the Ask Hi control itself has started listening on this phone, then "Control reached Hi / 控件已接通". Siri, Back Tap shortcuts and the debug link do not set it (the control runs its own intent, `AskHiControlIntent`, hidden from Shortcuts). The value is `@AppStorage`, so it changes while Settings is open.
  - The Ask Hi control's glyph is Lucide `audio-lines` (`hi.audio-lines`, from `scripts/gen_symbols.py`), not the mic of "Record with Hi", so the two Hi controls are told apart in the Controls picker.
  - The Back Tap row (all phones, the guide for the 13 Pro Max) now says: in Shortcuts, add Ask Hi, then Settings > Accessibility > Touch > Back Tap > Double Tap > Ask Hi.
- **Verified on the simulator** (`VoiceUITests`, en and zh-Hans, screenshots in artifacts/r5/voice), with these tests:
  - Hi in the background -> `anethi://listen` -> the system prompt -> listening (Stop on Home, red dot "Listening").
  - Silence -> it ends after 4 s and keeps nothing.
  - A second press ends it; "remind me to call Mom tomorrow at 6pm" becomes a reminder receipt with Change, and the count goes up by exactly one.
  - Settings shows the guide (and, with `-HiActionButton 0`, only the Back Tap guide).
  - Cold launch: mic off -> Open Settings; first use -> prompt -> listening.
- **The simulator has no usable microphone.** The CI simulator is driven over SSH, and there macOS never grants the Simulator the Mac's microphone: `AVAudioEngine.inputNode` aborts the app inside AURemoteIO (RPC timeout; this crashed the first run).
  - The UI tests therefore pass `-HiFakeMic` (Debug only). It keeps the real permission prompt and the real voice memory, but uses no audio engine. `-HiListenSay` supplies the words.
  - Real audio, live captions and the end of speech on real speech are device checks.
- **Review fixes (round 5 review).**
  - **Stop once.** `VoiceRecorder.finish` is re-entrant-safe (`isFinishing`): while the live transcript finalizes (up to 3 s, with `isRecording` still true) a second stop returns at once and a cancel is ignored; a user stop that lands in a 60-minute segment roll runs after it. `ListenCapture.end` marks the capture as stopping before its first await; presses and the end-of-speech monitor leave a stopping capture alone. Before, Stop on Home plus the endpointer, or two quick presses, could end LiveSpeech twice, import an already moved file, fire the success haptic twice and lose the audio. Tests: `ListenTests.aSecondStopWhileFinishingDoesNothing` (unit), and `testAskHiSecondPressEndsAndRoutes` now presses a third time inside a 3 s fake finalize (`-HiFakeFinalize`) and checks exactly one reminder and no new capture.
  - **Save failures let go.** `VoiceRecorder.onSaveFailed` (and a stop that produced no saved file) clears the capture with `lastEnd = failed`, instead of a capture that shows as running forever.
  - **Mic off on a cold launch.** A press that finds the mic off before any Home session exists is buffered (`pendingDenied`) and shown when Home installs `onDenied`: "Microphone is off" with Open Settings, not a silent Home. Tests: `ListenTests.aDenialBeforeHomeExistsIsShownWhenHomeArrives` (the buffering), and `testAskHiColdLaunchWithTheMicOffSaysSo` end to end (Don't Allow on a cold-launch prompt, then a cold launch with the mic off; `-HiListenAtLaunch` presses as soon as the runtime hook exists, like the intent). On the simulator Home's session is installed before that press, so the UI test proves the outcome but not the race; the unit test covers the race.
  - **Cold launch, first use.** `testAskHiColdLaunchAsksThenListens`: the link launches the terminated app, the system prompt comes, Allow -> listening.
  - **The draft's mode is kept.** Routing a dictation no longer clears the mode picked by hand for the draft being typed: `IntentRouter.resolveSaid` / `sendSaid` judge what was said with no hand-picked mode and leave `manual` and the mode word alone (`IntentRouterTests.somethingSaidIgnoresAndKeepsTheDraftsManualMode`).
  - **Settings evidence.** The guide tests scroll a third of a screen at a time and assert the row is on screen; a second test runs with `-HiActionButton 0` (the 13 Pro Max layout): no Action Button row, the Back Tap guide visible.
- **What the simulator does not prove.** Every VoiceUITest runs with `-HiFakeMic`, so AVAudioSession, AVAudioEngine, live captions, the recording Live Activity and the end of speech on real audio are not exercised; neither are `ListenIntent`, `AskHiControlIntent` or the Action Button (the tests drive the debug link, which calls the same `ListenCapture.press`). These are the device checks below.
- **Device checks for the lead (iPhone 18 Pro Max unless noted).**
  1. Fresh install, tap the mic on Home: the system prompt appears at once; Allow; recording starts with live captions; Stop saves a voice memory with a transcript.
  2. Settings > Action Button > Controls > ANet Hi > Ask Hi (its glyph is audio lines, not the mic). Kill Hi. Press the Action Button on the Lock Screen: Face ID, then Hi opens already listening (mic indicator and Stop on Home, red dot). Back in Hi > Settings > Capture the Action Button row now reads "Control reached Hi".
  3. Say "remind me to call Mom tomorrow at 6pm" and stop talking: it ends by itself about 1 s later and Home shows the reminder receipt with Change; no extra voice memory.
  4. Press, say a long sentence, press again before you stop: it ends on the press, once (one success haptic, one item).
  5. Press and say nothing: after about 4 s it stops quietly and keeps nothing.
  6. Settings > Privacy & Security > Microphone > ANet Hi off. Kill Hi, press the Action Button: Hi opens with "Microphone is off." and Open Settings.
  7. Siri: "Ask ANet Hi" (and "问 ANet Hi" with Chinese Siri) runs the same listening.
  8. iPhone 13 Pro Max: Settings > Capture shows no Action Button row; the Back Tap guide; set it up and double-tap the back: Hi opens listening.
  9. `+` > Camera with the camera off for Hi: "Camera is off." with Open Settings.
- **Not done here.**
  - Spoken questions and the at-most-two follow-up questions (doc 20 section 5).
  - The audio storage cap (section 6).
  - "A press within 10 s after an answer continues the same conversation".

Each stream writes its own section; keep edits inside yours.

## Motion (stream "motion": owner items 2, 3, 4)

Branch `p5/motion`. Evidence: `/data/projs/anet-ios/artifacts/r5/motion/` (60 fps simulator recordings, frame sheets, screenshots).

### a. The composer follows the keyboard (owner item 2)

**What was wrong (measured, not guessed).** Recordings of a timed focus / blur (`-HiScene motion-focus`, 428 pt) were cut into
60 fps frames; a script read the keyboard top and the first Stage text row in every frame (`before-428.mp4`, `before-428-*-frames.png`).

| | focus | blur |
|---|---|---|
| before | Stage jumped 15 pt one frame before the keyboard moved, then drifted 32 pt against the keyboard while it moved; the composer box and the mode word were drawn at their END position at once, ~300 pt above the field that was still travelling with the keyboard ("ghost box"). | Stage jumped 40 pt one frame before the keyboard started down, then settled 40 pt after it stopped. |
| after | distance Stage text to keyboard top changes smoothly and monotonically from rest to end (347 -> 316 pt at 428, 382 -> 350 pt at 375), from the first frame the keyboard moves; no ghost. | same, no early jump (`after-428-*-frames.png`, `after-375-*-frames.png`). |

Causes: (1) the composer changed shape (pill -> two rows) on the focus flag, one transaction before the keyboard moved, with a
250 ms animation of its own inside `ShInputGroup`; (2) the 8 pt gap above the keyboard was keyed on focus too; (3) the focus ring
faded with a SwiftUI animation: a layer under a SwiftUI animation is not carried by the keyboard's animation and lands at its end
position at once; (4) the Trace row collapsed to 0 when the trace cleared on blur (an empty `ZStack` ignored its min height).

Rules now (`HomeStage`, `HomeComposer`, `ShInputGroup`):

1. Home rides SwiftUI's own keyboard avoidance. It moves existing layers on the keyboard's exact curve in the render server.
2. Nothing the keyboard moves changes shape in that transaction. **Focus = move; first character = grow.** The pill goes up with the
   keyboard unchanged; it grows to two rows (mode word, Send) when the first character or a recording arrives, with the native
   `.smooth` spring (`Motion.td.layout`, 350 ms, no bounce) while the keyboard is still. One thing at a time: there is nothing to
   send, so nothing to name, before the first character. The placeholder leaves with the first character without a cross-fade.
3. Nothing the keyboard moves runs a SwiftUI animation of its own at focus time: the focus ring switches instantly.
4. The one keyboard-driven change, the 8 pt gap, is derived from Home's own geometry (`HomeMetrics.keyboardUp`) inside the keyboard's
   transaction, never from the focus flag.
5. The Trace row keeps its 44 pt when empty.
6. What fades IN on the Stage when the keyboard goes down (greeting, Hi's mark) waits `HomeMetrics.keyboardSettle` (300 ms):
   the Stage's scroll view is still growing then and clipped the top of the fading greeting at 375 pt.
7. The way back follows rule 2 (review). A send that puts the keyboard away (Keep, Remind, Task, an approval reply) used to collapse
   the composer on its own 350 ms spring while the keyboard moved: `perform` clears the draft one main-actor turn after `focused =
   false`. Recorded (`send/before-428-send-keep-frames.png`, frames 14-30): the mode word floats above a collapsing box that leaves the
   keyboard top. Now the composer holds its two-row shape until the keyboard has landed (`ShKeyboard.waitUntilHidden`), then
   collapses with `Motion.td.layout` (`send/after-*-send-keep-frames.png`: the box rides down intact, lands, then collapses 250 ms
   later). The mode word is hidden while held and through the collapse (it would name the empty field's mode). A recording started
   with the keyboard up grows only once the keyboard is down (`ShKeyboard.isVisible` false on `didHide`). Scene: `-HiScene
   motion-send` (type, send as Keep, 3 cycles); `-HiMotionNoHold 1` replays the old behaviour for "before".
   The collapse needs the main actor after the keyboard's `didHide`; while the send's own work (`perform`: router, store) holds the
   main actor it waits. Measured on the simulator: 250-300 ms after landing on most sends, up to ~700 ms on some (428 first send,
   375 second send, where it came together with the Trace update). The box stays whole and still meanwhile; it never moves on its own
   while the keyboard moves.

Expansion rule (`HomeComposer.expands`, tested in `HomeMotionTests`): two rows when there is something to send or being written:
committed text, marked pinyin text (the full line width for the first composition too: spec harness 10.1 item 5 asks 20 CJK
characters on line one at 428), an attachment (Send is available, so the mode word must say what it will do), a recording with
the keyboard down, or a held send. Focus alone is never an input. This revises harness spec 10.1 item 5 ("expands when focused");
the spec now points here.

Tried and rejected: inset Home by the keyboard notifications in a SwiftUI spring fitted to the keyboard (curve 7 measured as a
critically damped spring, response 0.26 s show / 0.285 s hide). Coherent, but it starts 1-3 app frames after the keyboard and fell up
to 100 pt behind on a loaded simulator. The render-server path has no such lag.

Also touched: the mode word was parked in a zero-width frame while hidden and slid in from there; it now waits, hidden, on the row
it will appear on. The menu rows stayed invisible on the first open when a quick swipe was already past 2 % on the panel's first frame
(`onChange(initial: true)`).

Simulator note for the keyboard UI tests: a fresh simulator has only the system language's keyboard; `KeyboardUITests` expects English,
Pinyin and Emoji (`defaults write -g AppleKeyboards` as on the IME simulator), otherwise its three pinyin cases fail for that reason alone.
With the keyboards set (`ANetHi MOTION` 428 and `ANetHi MOTION mini` 375), all 11 cases pass in en and zh-Hans at both widths,
including the pinyin cases (the composer now grows on the first marked letter: `tests/composer-pinyin-candidates.*.png`).

### b. Swipe right anywhere on Home opens the menu (owner item 3)

The window-level pan (`MenuPanInstaller`, numbers in `MenuPanTargets`) already followed the finger, rubber-banded and settled by
velocity. Why it felt hard:

- **The begin check failed slow swipes.** UIKit asks `gestureRecognizerShouldBegin` once, right after its own ~10 pt hysteresis, with
  the translation since that point (logged: 2-3 pt); the rule then demanded 10 pt in x, so a slow or slightly diagonal swipe failed the
  recognizer for the whole touch. Now the check only reads the direction (x >= 1 pt and |dx| > 1.5 |dy|); vertical drags still never
  begin.
- **Undecided until 10 pt (review).** Reading a direction from 2-3 pt lets finger jitter decide: a vertical scroll of a long answer
  that wiggles sideways just when UIKit asks begins the recognizer, and `.began` used to resign the keyboard and cancel the touch
  targets at once (reproduced with a synthesized path on the old code: the keyboard dropped). Now `.began` does nothing; the drag
  stays undecided until it has travelled `slop` (10 pt) more, then `MenuPanTargets.commitment` decides by that whole travel:
  horizontal-dominant in the menu's direction commits (progress, keyboard resign, touch-target cancel), anything else cancels the
  recognizer with no side effect (logged `reject t=4,-9`). The same applies to a vertical scroll of the open menu's list. A flick
  shorter than 10 pt after UIKit's hysteresis does nothing.
- **The drag did not own the finger.** The window pan runs simultaneously with everything, so a button under the start point still
  fired on lift: a left swipe along a menu row closed the menu and opened that page; a right swipe along the Trace row opened its Peek
  (and the menu did not open). Once the drag begins it now cancels the recognizers under the finger below the window (scroll views
  keep their pan; the one that mattered was the scroll view's delayed-touches recognizer). Debug builds log every begin decision
  (`category == "menupan"`).
- **Writing blocked it.** Keyboard up / composer focused blocked opening, also from the edge. Now a right swipe opens the menu while
  writing too, and the keyboard goes down (the draft stays). Still blocked: a live text selection, IME composition (resigning would
  commit raw pinyin), a drag that starts inside the text being edited, recording, hold-to-approve, any overlay.
- **The area.** All of Home now (top bar included); the composer keeps its exclusion (only the 28 pt edge works over it); a child that
  scrolls sideways claims a sideways drag first (generic check for any horizontally scrollable `UIScrollView` under the finger; the
  card shelf does not scroll, so a swipe that starts on a card opens the menu and does not tap the card).

Tests: `MenuPanTargetsTests` (begin rule, slow swipe, keyboard-up case, commitment), `MenuSwipeUITests` (mid-Stage, slow diagonal,
top bar, edge, while writing, over the cards (probe asserted, no card tapped), along the Trace row without firing it; swipe left along
a menu row closes and the page probe (`page.destination`, Debug) still says `home`; vertical drag, drag in the edited text, composer,
live selection do not open; a vertical drag with a sideways wiggle at the hysteresis point while writing keeps the keyboard and never
mounts a menu row; the same wiggle followed by a right swipe still opens). The wiggle tests drive a cornered touch path through
XCUIAutomation's event synthesis (`TouchPath`, Objective-C runtime, test target only); XCUITest's public drag is a straight line.

### c. Hi's mark (owner item 4)

The owner saw the smiley nowhere. Where it belongs, following "without thought" and emptiness: **the mark marks Hi speaking.**

- **Stage:** the full mark, 28 pt, left on the text gutter (x 24), 16 pt above the first line of whatever Hi says: the greeting, an empty
  Home, an answer from thinking to done, a notice, a running task. Not above your own voice (recording) or a decision (approval).
  It steps back as you write (with the greeting on focus; for an answer on the first character) and returns after the keyboard settles.
  Static: it never takes part in the occupant swap (no blur, no offset, no transition); showing and hiding fade its container only.
  Over a recording or an approval it is not in the layout at all (review): an invisible 44 pt block there pushed a near-fitting
  approval into scrolling and hid the cards 44 pt sooner. Where it shows it counts for the card shelf's fit rule (clear space).
  "Alive" while thinking / working comes from the line under it (shimmer, step line), never from the mark.
- **Menu header:** the mark (28 pt) before `Hi`, replacing the text-only brand (10.3.7 removed the red dot there because red means
  "waiting for you"; the smiley's red ring is the brand, not a dot or badge, so the rule holds).
- Faces: `AnetSmiley(face: .auto)`: light face on light paper, dark face in Dark Mode; 28 > 24 so never the small dark-only mark.
  Clear space >= 7 pt on every side (gutter 24, 16 to the text, empty paper above and right). Decorative for VoiceOver.

Screenshots: `shots/` (first run, greeting, thinking, run, answer, cards, menu × en / zh-Hans × light / dark × 428 / 375).

### Device checks for the lead (iPhone 18 Pro Max, 120 Hz)

1. Home with an answer: tap the composer. The pill rides up glued to the keyboard top in one movement; nothing (box, ring, mode word)
   arrives early or late; no jump before the keyboard starts. Tap blank Stage: it rides down the same way.
2. Type one letter: the pill grows upward to two rows (mode word appears bottom-left); the placeholder is gone at once.
3. Greeting: focus fades the greeting and the mark as they move; blur brings them back after the keyboard has landed, not clipped.
4. Swipe right slowly from the middle of the Stage, from the top bar, over a card (no card opens), and while the keyboard is up (it
   goes down, the draft stays). Vertical scroll of a long answer never opens the menu; a drag inside the text being edited moves the
   cursor, not the menu.
5. Hi's mark above the greeting, a thinking answer and a running task, light and dark; in the menu header beside `Hi`.

### Review round (round 5 review findings, motion)

Fixed: menu drag undecided until 10 pt (b); send and recording keep the composer's shape while the keyboard moves (a, rule 7);
expansion also for marked text and attachments, spec 10.1 item 5 now points here (a); Hi's mark out of the layout over recording
and approval (c); tests: card probe asserted unconditionally, menu-row swipe asserts the page probe, two wiggle-path tests.

Results (`/data/projs/anet-ios/artifacts/r5/motion/tests/*.summary.json`, xcresult summaries): `MenuSwipeUITests` 14/14 (428 en,
428 zh-Hans, 375 en); `CardsUITests` 17/17 (428, 375; fit and hysteresis included); `KeyboardUITests` 11/11 (en and zh-Hans at 428
and 375); `MenuPanTargetsTests` + `MenuDestinationTests` 23/23; `HomeMotionTests` 5/5. The drift test was also run against the
previous pan code: it failed there ("the keyboard stays"), so it guards the case. Send recordings: `send/` (before/after × 428/375,
60 fps frame sheets).

