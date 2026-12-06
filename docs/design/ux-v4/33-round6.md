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


## history

Stream `history`, branch `p6/history`. Owner items 4 (the research report stays huge on Home and cannot be collapsed) and 5 (scrolling up
on Home shows nothing; it should reveal the past like Telegram). Evidence: `/data/projs/anet-ios/artifacts/r6/history/`.

### 5. The past above the present

**Shape.** Home's Stage scroll view now holds two things in one `LazyVStack`: the history (oldest day at the top) and, last, the present
block (Hi's mark + the one Stage occupant) with a minimum height of the whole Stage zone. So at rest the viewport is exactly the present:
the greeting, an answer, a run, empty paper; nothing of the past is in view and A2 (one thing + one Trace line) holds on the first screen.
Scrolling up (finger moves down) slides the present down and the past comes in from above, newest just above the present. Telegram's
order, no inversion trick: the scroll view is anchored to the bottom (`defaultScrollAnchor(.bottom)`, all roles), so a page arriving above
or a row measuring taller than its estimate changes content above the viewport and never moves what is on screen.

**Rows, no bubbles.** Bubbles say "two parties in a chat"; Hi is mostly a notebook that answers sometimes, and boxes on prose are against
A6 and the emptiness concept. A row is plain text on paper with the 24 pt gutter of the Stage: the owner's words in Geist 14 muted (small,
grey: they wrote it, they know it), Hi's words in Geist 16 foreground (normal text: an answer, a run's result, a report's title), one meta
line in 13 muted with a 12 pt Lucide glyph only where there are no words (a photo, a link, a file, a reminder's tag `To-do · Fri 09:00`,
a task's end: `Done on your computer`, `Didn't finish`). Clipped to 3 lines (owner) / 4 lines (Hi); the Peek has the rest. The whole row is
one ghost `ShButton` (44 pt target, pressed tint), so it is a real control for VoiceOver ("You: ... . Hi: ...").

**Days.** `LazyVStack(pinnedViews: .sectionHeaders)`: one section per day, its header a `ShBadge(.secondary)` chip at the gutter (Today,
Yesterday, `Mon 30 Nov`, with the year when not this year). The chip of the day on screen sticks to the top of the Stage while that
day scrolls. The top fade (2.4) is off while history is in view (it would fade the sticky chip); the card shelf steps aside too (it
belongs to the present: `CardShelf(away:)`).

**What is in it (nothing new is stored).** `HistoryFeed` (HiCore) reads the vault: memories (typed notes, voice, photos, screenshots, links,
files, Hi's documents and kept results), asks (question + answer) and tasks sent to the computer; deleted rows and the internal `hrun_`
tasks are not history. The app adds what the vault does not hold: the local agent's runs from its journal (`LocalAgent.Environment.archive`,
newest 500, plus the runs in memory, with their results and report) and this launch's chat turns (chat answers are never stored, a kept
one is a memory: the run / chat row replaces its `mem_<id>` copy). Whatever is on the Stage now or queued behind it is left out
(`StageState.presentIDs`): the present is not repeated above itself; it joins the history when it leaves the Stage.

**Paging.** A page is the newest 60 rows older than a cursor, merged over the three tables (each gives its newest 61, so the merged first
60 are exact). A page never splits one moment: rows within 1 ms of the edge are read whole (a memory's time comes from its JSON, the
window from the REAL column; they may differ by an ulp), the next page starts 1 ms below. Reads run off the main actor. The first page
loads with Home; the next one when the viewport's top is within two screens of the loaded top. Runs older than the loaded vault time wait
for their page (a run from last month never shows above yesterday's notes). The newest page is read again (debounced 350 ms) when the
stream, the runs or the chat change; a row forgotten from its Peek leaves at once (`revalidate`).

**Opening.** A row opens what it is: a note, voice, photo, link, ask or task in its Peek (`stage.open(.peek(entryID:))`); a document
note (a run's report) also through that Peek entry point, so the docs stream's Markdown / HTML viewer applies there without changes here; a
run or a chat turn (no stream entry) in a new drawer `HomeDrawer.record(id:)` (the words, Hi's text in full while in memory, Open for the
report, Copy).

**Back.** A small outline `arrow-down` button (`history.now`, "Back to now") shows at the Stage's bottom right once the owner is more
than half a Stage up; a send, a new occupant or the composer's "bottom" scroll request bring the present back too.

**Gestures.** Vertical drags scroll; the window-level menu pan still only commits on a horizontal-dominant drag (round 5), so a right swipe
over the history opens the menu (`HistoryUITests.testRightSwipeOverHistoryOpensTheMenu`). While writing, dragging the Stage down by 24 pt
puts the keyboard away (spec 10 item 1; the scroll now moves, so this is read from the scroll phase and offset, besides the existing
blank-area gesture). Keyboard avoidance is SwiftUI's own as before: the zone shrinks, the bottom anchor keeps the present glued above the
composer.

### 4. A finished result folds after it has been read

Which results fold (`StageState.foldableID`, `ResultFold.folds`): a finished run that saved its report (always), a finished run with a long
result, a finished long answer (ask or chat). Long = weighted length > 260 (`StageScale`: where an answer reaches its smallest sizes) or
6 lines. Short results do not fold: there is nothing to put away.

They are shown large once. They fold, to one row (`FoldedResult`: glyph, title (the report's title, the task, or the question) and
Open), when the owner has read them. The rules are pure and tested (`HiCore/Stage/ResultFold.swift`, `ResultFoldTests`):

| The owner... | Folds |
|---|---|
| taps **Fold** (ghost button with `chevron-down` after Copy on a run; under a long answer) | now, `Motion.td.layout` |
| **swipes down** on the result (when it fits the Stage and the keyboard is down) | now; the drag is the fold's (the scroll is disabled for that one state), the next swipe scrolls into the history |
| taps **Open** (the report's Peek) | when the drawer is closed and the Stage is back in view, never behind the drawer |
| scrolls up past it into the history (a third of the Stage) | at once if it fits the Stage (the present block keeps the zone's height: nothing moves); a taller result when they come back to rest at the bottom |
| leaves Hi after it was on screen for 2 s and comes back | on return; a result that finished while Hi was in the background was never seen and stays large |
| sends something | it leaves the Stage altogether (as before, `userSent`), into the history |

Folded, Open opens the report's Peek (run with a report), the ask's Peek, or the record drawer (run without report, chat answer). The
Peek shows the whole answer (`AnswerStage(onStage: false)` never folds).

A swipe down folds only a result that fits the Stage. A result taller than the Stage must scroll to be read, and a downward drag is
that scroll; it folds by the control (always in view at the bottom, next to Copy) or by the read rule (scrolling up past it into the
history, then coming back). Tried in thought and rejected: a swipe that folds a tall result would make its first lines unreadable
without Open; clipping tall results to the Stage would undo round 5's long-answer reading.

### Performance (1000+ items)

Simulator `ANetHi HIST` (iPhone 18 Pro, iOS 27.2, Debug build, a Mac shared by six streams), fixture `large` (5000 items over 120 days):

- `HistoryUITests.testScrollFramePacing` (the app's own display-link meter, `-HiFrameMeter 1`): 15 fast flings up from the present
  to the oldest day, loading all 84 pages on the way: 1543 frames while moving, 61 over 1.5 x the frame interval (4 %), worst 89 ms
  (a page arriving). `items=5001 days=121`.
- `testScrollPerformance` (`XCTOSSignpostMetric.scrollingAndDecelerationMetric`, 3 x 4 flings): drag + deceleration 2.683 s, RSD 0.009 %
  (the simulator does not report hitch ratios).
- At rest only the first page is read (60 rows); a page is read off the main actor (three indexed `ORDER BY time DESC LIMIT 61` queries).

### Tests

- HiKit (`scripts/mac.sh test kit`): `HistoryFeedTests` (1203 rows paged back exactly once and in order, one moment never split across
  pages, deleted / internal rows out, `since`, who said what, timeline grouping, extras waiting for their page, kept copies not repeated),
  `ResultFoldTests` (what folds; shown is not read; Open folds on return; scrolling away folds at once only when nothing moves;
  returning later folds only what was seen; fold / unfold). All kit suites pass.
- App (`scripts/mac.sh test app`): `HomeHistoryTests` (which occupant folds, signals only reach the Stage's result, the present is left
  out, runs and chat turns as rows, day chip labels). 280 tests pass.
- UI (`HistoryUITests`, 12): at rest only the present; scroll up shows rows and a sticky chip, back to now; older pages load; a row opens
  its Peek; a right swipe over the history opens the menu; frame pacing; scroll metric; Fold control and Open; swipe-down fold then the
  next swipe scrolls; Open folds on return; a tall result folds after reading past it.
  Regression: `KeyboardUITests` 11, `MenuSwipeUITests` 14, `CardsUITests` 17. All 54 pass in en and in zh-Hans (simulator `ANetHi HIST`,
  402 pt, English + Pinyin + Emoji keyboards). zh-Hans frame meter: 1456 frames, 45 hitches (3 %), worst 67 ms.

### Evidence

`/data/projs/anet-ios/artifacts/r6/history/`: `tests/` (UI test screenshots: rest, scrolled, sticky chip, older days, Peek, report large,
report folded, tall result folded; en and zh-Hans), `shots/rest-en.png`, `history-scroll.mp4` + `history-scroll-sheet.png` (45 s: scrolling
up through the past on the 5000-item fixture, sticky chips, back to now; the report shown large, folded, opened), `frames.txt` (meter).

### Device checks (iPhone 18 Pro Max)

1. Home at rest after a few days of use: only the present (greeting / last answer) and the Trace line; no row of the past visible.
2. Drag the Stage down slowly: the past slides in above, newest first; the date chip of the day on screen sticks at the top on a band of
   paper; keep flinging: older days keep coming without blank gaps or jumps; the arrow-down button bottom right returns to now.
3. Tap a past note / question / photo: its Peek opens. Tap a past research task: the drawer with your words, the result, Open (report).
4. While scrolled up, swipe right: the menu opens. While writing, drag the Stage down: the keyboard goes away, the draft stays.
5. Run "帮我调研一下康冠科技，形成一份报告": when done the result is large with Open / Copy / 收起. Tap 收起: one row, title + 打开.
   Repeat: swipe down on the result (if it fits) folds it; or tap 打开, read the report, close it: back on Home it is one row; or lock
   the phone after reading and come back: one row. Send anything: it leaves the Stage and is the newest row of the history.

### Open

- The history re-reads only its newest page by itself; an older row deleted elsewhere (Memory page) stays until Home is rebuilt or it is
  opened from the history (then it leaves).
- Chat answers are in the history for the current launch only (they are never stored; Keep stores one).
- Runs older than the newest 500 in the journal are not shown.

## island

Owner item 6: "The Dynamic Island got bigger, bad. Keep it compact. The smiley is clipped at the left edge (move it right); some tasteful
motion on state changes; the black lines in the face disappeared: use the face filled white keeping the full pattern (the island is black).
A rotating step text, but NOT in the compact presentation if it makes the island wider." Owner approval 2026-12-05 for the white face and
motion in the island.

### 1. Why it looked bigger (measured)

Simulator "ANetHi ISLAND" = iPhone 18 Pro Max, iOS 27.2. The real system island is in `xcrun simctl io <sim> screenshot --mask=black` once
the app is in the background (`simctl launch <sim> com.apple.Preferences`). Pill edges measured on the row through the pill centre (3x
screenshots, light Settings behind the black pill, a short PIL script; numbers in pt):

| Island | Width | Height | Left side grows by | Right side grows by |
|---|---|---|---|---|
| no activity (bare) | 94.7 | 36.7 | | |
| plain system-style activity (SF timer symbol + "1:23") | 163.0 | 36.7 | 29.4 | 39.0 |
| before, working (24 pt small dark mark, 16 pt glyph) | 149.0 | 36.7 | 31.0 | 23.4 |
| before, needs attention (red dot + glyph) | 158.7 | 36.7 | 31.0 | 33.0 |
| after, every state (20 pt white face + 2 pt inset, 16 pt glyph) | 146.7 | 36.7 | 29.0 | 23.0 |
| leading mark with an EMPTY trailing region | 149.0 | 36.7 | 31.0 | 23.4 |

Findings:

1. The compact island never grows taller: 36.7 pt in every case (the 24 pt mark did not make it taller).
2. Each side grows by its content plus 7.3 pt, and by at least about 23.4 pt even when that side is empty. On this phone the bare island is
   only 94.7 pt, so ANY compact Live Activity makes it 50 % wider (a system timer: +72 %). Our compact was already narrower than a plain
   system activity; the needs-attention dot added 9.7 pt. That is the part we control and it is now 146.7 pt in every state.
3. The 24 pt mark started 7.3 pt from the pill's end; with an 18.3 pt end radius its top-left corner node sat about 2 pt inside the curve:
   that is the "clipped" smiley. The 20 pt mark 9.3 pt from the end keeps the corner of its box 4.8 pt inside (the drawn corner is rounded about 1 pt further in, so its 5 pt clear space holds).
4. `alertConfiguration` is sent only when the card ENTERS needs attention (`PresenceCoalescer`, tested): that is the only update that
   expands the island (simulator: the alert expands it for about 5 s, then it returns to compact). No other path expands it.
5. Not reproducible here, and the most likely cause of "bigger" on the device: TWO activities at once. A research run the owner starts
   also submits a `BGContinuedProcessingTask` (`HarnessLifecycle.startContinued`), and iOS shows that task's own progress UI next to our
   Live Activity; with two activities the island shows one attached and one detached (minimal) bubble, a visibly larger footprint.
   The simulator refuses the task ("BGTaskScheduler is not available on this platform"), so this needs the device check D1 below. The
   recording activity (Action Button / mic) during a run is the same situation and is legitimate.
6. On the simulator, two activities of the SAME app never split (the system shows one compact); only another app's activity (or the
   system's) does (round 5 note in doc 31).

If D1 confirms the second bubble, the options are product decisions for the owner (not implemented): (a) accept it while the app is in
the background (the system card is the one that keeps the run alive); (b) end our activity while the continued task runs and request it
again when the app is opened (a Live Activity cannot be started from the background, so "completed" and "needs you" would then reach
the owner as a notification instead of the island); (c) stop using the continued task for short runs.

### 2. What changed

- Mark: `AnetSmiley(face: .island)` = the official light face with its full pattern at every size (never the small mark), 20 pt in
  compact and minimal, 28 pt in expanded, compact inset 2 pt (doc 31 4.3). `Shared/AnetSmiley.swift` brand note updated.
- Compact trailing: one 16 pt Lucide glyph, no dot, no text, no number (`PresenceCompactTrailing`). Needs attention is still said by its
  glyph, the red keyline, the alert, and the dot in the expanded and Lock Screen badges.
- Expanded trailing: the state word without the glyph ("Needs attention" was cut to "Needs attenti..." beside a glyph), 4 pt off the edge.
- Motion (doc 31 4.4): the mark nods when the run needs you (anchored at its top it grows 12 % and settles) and bounces when it is done
  (anchored at its tail); scale transitions on the branches of a `switch` over `PresenceMarkBeat`, `Motion.td.bounce(0.5)`; nothing
  else moves it; Reduce Motion: still.
- Step ticker (`PresenceTicker`): expanded island and Lock Screen only; each new step pushes the previous one up and out. Driven by the
  updates the bridge already sends (at most one per 5 s, `PresenceCoalescer`). New: repeated page reads are counted, "Reading page 2"
  (`PresenceStepTally`, key `run.step.fetch.n`, en + zh-Hans); the number is inside the existing `stepLine`, so the payload does not grow.
  A run first seen part-way (adopted after a relaunch) is not numbered rather than numbered wrongly.
- Icon sizes: ICON-STD v1 12 / 16 / 20 / 24 / 28 only, in Shared and Extensions too (the island crashed on 14 pt on 2026-12-05); the island
  uses 16 (glyph) and the badge 16; the comment block of `Shared/PresenceViews.swift` says so.

### 3. Tests and evidence

- `PresenceTests`: island face at 16-28 pt in both schemes is `AnetSmileyLight`; placement table (20 / 28, `.island`); `theCompactIslandStaysSmall`
  (mark + clear space fit 36.7 pt, corner 5 pt inside the end radius, no wider than the old 24 pt mark, 16 pt glyph);
  `theCompactIslandShowsNoText` (source guard: no `Text(`, ticker, badge, dot, step or progress in the compact / minimal closures);
  `theMarkMovesOnlyWhenItNeedsYouOrIsDone`; `presenceViewsUseNoEnumID` (section 5).
- `PresenceWiringTests`: `theTickerCountsThePagesARunReads` (tally, words, mapper), `theCardNumbersThePagesOfAResearchRun` (bridge).
- Screenshots and recordings: `artifacts/r6/island/` (index in its README).

### 4. Device checks (iPhone 18 Pro Max, lead)

- D1 (cause): start "帮我调研一下康冠科技，形成一份报告", go to the Home Screen within 2 s, screenshot the island at 5 s and 30 s. Count the
  shapes: one pill = ours only; pill + separate circle (or a progress ring) = the system's continued-processing UI is the second
  activity. Long-press each to see whose it is.
- D2 (size): with only our activity, the compact pill should be as wide as with a Clock timer running, or narrower; the white face sits
  clear of the left end; no dot in compact even when it needs you.
- D3 (motion): trigger an approval (a task that needs your OK): the island expands once (the alert), and in compact the mark nods once;
  when the task completes the mark bounces once. Nothing moves in between. Settings > Accessibility > Motion > Reduce Motion: no movement.
- D4 (ticker): long-press the island during a research run: the step line changes "Searching the web" -> "Reading page 1" -> "Reading
  page 2" -> "Writing the report", pushed upward; same on the Lock Screen; Chinese after switching Hi to 中文.
- D5 (flicker): during a long run the mark must not dim on every step update (see section 5).

### 5. What the simulator taught about Live Activity motion

Measured by recording the real island (`simctl io recordVideo`, 15 fps) through scripted updates and tracking the mark's pixels:

1. An enum `.id(state)` (it was on the state glyph and the badge since round 2) makes the system cross-fade that view on EVERY update,
   even when its value did not change: the white mark, with such an id, dipped to grey for about 0.3 s at each step update. The same view
   with no id, with a String id, with `.transition(.identity)`, `.contentTransition(.identity)` or a bare `.animation(_:value:)` did not.
   So: no enum ids in Live Activity views (`presenceViewsUseNoEnumID`), the mark's motion hangs on `switch` branches, the ticker on
   `.id(text)` (a String).
2. The system stops drawing a transition a few frames before its end and keeps that frame until the next update. An offset transition
   left the mark 0.5-1.1 pt off its place, a fade left it grey or doubled, a grow-in from smaller left it 3 % small (a spring was no
   better than a fixed curve). A shrink-in from 112 % ends at most about 1.5 % large, which cannot be seen: that is the shape used.
3. Two activities of one app never split the simulator island; `BGContinuedProcessingTask` cannot run on the simulator. Both are D1.

