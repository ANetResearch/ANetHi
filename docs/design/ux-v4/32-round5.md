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
