# 36 · Round 7

## voice

Owner, 2026-12-06, on the iPhone 18 Pro Max: tap and hold on the mic felt the same (both just recorded until he ended them);
nothing showed when the words were being recognised, no looping "thinking"; after he finished a sentence the app kept showing a
recording and he did not know what to do; "the biggest problem is that I finished, and it did not notice that I stopped. The intent
model is fast; once it has understood, it could end the input."

Before: `MicGesture` made a tap a **locked** recording ended only by Stop / Done, and a hold a push-to-talk ended by release.
Nothing ever noticed that the owner had stopped speaking (only Ask Hi had a silence-only end, 1 to 2 s).

### 1. The shape

| Gesture | What it means | How it ends |
|---|---|---|
| **Tap** | Say one thing. | By itself, when Hi notices you are done (section 2). Stop still ends it at once. |
| Tap, then **Keep listening / 一直听** | A long recording from a tap (a recap, a long thought). | Stop / Done only, as every tap was before. |
| **Hold** | You decide. | Release. Never by itself, however long the pause. |

No drag gestures on the mic (UX v3 section 5.3 stands). Ask Hi (Action Button, Control, Siri) is a tap from outside the app and
behaves exactly like a tap, Keep listening included once Home has adopted it.

### 2. Hi notices when you are done

`HiCore.UtteranceEndpointer` (pure value, time injected, `UtteranceEndpointerTests`) replaces round 5's `SpeechEndpointer`. It is
fed about 10 times a second by `ListenCapture` (which now watches both Ask Hi captures and tapped Home recordings) with three
signals:

1. **Voice activity**: the mic level against a noise floor that falls at once and rises slowly, only on samples that are not speech
   (unchanged from round 5: a fan is not talking).
2. **The live transcript**: new words count as speech (a quiet speaker who never crosses the level threshold), back-dated by the
   recognizer's lag (0.4 s). Revisions that add no letters (punctuation, a corrected word) are not speech, but the transcript must
   have been still for 0.3 s before anything ends.
3. **The intent model on the partial transcript**: each time the partial has been still for 0.3 s it is classified once
   (`NoteSession.classifySaid`: `IntentRouter.resolveSaid` in the same context as the send, read by `HiIntent.SaidCompleteness`).
   A verdict counts only for exactly those words; any new word throws it away. The router caches the decision, so when the final
   transcript equals the last partial the send decides at once.

Silence needed after the last speech:

| The words so far | Silence | Why |
|---|---|---|
| A complete, confident request: a reminder with a time ("30秒后提醒我"), a task or question with an object ("帮我调研一下康冠科技，形成一份报告"), a reply ("可以"), an app command | **0.7 s** | Faster than a person waits before repeating themselves; long enough not to cut between two words of one phrase. |
| No verdict yet, the model unsure (below its threshold), a reminder without a time, a bare verb ("帮我查一下"), and any **note** | **1.5 s** | A memo is open-ended: it is never "done" because of what it is. 1.5 s sits between round 5's 1.0 (too eager for dictation) and 2.0 (felt stuck). |
| Clearly unfinished: ends on "and / to / the / because…", "然后 / 还有 / 因为 / 的 / 把…", a comma or colon (`UtteranceShape`), or the model says so | **2.0 s** | A trailing conjunction is the strongest sign of more to come; a false "unfinished" only costs 2 s. |
| Talking for more than 20 s | **+1.0 s** on all of the above | Dictation has longer thinking pauses. |
| Nothing said within 5 s of the tap | ends, keeps nothing | As Ask Hi in round 5 (4 s there before; one number now). |

Continuous speech never ends: every loud sample and every new word restarts the wait (`continuousSpeechNeverEnds`,
`longDictationIsNeverCutAndWidens`).

### 3. Too early is cheap to fix

When the policy fires (**heard**): light haptic, the mic glyph morphs from Stop back to the mic, the composer collapses, the red dot
leaves the Stage, and the words freeze. The microphone keeps running for **1.2 s** (the resume window):

- the owner talks on (new words, or 0.2 s of speaking level; a click, a cough or the recognizer adding a full stop does not count):
  `.resume`, the same recording continues and the words keep growing (`resumes` in the debug counters);
- the owner taps the mic: the same, and nothing ends early until new words arrive (he wants to say more);
- otherwise `.commit`: stop, save, transcribe, route.

1.2 s rather than 1.5 s: with the 0.7 s pause a complete request is acted on about 2 s after the last word, and a person who was
not done is still covered up to 1.9 s of silence (1.5 + 1.2 = 2.7 s for an unsure one). Nothing is routed inside the window, so
"cancel that routing" never has to undo anything.

### 4. Legible states

One short line each, on the Stage above the words (`RecordingStage`):

| State | Stage | Composer | Line (en / zh) |
|---|---|---|---|
| listening, tap | red dot pulsing, words growing (unconfirmed tail muted), **Keep listening / 一直听** under them | Stop, level, clock | Listening / 正在听 |
| listening, kept | the same without the word | Stop, level, clock | Listening until you stop / 一直在听，点停止结束 |
| listening, hold | the same without the word | Stop (under the finger) | Listening / 正在听 |
| heard | dot gone, words frozen | mic (morph), collapsed | (unchanged for 150 ms) |
| understanding | frozen words in muted ink, a highlight sweeping through them, 2 s linear loop | mic | Understanding… / 正在理解… |
| acted | the hand-off: the router's result (receipt with Change in the Trace, the run card, the answer) | mic | the router's own line |

- The understanding look starts 150 ms after the words froze. A router that answers faster (a hold released on a short phrase
  with the live transcript final) goes from listening straight to acted; nothing flashes.
- It lasts until the router has acted (`ListenCapture.isOnItsWay`), then hands off at once: no fixed 1.2 s hand-off for words that
  were understood. At most 20 s (a whole-file transcription after failed live captions); recordings that are not routed (a
  recap longer than 2 minutes, "Record with Hi", Discard) keep the round 5 hand-off.
- The sweep is the Shimmer text of transitions.dev (`ShimmerSweep`, already used by "Searching memory") applied to a block of any
  height (`ReadingSweep`). No red. Reduce Motion: the muted words, still; the line still says "Understanding…", and VoiceOver hears
  it as an announcement.
- Ask Hi's second press, and the commit of an auto-end, show the same: the recording look leaves the moment it ends, not after the
  live transcript has finalized (up to 3 s). VoiceUITests' second-press test now checks that.

### 5. The intent model during listening

- The model is warmed at touch-down (`IntentEngine.warm`: starts it if it never was, reloads it after a memory warning), so the
  first partial does not pay the load (0.94 s compile + load on the simulator).
- **Cost per call**, `-HiFixture jev-bench` (10 fixed inputs x 5 rounds), simulator "ANetHi R8 Voice" (iPhone 18 Pro Max class,
  iOS 27.2, on the shared Mac), CPU only (the app's setting):
  p50 **40.8 ms**, p90 **82.9 ms** (shape 64 for short inputs, 128 for long), tokenize 0.13 ms. CPU+GPU 36.6 / 80.4 ms, CPU+ANE
  37.7 / 81.7 ms; the simulator has no real GPU / ANE, so those columns mean nothing here. The server GPU's 13 ms is not the
  phone's number; the phone's own is a device check (the same scene on the device).
  Through the router (`classifySaid`: context, Jev, policy, `SaidCompleteness`), as the VoiceUITests runs logged it per partial:
  18.7 to 65.5 ms (seven reads: 18.7, 40.6, 47.0, 53.3, 60.0, 62.7, 65.5). Either way well inside the 0.3 s stability wait, so the
  verdict is there long before 0.7 s of silence. In those runs "heard" came about 0.7 to 0.8 s after the last word (the monitor samples at 10 Hz).
- At most one classification is in flight; a newer partial waits for the next still moment.

### 6. Also fixed on the way

- **A voice reply to an approval.** The recording takes the Stage and an approval waits in the queue meanwhile; the said context
  read the recording (`stage: none`), so "可以" could not be a reply unless the hand-off happened to finish first. The context of
  what was said (`NoteSession.saidContext`, used by both the partial reads and the send) now reads what the recording displaced
  (`StageState.displacedByRecording`) while it is still waiting.
- The said context is one function for the partial reads and the send, so their router cache keys match.

### 7. Code

- `HiCore/Speech/UtteranceEndpointer.swift` (+ `UtteranceShape`), `HiIntent/SaidCompleteness.swift`.
- `HiCore/Conversation/MicGesture.swift`: state `heard`, inputs `heard` / `resumed`, effect `resumeListening`; the table comment
  says what tap, hold and Keep listening do.
- `ListenCapture`: `listen(to:)` for tapped Home recordings, `turn` (listening / heard / ending), `autoEnds`, `keepListening`,
  `resumeByTap`, `classify`, `isOnItsWay`.
- `StageRecording.phase` (listening / understanding) and `.ending` (auto / kept / held); `StageDriver` freezes the words and holds
  the hand-off until the router acted; `RecordingStage` draws the lines, the word and the sweep.
- Debug: `-HiFakeSpeech "<words>|<pause s>|<words>"` makes the fake mic speak (level and growing live words; the words become the
  transcript). Debug counters add `turn`, `said` (partials read), `verdict` (at heard), `resumes`, `understood`.

### 8. Tests and evidence

- HiKit: `UtteranceEndpointerTests` (complete command, research request, comma pause, unfinished sentence, unsure, long dictation,
  continuous speech and a quiet speaker, pause mid-thought, talking on in the window, click / punctuation in the window, tap in the
  window, keep listening, no speech, noisy room, verdict scoping, shapes), `SaidCompletenessTests`, `MicGestureTests` (heard,
  resume by talking and by tap, hold never auto-ends, adopted capture).
- VoiceUITests (en and zh, `-HiFakeSpeech`): a tap ends by itself on a complete request (verdict `complete`, Understanding shown,
  receipt); Keep listening survives 3 s of quiet and ends on Stop; talking on after an early end resumes the same recording (one
  memory, `resumes=1`); a hold through 3.5 s of quiet is never read or ended by itself. VoiceUITests 16 / 16 in en and in zh;
  `test kit` and `test app` (299) pass; all lints pass.
- The understanding look is counted by the Stage (`understood` in the debug counters): the looping sweep keeps the app from going
  idle, and XCUITest's snapshots can outlast the 1 to 2 s it is on screen in the simulator.
- Screenshots and two short videos: `artifacts/r7/voice/` (README there).

### 9. Device checks and open items

- Real audio: thresholds against the iPhone 18 Pro Max's mic in a quiet room, a street and a car (the level floor is unchanged
  from round 5, which was tuned on the device). The simulator's input is silent: the timings above are the policy's, driven by the
  fake mic.
- Jev's latency on the phone (the jev-bench scene on the device).
- The live recognizer's real lag: 0.4 s is assumed; if heard comes late on the device, measure the gap between the last loud level
  and the last partial and adjust `recognizerLag`.
- A false "heard" in the middle of a long thought is fixed by talking on, but costs a flicker (understanding, then listening
  again). If the owner sees it often, raise `completeSilence` to 0.8 s before touching anything else.
- Live captions off (Settings, Low Power Mode): no partials, so no verdict: every tap waits the unsure 1.5 s.
