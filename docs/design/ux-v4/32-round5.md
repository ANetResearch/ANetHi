# 32 · Round 5 (owner feedback 2026-12-04)

Each stream adds its own section below. Keep edits inside your own section.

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
