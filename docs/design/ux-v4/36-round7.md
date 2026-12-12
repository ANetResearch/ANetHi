# 36 · Round 7

## markdown

Stream `docs`, branch `p8/docs`. Owner, 2026-12-06: "markdown文本并没有漂亮的渲染还会有星号之类的。应该支持图文视频链接等混排的渲染。"
(Markdown is not rendered nicely and asterisks still show. It should render mixed text, images, video and links.)

### 1. Where raw markup used to show, and what each place does now

Model / agent text reaches the screen in two densities. **Document** = the full renderer (`MarkdownBlocksView`); **inline** = one
`AttributedString` with emphasis, code and links styled and block syntax flattened (`MarkdownPlain.compact`, `MarkdownLineText`); **plain**
= text without any syntax (`MarkdownPlain.text` / `.line`), for places that cannot style.

| Site | Before | Now |
|---|---|---|
| Home Stage answer (`StageViews.swift` `AnswerStage`, `HiFlowText`) | raw text, word by word | paragraphs only: `HiFlowText` with styled words (`AnswerMarkup.parse(markdown:)` spans: strong, emphasis, code, strikethrough, links); with structure (heading, list, table, code, quote, media): the document renderer on the Stage, `[n]` tappable (opens that source) |
| Answer copy / share / VoiceOver (`AnswerStage` menu) | raw | plain |
| Folded answer title (`FoldedResult`) | the raw first line | plain line |
| Peek of an Ask (`EntryPeekDrawer` -> `AnswerStage`) | raw | as the Stage |
| Run result on the Stage (`RunStage` finished) | raw `Text`, newlines kept | `StageResultText`: document when structured, else Stage-size inline; single newlines stay line breaks |
| Run question (`RunStage` asking) | raw | Stage-size inline |
| Run folded title, Copy (`copyRun`) | raw | plain |
| History rows, Hi's words (`HistoryRow`) | raw | inline (`MarkdownLineText`), VoiceOver plain |
| Record drawer (`RecordPeek`: a run / chat turn) | raw | document; Copy plain |
| Card shelf titles (`CardShelf`) | raw | plain line |
| Memory rows (`PageFormat.rowTitle`), row Copy / Share (`MemoryRow`) | raw for agent notes | plain for the agent's words (`entry == .agent` or `.agentResult`; the owner's own words are untouched) |
| Approvals page titles (`ApprovalsPage`), Stage approval sentence and its reason line | raw | plain line |
| Tasks drawer result and question (`TasksPage`) | raw | document / inline |
| Link Peek summary (`EntryPeekDrawer`) | raw | plain |
| Siri answer (`HiIntents` Ask Hi: spoken dialog and snippet) | raw | plain |
| Reminder notification body (`ReminderScheduling`) | raw | plain line |
| Document reader and Peek "Read here" | rendered (round 6) | rendered with media, cards, footnotes |

Checked and unchanged: harness notifications (`LocalNotifier`) and the Live Activity / Dynamic Island (`PresenceCopy`) carry only catalog
strings and the owner's own task line, never model text; the notification service extension shows kinds and counts.

### 2. What the renderer supports

- **Parser: in repo** (`HiCore/Documents`). Blocks as round 6 (doc 34) plus: images and videos lifted into `.media` blocks where they stand
  (`![alt](src "title")`, `<img>`, `<video src poster>` / `<source>`, a Markdown image of a `.mp4 .m4v .mov .m3u8` file, a video URL or
  `[title](video-url)` alone on a line), a bare URL alone on a top-level line -> `.linkCard` (not under a Sources heading, not in lists:
  those stay sources), footnotes (`[^1]: …` -> the sources list, `[^1]` -> a `[1]` marker linked to the footnote's URL).
- **Inline: our own parser** (`MarkdownInline`, replaces Foundation's `AttributedString(markdown:)`): the CommonMark delimiter algorithm
  (rule of 3, openers_bottom) with **CJK-friendly flanking**: a CJK character or CJK punctuation next to a delimiter counts like
  punctuation / space, so `**康冠科技（001308）**的`, `在**周一的邮件笔记**里`, `**「智能交互平板」**业务` render bold (CommonMark leaves
  them raw). Strong, emphasis, `~~strike~~` (a single `~` stays: Chinese ranges "10~20 元"), code spans, inline / full / collapsed /
  shortcut reference links, autolinks, bare URLs (stopping at CJK text and unbalanced `)`), images (alt text + `imageURL`), `<br>`,
  dropped inline tags, entities, escapes. Only http(s) / mailto links written in the text are live.
- **Densities.** Document: headings 1-4+, paragraphs, emphasis, nested and task lists, quotes, code blocks and tables that scroll
  sideways, rules, sources and footnotes, images, videos, link cards. Inline: the same runs, structure flattened ("• " items, " · "
  cells). Chat-style model text (answers, run results, history) keeps single newlines as line breaks (`hardBreaks`); reports keep
  CommonMark soft breaks.
- **One style table** (`App/Sources/Documents/MarkdownStyle.swift`, `MDRole`): h1 22 Medium, h2 17 Medium, h3 / h4+ 15 Medium
  (h4 muted), body 17, quote 17 muted with a 2 pt rule, code 12 Geist Mono, code span Mono one step down (15 in body), table 13 /
  header 13 Medium, captions and footnotes 13 muted, `[n]` figures 12 Mono, link card title 15 Medium. Only 28/22/17/15/13/12 and
  Regular/Medium; each row names its `HiType` role for the merge. Emphasis is Geist slanted 12° (there is no italic face and
  `.italic()` does nothing to a custom font), scaled through the role's text style. Links are Medium, not coloured or underlined (A6). The Stage's flowing
  words keep the Stage's role; their strong is Medium (the Stage is Regular since the typography merge, so there is no SemiBold).
- **Images**: load lazily when they come on screen (`.task` inside the lazy stack), a calm muted 16:9 tile with one 20 pt icon until
  then, the image at its own aspect ratio (rounded `ShRadius.md`), alt text as caption and VoiceOver label; tap -> full screen with pinch
  and double-tap zoom, drag down or Close (also the VoiceOver escape). Decoded with ImageIO downsampling (1600 px), cached in memory by URL.
- **Video**: a poster (a frame made on the device for a local file; the `poster` image for a remote one; else the tile) with a play
  button; tap -> full screen `AVPlayerViewController` (no picture in picture).
- **Link card**: a bordered row: link icon, title (the `[title]` the text gave, else the domain), the address (middle-truncated), an
  arrow; tap -> Safari view.

### 3. Streaming

`MarkdownDocument(parsing:streaming:)` settles the text first (`MarkdownStreaming.settle`): the unfinished last line is held when it
could still become syntax (`#`, `-`, `1.`, `>`, a fence, `**`, `|`, `<tag`, a bare URL still growing, `h…https:`), an open code fence
with nothing in it waits (once it has lines they show as code), and a table is held until its delimiter row has arrived (so pipes never
show as a paragraph). Inline, `MarkdownInline(streaming: true)` holds open constructs: an unmatched opener is not shown (`**bol` ->
"bol", then bold when it closes), a delimiter run at the very end waits one character, `[text](htt…` shows "text", `![…` and a trailing
`[1` wait whole, an open code span shows its text, `<https://…` waits. Text only grows; markers never flash. Tested over every prefix
of a fixture (`everyStreamingPrefixShowsNoRawMarkers`) and by layout (`streamingPrefixesGrowWithoutJumpingBack`).

### 4. Privacy (decided)

- Remote media load **only for model / agent output** (`MarkdownOrigin.agent`: Stage answers, run results, agent documents with
  `entry == .agent`), **only over https** (http, ftp, app schemes, `javascript:`, `file:` outside the vault are blocked), through **one
  ephemeral `URLSession`**: no cookie storage, cookies neither sent nor accepted, no URL cache, no credential store, no Referer (also
  stripped on redirects), redirects only to https, `Accept: image/*` only, 15 MB cap, image content types only.
- **The owner's own text never fetches** (`.owner`): its images show as tiles with their alt text. Local media resolve only inside the
  vault's files area (relative paths, `vault:`; `..` and symlinks out of it are refused) or `data:image` URLs.
- **Video**: nothing of a remote video is fetched until the owner taps play; AVFoundation streams it with an empty cookie list. A remote
  poster is an image (same session).
- **Link cards never fetch the page**, not even for agent output: the title is what the text gave, else the domain. Fetching titles
  would tell every linked site that a report was opened, for a cosmetic gain; no favicon either.
- No JavaScript anywhere in the native path. Print / PDF renders media as their caption and address, never an `<img>` that would load.

### 5. Performance

`MarkdownCache` (HiCore) parses a document once per text (`NSCache` keyed by the text itself, plus mode); the inline strings of a document
are parsed once (`InlineCache`, one per text, warmed off the main actor for the reader); rows cache their inline form (`CompactCache`).
Long reports stay in the `LazyVStack`; images are decoded off the main actor and downsampled.

### 6. Tests and evidence

- HiCore `MarkdownRenderTests` (15): CJK emphasis adjacency, literal cases (spaces, snake_case, `~` ranges, escapes), nesting, code /
  links / autolinks / entities / bare URLs, inline HTML, inline images, footnotes, 3-level nested and task lists, table cells, media
  blocks (Markdown, `<img>`, `<video>`, `<figure>`), link cards (and not under Sources / in lists), every streaming prefix, held
  constructs, plain / line / compact, cache, Stage tokens with styles. `MarkdownTests` (21, round 6) unchanged and green.
- App `MarkdownRendererTests`: style table on the scale, inline run mapping and citation links, media resolution matrix (origin,
  scheme, traversal, data:), the session configuration, a report's layout, streaming layout monotonic, short / structured answers.
- UI `MarkdownUITests`: a report with a local image (full screen and back), a table, a video poster (plays full screen) and a link card
  from bundled fixtures (no network); a short answer with emphasis, a structured answer, a streaming mid-state: no raw marker on screen;
  light and dark, en and zh-Hans.
- Screenshots: `/data/projs/anet-ios/artifacts/r7/docs/` (index in its README).

### 7. Open

- ~~At the typography merge: map `MDRole` rows to `HiType`~~ Done at the merge (see "type" section 3): every row is a `HiType` role;
  the Stage is Regular and its strong runs are Medium.
- A structured answer switches the Stage answer from flowing Stage-size words to the document renderer (17) the moment its first
  list / heading / table line settles; text never shows markers, but that one size change is visible mid-stream.
- An image's height is known only once it loads (16:9 tile before); `<img width height>` could reserve it.
- Remote media were exercised by unit tests (resolution, session configuration) only: the UI tests are offline by rule. A device check
  with a live research report that embeds an https image and a remote video is still to do.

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

## type

Owner, 2026-12-06: "字号感不太统一，有的问答字体很大，有的标记字体又很小，文字大小类型太多了，看得累得慌。" Taken as approval of
doc 35 section 7 as written. Branch `p8/type` (base `harness/resident-node` 83a7cf9). Spec: `35-typography.md`.

### 1. What shipped

- **One scale.** `HiType` (`Packages/HiDesign/Sources/HiDesign/Theme/Type.swift`): `display` 28, `title` 22, `body` 17, `callout` 15,
  `caption` 13, `meta` 12 (Geist Mono), each on its own Dynamic Type text style 1:1 (`.title`, `.title2`, `.body`, `.subheadline`,
  `.footnote`, `.caption`), two weights (400 / 500), two inks. Line boxes per script (en / zh): 34/40, 28/32, 26/28 (field 24/26),
  22/24, 18/20, 16. Tracking only on Latin `display` (-0.01 em).
- **API.** `HiText(string, role, strong:, ink:)` reads the script from the string; `.hiType(role, strong:, script:, field:, mono:)` for
  localized copy, concatenations and timers (nil script = the UI language); `HiFont.ui/font/lineBox/lineSpacing/tracking` for UIKit and
  attributed runs; `MarkdownStyle` (App, the Markdown stream's table, rows in `HiType` roles) is the one table for documents; `.stageBlock()` (App) for Stage text.
- **Mixed zh/en.** Every role font is `Geist-Regular|Medium` with an explicit `cascadeList` to `PingFangSC-Regular|Medium` (paired by
  weight), sized from the system's own table for the role's text style at the environment's `dynamicTypeSize` (`UIFontMetrics.scaledValue` ran 1.7-2 pt small at AX1) and rebuilt when it changes (one cache). Line spacing is
  the scaled line box minus the natural line height of the face that sets the string (Geist 1.30 em, PingFang 1.40 em; never
  `size * 1.2`). `.typesettingLanguage(zh-Hans)` when the string is CJK. `TextScript` (HiCore) is the one CJK test.
- **The Stage.** `StageRole` (HiCore) = `display` / `title` / `body`; `StageScale.role(for:measure:)` is the line budget: 3 lines at
  `display`, else 6 lines at `title`, else `body`; measured by CoreText on the Stage's width and text size (`StageMeasure`, fed by
  `HomeStage`), fallback `latin + 1.9 x CJK` with 80 / 200 when not measured (tests). Only steps down. Greeting, approval, notice,
  transcript start at `display`; answers and run results at `title`; the run's live step and the thinking line are `title` muted
  (the shimmer takes the role). Weight is always 400. Peek: same rule from `title` on the drawer's width.
- **Every audited usage mapped** (doc 35 section 5): about 230 call sites in product code (App, Shared, Extensions, HiDesign components,
  charts, notes) plus the debug galleries. Retired: `HiStageText`, `HiMetaText`, `HiMonoCaption`, `HiStageFont`, `StageSize`,
  `HiTextRole` / `.hi(...)`, `hiMarginPlus` and the "Margin text +1" setting (and its ledger key), `Geist-SemiBold.ttf`,
  `Geist-Bold.ttf`. `Font.sh` / `.shMono` / `ShSize` / `ShWeight` remain only as deprecated shims mapped onto the roles so the other
  round 7 branches still compile after a merge; nothing in the tree uses them and lint-type fails on any use.
- **Copy.** All-caps labels are sentence case in en (68 catalogue values: stamps "Saved", "Waiting"; island "Voice" / "Task";
  widget "Hi"; settings sections; "Sent to DeepSeek · 2 replaced · …"; "On this phone · updated …"); zh keeps its words
  ("STACK" -> 叠, "ANET HI" -> ANet Hi). 30 zh-Hans strings had ASCII `, : ; ? !` after Han and use full-width now; fixtures too.
  No `textCase(.uppercase)` / `uppercased()` left in UI code.
- **Lint.** `scripts/lint-type.sh` (with `--self-test`, 13 planted violations) fails on raw faces and sizes, direct system text
  styles, the retired APIs, `.fontWeight` / `.bold()` / `.italic()` / `.tracking` / `.kerning` / uppercase / `.lineSpacing`, and
  `meta` on localized copy. `lint-copy.sh` gains the zh-Hans punctuation check. `TypeTokensTests` pins the six sizes, the text styles,
  the line boxes and gaps, the cascade and the measured face metrics; `StageScaleTests` is rewritten for the line budget.

### 2. Decisions the spec did not foresee

1. **Inline code in prose** is Geist Mono one role below the run (body -> 15, callout -> 13, caption -> 12, Stage display -> 22): `meta`
   12 inside 17 pt reading text was too small. Still only the six sizes (`HiFont.font(role, mono: true)`).
2. **Code blocks** keep an 18 pt line box (`MDRole.code`), as the spec's report table says, though `meta`'s own box is 16.
3. **Composer field box stays 24 pt in both scripts** (the UITextView uses one fixed line height): switching to 26 on the first
   Chinese character would make the pill jump. Placeholder and ghost text use the field box of their own script.
4. **`ShEmptyTitle`** is `body` strong (an empty-state title), not `caption` strong muted: the audit row (ShScreen.swift:61) read it as
   a section header.
5. **Memory day groups** are `caption` strong; "Today" keeps the foreground ink (the current group), older ones muted.
6. **Controls cap at AX3** (`ShButton`, segmented controls, calendar days) as spec 2.5 says; rows that are built as ghost `ShButton`s
   (history rows) inherit that cap.
7. **Markdown emphasis** stays slanted (content semantics): `HiFont.font(..., oblique: true)` slants Geist 12 degrees (no italic face;
   Han stays upright); strong is 500, and on the Stage (always Regular) strong runs are Medium, never SemiBold.
8. **Segmented controls grow with their labels** up to the AX3 cap (height and the language picker's width on the callout curve); from
   AX2 the Settings language row stacks like the speech row. Before, the 32 pt segment clipped its text at AX3 and the picker showed
   "..." for both languages.
9. **The blank part of the Stage takes the fold swipe** (`contentShape`): results set at `title` leave the top of the Stage empty, and a
   swipe starting there fell through to the disabled scroll (it already failed in zh on the base).

### 3. Markdown role mapping

The Markdown stream's one style table, `App/Sources/Documents/MarkdownStyle.swift` (`MDRole` -> `MDStyle`), is now written in
`HiType` roles: each row is a role, a weight and an ink, applied with `.mdStyle(style)` (font, per-script line box, ink) and, for the
attributed runs, `MDStyle.font(dts, italic:)` from `HiFont`. No row names a size or a face. (The first draft of this stream had its own
`HiProse` table in HiDesign; it was dropped at the merge so there is one table.)

| `MDRole` | Used for | Role |
|---|---|---|
| `h1` | `#` | `title` strong |
| `h2` | `##` | `body` strong |
| `h3` / `h4` | `###` / `####` and below | `callout` strong / `callout` strong muted |
| `body` | paragraph, list item, list number / bullet (muted, tabular) | `body` |
| `quote` | block quote (beside a 2 pt rule) | `body` muted |
| `code` | fenced code | `meta` (Geist Mono) on an 18 pt line box |
| code span | inside any run (`MDStyle.code`) | Geist Mono one role down (`body` -> `callout`, `callout` -> `caption`, Stage `display` -> `title`) |
| link | inside any run | the run's role, strong (A6: weight, not colour) |
| citation `[n]` | inside any run | `meta` strong, muted ink |
| emphasis | inside any run | the run's role, Geist slanted 12 degrees (`HiFont` `oblique:`; Han stays upright) |
| `table` / `tableHeader` | GFM table cell / header | `caption` / `caption` strong, tabular |
| `figure` | source numbers `[n]` | `meta` muted |
| `caption` | source text, footnotes, image / video captions, link card address | `caption` muted |
| `cardTitle` | link card title | `callout` strong |

Inline density (`MarkdownLineText`): history rows `body`, card lines `caption`, a task's question `callout`. Stage text with inline
Markdown (`StageMarkdownText`, `StageResultText`, the flowing answer's spans in `HiFlowText`) takes the Stage role from the line budget,
Regular, strong runs Medium.

HTML reports (`MarkdownInline` CSS, `HiCore/Documents`) still set their own CSS sizes; moving them onto the same scale (`--hi-body: 17px`
etc., doc 35 section 2.6) is open.

### 4. Evidence

Commit `p8/type` after the merges with `harness/resident-node` (Markdown stream c0002f8, voice stream + Home scroll fix ff1a5e4).

- Lints: lint-type (and `--self-test`), lint-copy (926 keys, with the zh-Hans punctuation check), lint-bg, lint-icons, lint-keys,
  lint-ui: all ok. `check-device`: BUILD SUCCEEDED.
- `test kit` PASS; `test design` 105 tests pass (TypeTokensTests: six sizes, 1:1 text styles, line boxes per script, tracking only on
  Latin display, two weights + PingFang cascade, measured face metrics, AX1 sizes equal the system's); `test app` 306 tests pass
  (MarkdownRendererTests: every row of the table is a HiType role).
- UI tests, full suite, `KB_LANG=en` 101 pass / 4 fail, `KB_LANG=zh` (now really Chinese) 98 pass / 7 fail; after the two fixes in
  section 2 (fold swipe, cards-stream scene) every failure left also fails on the base ff1a5e4 in the same language:
  `KeyboardUITests` testPinyinComposing / testPlusWhileComposingKeepsTextAndOpensMenuAbove / testTapBlankWhileComposingCommitsAndDismisses
  (the simulator has no Pinyin keyboard: "globe not found"), and in zh `CardKeyDrawerUITests.testDismissWithoutSaveClearsTheDraftAndThePasteboard`
  ("the image key row"). `HistoryUITests.testOlderPagesLoadAsYouScroll` failed once in zh and passed on the rerun.
- Dynamic Type AX1 / AX3 and the 375 pt phone: shots below; nothing clips or goes vertical after the segmented-control fix; the Stage
  caps at AX1 (display 38).
- Island (real system island, app in the background, round 6 method, same simulator before and after): compact 140.7 x 36.7 pt in
  working / needs attention / completed both before and after; expanded (alert) 110.7 pt both. The compact island has no words.
- Screenshots: `/data/projs/anet-ios/artifacts/r7/type/` (`before/`, `after/`, `after/375/`, `*/island-real/`; index in its README):
  Home greeting, answer short and long, chat with keyboard, card shelf, task working / done, report, approval, approvals page, memory,
  moments, settings, menu, Peek, source drawer, what was sent, a document, history, island gallery, Lock Screen cards; en + zh, light,
  dark where relevant, AX1 and AX3.

### 5. Open

- `Font.sh` / `.shMono` / `ShSize` / `ShWeight` shims: deleted 2026-12-11 (every round 7 branch is merged); lint-type still rejects the names.
- HTML reports: done 2026-12-11. `MarkdownHTML.css` (HiCore) is built from `MarkdownHTML.scale` (the six roles with both line
  boxes, held equal to `HiType` by `TypeTokensTests.printScaleEqualsTheTypeScale`), mirrors the Markdown table (h1 title, h2 body,
  h3 to h6 callout, 500 only, code meta on 18, tables and sources caption) and switches to the Han boxes and 14 px paragraph gap
  under `lang="zh-Hans"`, which `page` sets when the report contains Han.
- Stack-gap tokens: done 2026-12-12. `HiTextStack` (HiDesign, `Type.swift`) sets texts one under the other at
  `HiFont.gap(upper, above: lower, size:)` (the `HiType.gap(above:)` table, scaled on the upper role's Dynamic Type curve and held
  at its cap: caption over caption is 4 at the default size and about 10 at AX3) or, for paragraphs of one role, at the role's
  paragraph gap. Components: `ShItemContent` (callout over caption, 2), `ShField` horizontal and `ShSwitch` (caption over caption,
  4, was 2), a read-only `ShField(label, value:, description:)` (label, value and description at 4; the Node drawer's values and the
  Pair drawer's hub, which had 8 under the label), `ShDrawerHeader` / `ShSheetHeader` (title over caption, 8, was 6), `ShCardHeader`
  (8, was 4), `ShAlert` (callout over callout, 8, was 2), toasts (2), `ShAlertDialog` (body over callout, 12, was 8), the Empty
  family (title over description 12, was 8; the media keeps its 8 above the title), `HiChartCard` (title over subtitle, 8). Pages
  and drawers: Agents (section label over description 4, was 8; the local agent's and the trust level's paragraphs 6, was 12; agent
  drawer header 8, was 2), Node drawer card section (4, was 12), Background drawer (the five closing paragraphs 6, was 20), Inbox
  question (header over question 6, was 8; option over meaning 4, was 2) and task conversation (head over the words 4 or 6, was 4; a
  message over its delivery line 2, was 4), the task drawers ("Result" / "Hi asks" over the text 6, was 8), Peek (link title, host,
  summary 8 / 4, was 8; question over the answer 6, was 12), document Peek (title over preview 12, over the missing line 8, was 12),
  What was sent (8, was 4), command rows (6). Home: greeting and notices (display over caption 12, as before; the offline notice,
  title over caption, 8, was 12), the photo question (caption over display 6, was 4), the run's question (6 / 8, was 8), history
  rows (callout over body 8, meta under body 8 and under callout 2, all were 4). Spacing between blocks, fields, sections and
  controls (16 and above, a label over a control, a control over its description) is unchanged. Lint: `lint-type.sh` reports a
  `VStack` / `LazyVStack` with a numeric spacing under 16 between two adjacent texts (self-test: 14 planted violations); on the tree
  before this change it reports 25 stacks, now none. Test: `TypeTokensTests.stackGapsScaleOnTheUpperRolesCurve`. Shots (before
  24dba2f and after, en and zh, default and AX3; history rows from `HistoryUITests`): `artifacts/r8/gaps/` (README).
- At AX3 the three-segment speech picker truncated "English": done 2026-12-11. `ShToggleGroup` / `ShToggleGroupMulti` stack
  their segments in one column (full-height rows, a rule between them) when the labels do not fit side by side at full width
  (`ViewThatFits`); the row layout is unchanged wherever it fits. Shots: settings at AX3 (en, zh), AX1 and default.
- Han text with curly quotes or an ellipsis: done 2026-12-11. `HiFont` builds a CJK variant (`script: .cjk`) whose Geist face
  leaves out `HiFont.hanPunctuation` (curly quotes, ellipsis, em dash, middle dot), so PingFang sets them in Chinese strings;
  `.hiType`, the Markdown table, the Stage flow text and its measure pass the string's script. Latin text keeps Geist's forms;
  code stays Geist Mono. Test: `TypeTokensTests.hanPunctuationComesFromPingFangInChineseText`.
- The composer used the Latin variant for both scripts: done 2026-12-12. `ShTextView` (`ShInputGroup.swift`) sets its whole text in
  the CJK variant once the text has Han (`HiScript.of`) and back in the Latin one when the last Han character is deleted; it
  switches only when no text is marked (a committed pinyin candidate, send, focus loss), never during composition, and changes
  attributes, not characters, so the selection stays. Both variants are Geist at the same scaled size, and the 24 pt field box and
  the baseline offset come from the Latin font in both: the pill, the caret and marked text do not move. Tests:
  `ShTextareaIMETests.fontFollowsTheScriptWithoutMovingTheLine` (a real `UITextView`: Geist quotes, then PingFang after a committed
  他; the first glyph, the caret, the marked-text rect and the field height unchanged; Geist again once 他 is deleted) and
  `TypeTokensTests.composerVariantsShareTheLineAndDifferInHanPunctuation`. `KeyboardUITests` (`KB_LANG=zh` on the simulator "ANetHi
  VOICE", which has the Pinyin keyboard): 11 of 11 pass before and after, testPinyinComposing,
  testPlusWhileComposingKeepsTextAndOpensMenuAbove and testTapBlankWhileComposingCommitsAndDismisses included. Shots: `composer-han`
  / `composer-latin` in `artifacts/r8/gaps/`.
- The kept-trace line can show a raw heading marker ("Kept: # Kangguan Technology: ...", scene run-report-done): done 2026-12-06 in
  3f7e39a (`TraceFormatter.sentence` passes a Markdown body through `MarkdownPlain.line`;
  `TraceFormatterTests.aKeptReportIsNamedWithoutMarkup`), after the section 4 shots were taken; this entry was not updated then.
  Checked 2026-12-12: the scene shows "Kept: Kangguan Technology: researc..." and "已记下：康冠科技调研报告 ..." (shots `run-report-done` in
  `artifacts/r8/gaps/`), and the app path has its own test now: `TraceMaker.kept` (the kept-note receipt) on the scene's report
  note, `HomeHistoryTests.keptReportOnTheTraceHasNoMarkup`.
- Device check of the PingFang cascade and line boxes on a real phone (the simulator's PingFang metrics were used): still open
  (owner). It now also covers the composer's switch to the CJK variant with the Pinyin keyboard and the stack gaps at the phone's
  text size.
