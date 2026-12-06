# 33 · Round 6

## voice

Owner items 1 and 7 (iPhone 18 Pro Max, 2026-12-06): "帮我调研一下康冠科技，形成一份报告" said into the Home mic produced
"Kept: voice"; "30s后提醒我一下" must ring in 30 s; the Action Button should start recording from the locked screen.

### 1. The Home mic goes through the router

- **Cause.** Only "Ask Hi" captures (Action Button, Control, Siri, `anethi://listen`) were routed (`ListenCapture.voiceFinished` ->
  `NoteSession.routeDictation`). A recording made with the Home mic was saved and transcribed, and that was all: the Trace said
  "Kept: voice, 0:05".
- **Now.** A Home mic recording is followed from its start (`ListenCapture.follow`, in `MicGesture.startVoice`). When its
  transcript is in, the words go to `IntentRouter.sendSaid` with `via: .voice`, exactly like typed text and Ask Hi:
  research -> task on this phone, "30s后提醒我一下" -> remind, a plain memo -> Keep (with the router's receipt and Change).
  - Discard and the hold-to-talk Undo stop the follow (`unfollow`): nothing thrown away is routed. The router's receipt replaces
    the Undo; Change -> Keep is the way back.
  - No words (silence, transcription failed): the voice memory stays as it is, as before.
  - A Home recording longer than 2 minutes (`ListenCapture.routeLimit`) is a recap (doc 20 scenario B) and stays a voice memory;
    a meeting transcript is not read as one request. Ask Hi captures are always routed (as in round 5).
  - Recordings that are not followed stay voice memories: "Record with Hi" (the control and its shortcut), recovered orphans,
    a retried transcription.
- **Honest state while it happens.** The Trace says "Transcribing…" while the words are being written, then "Understanding…"
  (`trace.deciding`) while the router decides (Jev may still be loading on a cold launch: `settleBeforeSend`), then the router's
  receipt. It never says "Kept: voice" for words that are on their way to a task or a reminder. After the 5 s Change window the
  Trace keeps saying what the voice memory became (`NoteSession.voiceTraces`, this launch only).
- **The audio stays with what was made** (doc 20 section 6). `SendInput.source` carries the voice memory's id; the router keeps and
  reminds through `IntentEnvironment.keepSaid` / `unkeepSaid` (defaults keep the old behaviour for other environments):
  - Keep: the voice memory is the note (audio + transcript); nothing is written again.
  - Remind: the voice memory becomes the to-do (marked "To-do · time", notification or alarm scheduled with its id).
  - Task: the task starts with the transcript; the voice memory stays as its source, tagged "Task / 任务".
  - A question, a reply, an app command: the answer is what stays; the voice memory moves to Recently deleted (7 days), as in
    round 5 (one question, one thing left behind).
  - Change within 5 s settles the voice memory again for the new mode (`settleVoice`): undoing Keep / Remind only takes off the
    to-do mark (the recording stays); Change from a question back to Keep restores the memory from Recently deleted.
  - Before round 6 a voice reminder deleted the recording and wrote the words again as a text note.

### 2. Short and relative reminder times

- `ReminderTime` parses seconds and minutes in zh and en, both word orders: "30s后", "30秒后", "30 秒钟后", "十秒后", "半分钟后",
  "一分钟后", "过5分钟", "过半分钟", "5分钟以后", "两分钟之后", "5min后", "in 30 seconds", "in 30s", "in a minute", "in 5 min",
  "in half a minute", "in ten minutes", "in a couple of minutes", "after 5 minutes", "30 seconds from now". "超过 / 经过 / 不过 …"
  and "…前 / ago" are not durations from now.
- The date is exactly now + the duration. Before, relative times were floored to the minute, so "in 30 seconds" could land on the
  current minute (in the past). `ReminderDue.after` keeps the duration as said.
- **Firing.** A duration from now is a `UNTimeIntervalNotificationTrigger` counted from the moment it is scheduled to the said
  time (if the first-use permission prompt took 4 s, it still rings 30 s after the words; never less than 1 s). A clock time or a
  date stays a calendar trigger (follows the wall clock), now with seconds. Reminders are presented in the foreground too
  (`ForegroundNotice.reminder`: banner, list, sound).
- **Alarms.** `ReminderTime.asksForAlarm`: "闹钟", "闹铃", "叫醒我", "叫我起床", "alarm", "wake me (up)". Then `HiAlarms` sets an
  AlarmKit alarm at that date (fixed schedule, no countdown, so nothing new appears in the Dynamic Island before it rings). The
  permission is asked at that moment, once (`NSAlarmKitUsageDescription`). Denied: a notification is set instead and the receipt
  says "Reminder in 1 minute · alarms off / 1 分钟后提醒你 · 闹钟未开启". Change / undo cancels the alarm too.
- **Receipt.** Right after the send a duration is said back as said: "Reminder in 30 seconds / 30 秒后提醒你", "Alarm in 1 minute /
  1 分钟后响铃", "Reminder in 1 min 30 s". From an hour and a half up, and on the line that stays on after the window, the clock
  time is said ("Reminder today at 3:00 PM"), since a duration would go stale.

### 3. Action Button from the locked screen

- `ListenIntent` and `AskHiControlIntent` are now `AudioRecordingIntent`s with `supportedModes [.background, .foreground(.dynamic)]`
  and `authenticationPolicy .alwaysAllowed`, so the press runs in Hi's process without unlocking first. `AskHiPress.run`:
  - Hi in front: listen there (round 5 path).
  - Recording: a second press ends it.
  - Not in front, phone unlocked (protected data available): `continueInForeground(alwaysConfirm: false)` and listen in front.
  - Not in front, phone locked, mic permission granted: `ListenCapture.pressInBackground` requests the recording Live Activity
    first (AudioRecordingIntent requires it to exist when recording begins), then `setCategory` / `setActive(true)` from inside
    the intent, then the engine; it counts as recording when the first audio buffer arrives within 1.2 s. Then
    `continueInForeground` asks for Face ID while the recording already runs; after unlock, Home adopts the capture. If the phone
    is not unlocked, the recording goes on, ends by itself (end of speech / second press) and is routed when Hi is next in front.
  - Refused (session error, no audio): the Live Activity is ended, Hi is opened (Face ID) and listens in front.
  - The intent ran outside Hi's process (the widget extension) or before Hi's hooks: an App Group request makes Hi listen when it
    comes to the front.
- **Diagnostic** (Debug builds, Settings > Developer): the last such press: time, path (`background-recording`,
  `background-failed-opened`, `background-no-audio-opened`, `unlocked-opened`, `no-permission-opened`, `second-press-ended`,
  `not-in-app-opened`), app state / locked / from the control, the audio session step and OSStatus (with its four characters,
  e.g. `active 561015905 '!pla'`), the Live Activity request result, ms to the first audio buffer, ms to listening in front (or the
  `continueInForeground` error). A Debug switch there tries the background start even when the phone is unlocked. Codes and
  timings only, never audio or words.
- **What is and is not possible** (as far as can be known without the device run):
  - Possible: one press with the phone locked opens Hi listening after Face ID (the round 5 path, kept as the fallback); once
    recording, it continues on the Lock Screen with the compact recording Live Activity (dot + timer, unchanged size).
  - Not available to third-party apps, per Apple DTS (forum 856176, Nov 2026) and reports (forums 836958, 815725): starting the
    microphone from the background / Lock Screen outside CallKit and PushToTalk; `setActive` fails with 561015905 ('!pla',
    cannot start playing/recording in the background) or "Target is not foreground". The AudioRecordingIntent attempt is
    implemented properly anyway; the diagnostic will show `background-failed-opened` with that code if the system still refuses
    on iOS 26/27, or `background-recording` with the time to the first buffer if it allows it.
  - Not done: PushToTalk (an App Review question for an assistant; only if the owner wants it).
- **The control is listed.** `AskHiControl` (kind `chat.anet.hi.control.listen`) is in `HiWidgets` (first in the bundle), display
  name "Ask Hi / 问 Hi", description en/zh in the widget catalog, glyph `hi.audio-lines`.
- **Settings guide** now names the real path (iOS 26): "Settings > Action Button, swipe to Controls > Choose a Control > ANet Hi >
  Ask Hi" / "设置 › 操作按钮，滑到「控制」› 选取控制 › ANet Hi › 问 Hi". The zh name of Apple's "Choose a Control" button is a device
  check.

### Tests

- HiKit: `ReminderTimeTests` (seconds / minutes table, exact dates off the minute, not-durations, alarm words),
  `IntentRouterTests` (said words kept in their own memory, Change leaves it, 30 s reminder with the duration, typed reminders
  unchanged, alarm states), `RulesDeciderTests` ("30s后提醒我一下", "remind me in 30 seconds" -> remind).
- App: `ListenTests` (Home recordings routed once transcribed; discarded / silent / unfollowed not routed; diagnostic codes and
  persistence; time-interval triggers; receipt durations), `IntentSurfaceTests` (fixture alarms, short receipts in en / zh, copy
  for the alarm states).
- UI (simulator, `-HiFakeMic`, en and zh-Hans): `VoiceUITests.testHomeMicResearchStartsATask`, `testHomeMicThirtySecondsIsAReminder`,
  `testHomeMicPlainMemoIsKept`, the round 5 Ask Hi tests, the Settings guide; `IntentUITests.testShortReminderSaysInThirtySeconds`,
  `testAlarmWordsSetAnAlarmOrSayAlarmsAreOff`.

### Device checks (iPhone 18 Pro Max)

1. Home mic: say "帮我调研一下康冠科技，形成一份报告", stop. Trace: "Transcribing…" -> "Understanding…" -> "Task started on this
   phone"; the run card on the Stage; the voice memory in the stream tagged "任务", its audio plays.
2. Home mic: "30s后提醒我一下". Receipt "30 秒后提醒你"; stay in Hi: the banner comes 30 s after you stopped talking (sound);
   lock the phone and try again: the notification on the Lock Screen. The voice memory is the to-do and keeps its audio.
3. Home mic: "一分钟后叫醒我". First time: the AlarmKit permission prompt; Allow -> "1 分钟后响铃", the alarm rings full screen in
   a minute. Settings > ANet Hi > Alarms off, repeat: "1 分钟后提醒你 · 闹钟未开启" and a notification.
4. Home mic: "停车在B2-35": "已记下" with Change; one voice memory with audio + transcript.
5. Action Button with Ask Hi, phone locked for more than 10 s, Hi in the background: press. Then Settings > Developer > "Action
   Button, last press away from Hi": record the path, audio session line, Live Activity, first audio and listening times.
   Expected per Apple: `background-failed-opened`, `active 561015905 '!pla'`, Face ID, then listening. If it says
   `background-recording`: the recording Live Activity (compact: dot + timer) was on the Lock Screen before Face ID.
6. Same with Hi killed (cold launch from the Lock Screen), and with the phone unlocked (`unlocked-opened`, listening in about a
   second as in round 5).
7. Settings > Action Button: swipe to Controls, Choose a Control: "ANet Hi" lists "Ask Hi" (zh: "问 Hi") with the audio-lines
   glyph; check the zh label of "Choose a Control" against the guide.

### Results (simulator "ANetHi R6VOICE", iPhone 18 Pro, iOS 27.2 SDK)

- HiKit `HiIntentTests`: 175 tests passed (Jev golden included).
- App `ListenTests` + `IntentSurfaceTests`: 20 passed.
- `VoiceUITests` (12) passed in en and zh-Hans. One earlier en run of the three Home mic tests failed twice with no voice memory
  saved at all (`memories=0 entries=0`); not reproduced in the next three runs (en x2, zh). `debug.counts` now also carries the
  router's last mode (`out=`) to tell a mis-route from a recording that never landed, if it shows up again.
- `IntentUITests` (7 targeted: short reminder, alarms, reminder, notifications off, task, note, Change) passed in en and zh-Hans.
- Device-SDK compile (`check-device`) succeeded; `NSAlarmKitUsageDescription` is in the built Info.plist.


## photo

Owner item 3: "Taking a photo just kept it without understanding. Hi should understand the image and ask what the owner wants to do with it."
Binding rule from it: a photo or screenshot sent without words is never silently kept. Contract in `docs/design/intent/00-spec.md` §7.1.

### The moment

One thing at a time, little text. The photo arrives in the composer as before (a quiet `Photo` badge). Within about half a second (the
on-device analysis that already ran for the router, now also reading barcodes / QR codes, a document outline and a face count) the Stage
asks:

```
A receipt                                  <- what Hi saw, one muted line, or nothing
What should I do with this?                <- the question, Stage size
( Keep as a document ) ( Ask about it ) ( Remind me )
```

zh-Hans: 一张小票 / 这张要做什么？/ 存为文档 · 问问这张 · 提醒我.

- The seen line proves understanding without describing the photo: a link's host, "A receipt", "A document", the first line of text in
  quotes, "3 people" (a count, never who), "Food" / "A place" / "An object". When nothing was found it is absent and the question stands alone.
- The answers come from what was found (table in §7.1): a link offers Open the link; a receipt or document Keep as a document; text Keep
  the text; nothing Keep it. Every set has exactly one way to keep, and Ask about it. Never more than three. They are quiet outline pills
  that wrap at 375 pt; none is styled as the default, because the owner, not Hi, decides.
- The composer stays as it was, open for any answer. With only the photo the primary button is the mic (say it), and the mode word steps
  back, because Send would have nothing to decide on. Typing brings Send and the mode word back; the word now judges the words with the
  photo's text and scene as context. Speaking answers the question: the transcript goes through the router with the photo.
- Ask about it puts the cursor in the composer with Chat chosen; Remind me writes "Remind me" and chooses Remind, so the owner says when.
  The keeping answers act at once, through the router (the Trace line, Change and undo are the usual ones).
- Nothing is lost. The question stays while its photo is in the draft, through typing; a recording or an approval may take the Stage,
  the question waits behind it and comes back. Removing the badge removes the question. Leaving the app without answering keeps the
  photo (and any words typed), and on return a single toast says "Kept the photo you left" / "你留下的照片已记下".
- No cloud vision. The image never leaves the phone; a chosen answer sends only the recognised text and scene words, as before.

### Why not keep it and ask afterwards

Keep-then-ask leaves a note the owner did not choose and a question about something already done; the round 5 owner test showed exactly
that feeling ("just kept it"). Asking first costs one tap for the plain keep and gives every other intent a direct path.

### Implementation

- `HiIntent/PhotoQuestion.swift`: `PhotoQuestion.asks`, `PhotoFindings`, `suggestions(for:)`, `seen(_:)`, link safety (http/https only,
  a lone domain-like line counts as a link, a paragraph with a link is text). Pure; `PhotoQuestionTests` (16 cases).
- `MediaAnalyzer`: barcodes, document outline, face count in the same parallel pass, same 1.5 s limit.
- `StageNotice.Kind.question` + `QuestionStage` (generic: detail, title, wrapping answers). No new `StageOccupant` case and no change to
  `StageState`; the question is a notice to the arbiter (waits behind recording / approval, demoted by a send).
- `NoteSession+PhotoQuestion.swift`: `photoQuestion`, `awaitsWords`, `updatePhotoQuestion` (from `refreshModeWord`), the answers
  (`StageDriver.answerPhoto`), keep-on-leave in a background task (expiration handler is an explicit `@Sendable` closure that asserts
  the main actor), the Stage sync.
- Voice: `routeDictation` sends the transcript with the photo while the question stands (minimal change, marked "Round 6").

### Tests and evidence

- Unit: `PhotoQuestionTests` (suggestion mapping, seen line, link safety, thresholds, several photos, media context).
- UI (IntentUITests, en and zh-Hans): `testImageWithoutWordsAsksWhatToDo` (replaces `testImageWithoutWordsDefaultsToKeep`),
  `testPhotoQuestionFollowsWhatWasFound` (text screenshot, photo of an object, QR code, receipt; real Vision on fixtures in
  `App/UITests/Fixtures/`), `testTypedAnswerGoesWithThePhoto`, `testLeavingWithoutAnsweringKeepsThePhoto`.
- Screenshots: `artifacts/r6/photo/{en428,zh428,en375,zh375}/` (`photo-<kind>.<lang>.<width>.png`; 428 = iPhone 13 Pro Max sim, 375 = iPhone 13 mini sim).
- Results: HiIntentTests 183/183; IntentUITests en 19/19 at 428; photo tests zh-Hans at 428 and en / zh-Hans at 375 pass.
