# ANet Hi UX v3, Concept A: "The page is the note" (typographic poster)

Date: 2026-12-02. Author angle: one clean sheet, set like a beautifully typeset note. No cards, no rails, no bubbles. Structure comes from scale, weight, tone, whitespace and a few hairlines.

Evidence status: pi.ai itself was unreadable (HTTP 403), so Pi-derived specifics are INFERRED from secondary sources. Everything marked "target" is a design hypothesis to be confirmed on the iPhone 13 Pro Max. Trust-level (T0-T3) wording must be reconciled with `CommandHub` definitions before shipping.

---

## 1. Core idea and principles

**Core idea.** Hi is one continuous sheet of paper. The latest thing, whatever Hi just said or you just captured, is set as a headline (38pt), and everything before it steps down in size like a page receding into the distance, so the whole app is one big conversation you read rather than a feed you scan.
Captures are not cards. They are lines of text with a physical trace (a thin waveform underline, a printed still), and every control is a plain word.

**Principles (each testable).**

1. **One headline.** At any time exactly one item is the Now line (38pt). Test: screenshot any state; a reviewer points at "the most important thing" in under 1 second, and all 10 of 10 point at the same line.
2. **Scale is time.** Type size decays with age (tiers R0 to R4, section 2.4). Test: scroll up 20 turns; every tier step is visible, nothing below 15pt, nothing unreadable.
3. **No containers unless essential.** Allowed containers: image and keyframe objects, the high-risk approval rule, full-screen viewers. Test: grep the view code for `RoundedRectangle`/`.background(` on text blocks; zero hits.
4. **Two voices by position and tone, not by bubble.** Hi is flush left, ink, weight 500. You are indented 40pt, ink at 64%, weight 400. Test: cover the page in grey; people still tell who speaks.
5. **Words, not chips.** Actions are plain text words (Keep, Ask, Allow once, Undo). No outlined buttons, no stamp boxes. Test: no horizontal chip rows exist anywhere.
6. **One horizontal gesture, owned by the page.** Swipe left anywhere reveals the strip. No row swipes. Test: 200 swipes across text, images and the mic region produce zero accidental deletes or pins.
7. **Nothing is sent that is not sent.** Before pairing, tasks read "Kept for later. Nothing has been sent." in the headline itself. Test: pre-pairing audit finds no verb "sent" attached to an unsent task.
8. **Waiting-on-you cannot be scrolled away.** Pending approvals pin above the dock until resolved. Test: with 3 pending items and 400 entries, the waiting line is visible on every scroll position.

---

## 2. Home screen (iPhone 13 Pro Max, 428 x 926 pt, notch, top safe 47, bottom safe 34)

### 2.1 Layout (points)

| Zone | Frame | Notes |
|---|---|---|
| Paper | full bleed, `Color.sh.background` | No header bar. |
| Smile logo | x24, y59, 22 x 22; hit 44 x 44 centred | Brand red. Tap = jump to Now. Long-press = nothing (v2 Archive long-press dropped). |
| Strip button | hit 44 x 44 at x360..404, y52..96; Lucide `panel-right` 20pt, ink-3 | Visible fallback for the swipe. A red unread dot (6pt) at its top-right when anything is waiting. |
| Top fade | y0..120, paper to transparent | Text dissolves under the notch zone instead of being cut. |
| Margins | left/right 24, content width 380 | You-turns indent 40 (width 340). |
| Scroll area | y0..(926-dock) , top content inset 112, bottom inset = dock + 16 | `defaultScrollAnchor(.bottom)` once history exists. |
| Waiting line | sits directly above the dock, 20/26, only when something waits | Section 7. |
| Dock | y820..892 (72pt) plus bottom safe 34; 0.5pt hairline at its top (border at 100%) | Contains Plus, text line, Mic. |
| Plus | hit 44, x24..68, icon `plus` 22 | Opens attach words (4.3). |
| Text line | x76..336 (260 wide), 24/30 | Placeholder "Say something" in ink-4. Grows upward. |
| Mic | 56pt circle, x348..404, centre y856; fill `foreground`, glyph `mic` in paper | The only solid object on the page. |

Bottom-anchored like Pi's thread: the newest item sits just above the dock, history recedes upward. Exception: first run and an empty note use a top-third hero (headline first-line baseline at y about 250).

### 2.2 Type scale (Geist unless stated; roles map to `hi(.role)` with `relativeTo`)

| Role | Size / leading | Weight | Tracking | Tone | Use |
|---|---|---|---|---|---|
| `now` | 38 / 42 | 500 | -0.9 | ink | R0: the Now line (gist, 60 chars budget, max 4 lines) |
| `lede` | 26 / 32 | 500 | -0.4 | ink | R1: Hi turns of the last few items |
| `youNow` | 26 / 32 | 400 | -0.3 | ink-2 (64%) | Your turns in R1 |
| `body` | 20 / 28 | 400 | -0.1 | ink | Body under a headline, expanded transcripts, answer body, R2 Hi turns |
| `bodyYou` | 20 / 28 | 400 | -0.1 | ink-2 | R2 your turns |
| `reading` | 17 / 25 | 400 | 0 | ink-2 | R3 older turns, details lists |
| `digest` | 15 / 21 | 400 | 0 | ink-3 | R4 week digests |
| `caption` | 13 / 18 | 400 | 0 | ink-3 | Privacy line, "Kept 14:02", states |
| `action` | 20 / 24 | 500 | -0.1 | ink (primary) / ink-3 (secondary) | Text-word buttons |
| `micro` (Geist Mono) | 11 / 14 | 400 | +0.4, caps | ink-3 | Day marker, duration, result source, IDs only |
| `composer` | 24 / 30 | 400 | -0.2 | ink | Dock text, placeholder ink-4 |
| `live` (recording) | 34 / 40 | 500 | -0.7 | three tones | Live transcript (section 3) |

Simplified Chinese: `now` 34/46 with tracking 0, `lede` 24/36, `body` 19/30, `reading` 17/27, no negative tracking anywhere, PingFang fallback weight 500 to 600. Chinese headline budget is about 30 characters (380 / 34 gives 11 per line, 3 lines). Latin inside Chinese stays in Geist with 0.08em kerning pad each side.

Width check (Geist average about 0.52 em, so 38pt gives about 20 characters per line, so a 60-character headline wraps to 3 lines). Hi's copywriting rule: a headline is at most 60 characters; anything longer is split at the first sentence, with the remainder going to `body`.

### 2.3 Tokens

Palette comes only from `Color.sh` neutrals: paper = `background`, ink = `foreground`, ink-2 = foreground at 64%, ink-3 = `mutedForeground`, ink-4 = foreground at 28%, hairline = `border`. Brand red appears only in the smile logo, the recording/LIVE dot, the unread/waiting dot. Spacing unit 4; turn gap by tier: R0 to R1 28, R1 20, R2 16, R3 12, R4 10.

### 2.4 Recession tiers (scale is time)

| Tier | Which items | Hi / You sizes |
|---|---|---|
| R0 Now | the latest one item | 38 |
| R1 Recent | the previous 4 items, if within today | 26 / 26 |
| R2 Day | rest of today and all of yesterday | 20 / 20 |
| R3 Archive | 2 to 14 days old | 17 |
| R4 Digest | older than 14 days: one line per week | 15 |

Tiers are computed per entry at projection time (memoised on `entries` change and on day rollover), never per frame. A tier change on new arrival animates as the "relay" (section 8, M1). Tap any small item once to **lift** it to R1 scale in place (a re-read mode); tap again to return. Tapped playback or long-press menus still work.

Day markers: a single `micro` line, flush left, with a 0.5pt hairline running to the right edge: `TUE 1 DEC`. Not sticky, not tappable except to open Find at that date (section 6).

### 2.5 What Hi says first

Hi's opening line is a **ghost line**: shown as the Now line, never written to memory, and not part of history. It appears only if you were away more than 2 hours (otherwise the page resumes at the last real item). It fades out when you capture or type anything. Priority: waiting > finished work > first-run > absence > time of day.

| Situation | Headline (`now`) | Caption / second line |
|---|---|---|
| First run | Hi. Tell me anything. I'll keep it. | Everything stays on this phone. |
| First run, after 1st capture | Kept. That's how it works. | Hold the mic to talk, or just type. |
| Morning (05-11) | Good morning. | What's on your mind? |
| Afternoon (11-17) | Hi again. | Anything to keep? |
| Evening (17-22) | Good evening. | Want to look back on today? |
| Late (22-05) | Still up? | I'll keep whatever you say. |
| Waiting approvals | Two things are waiting on you. | The first: let the research agent read your calendar. |
| Finished work | Your research agent has finished. | Want the short version? |
| Absence over 7 days | Welcome back. It's been 9 days. | I kept 14 things while you were away. |
| Yesterday busy | Yesterday you kept 7 things. | Want them in one line? |
| Offline | I'm offline, but I'm still keeping everything. | Questions will wait. |
| Not paired | Tasks wait here until you pair. | Nothing has been sent. |

Tone: warm, brief, confident, never cute, no emoji. At most one question per line.

### 2.6 After 1 day

Eight items today. The page shows Now at 38 (the last capture, with its small "Kept 16:40" caption), four items at 26, three at 20 above that, a `YESTERDAY` marker, then yesterday at 20. About 55% of the screen is white space.

### 2.7 After 6 months

5000+ items. Today at R0 to R2, then two weeks at R3 (17pt), and above that a column of weekly digests at 15pt, each one deterministic text built from titles (no cloud): "Week of 14 Sep. KV cache notes, the quote thread, 3 screenshots on pricing." Tap a digest to unfold that week to R3 in place. The windowed store (400 rows / 90 days) is unchanged; digests come from SQL aggregates plus top titles, and loading earlier is automatic on scroll (sentinel), not pull-to-refresh. The right-edge scrubber (section 6) moves through months quickly.

---

## 3. Conversation model: how everything is typeset

Grammar: **a turn is a headline-able gist, then optional body, then optional caption, then optional action words.** Gist = first sentence or title (<= 60 chars). Attachments (image, waveform) hang beneath the gist.

### 3.1 Text turns

- **You, typed or pasted.** Indent 40, ink-2, size by tier. When it is the Now item it takes `now` size but stays ink-2 weight 400 so it does not outrank Hi. Caption beneath: `Kept 14:02` (13pt, visible only for R0 and R1; micro time on lift).
- **Hi reply (Ask).** Lede = first sentence at `now`. Body at 20/28. See 3.3.
- **Hi annotation** (title, date found, rewrite): a `caption` line under the item, ink-3, with an action word "Undo" or "Keep original" for 6 seconds. Never mono, never a margin rule.
- **Long text** (> 3 lines at body): clamp at 3 lines, caption `+ 212 more words`, tap expands in place. Over 8 lines opens the existing full editor (E1) as a full-screen sheet.
- **Paste.** Pasted text is a You turn; if over 400 characters it arrives clamped. The "Paste" word appears in the accessory row only when the pasteboard has new content (use `PasteButton`, text-only label style; see risks).

### 3.2 Captures

| Capture | Rendering |
|---|---|
| **Voice** | Gist = transcript's first sentence at tier size, with a **thin waveform underline** (1.5pt bars, 14pt tall at R0, 8pt at R2) spanning the text width, `0:42` micro at the right end. Tap = play; the playhead sweeps and words tone from ink-2 to ink using word audio time ranges (`audioTimeRange`). Body = rest of the transcript, clamped at 3 lines. State while transcribing: `Listening back...` ink-3. Failure: "I couldn't read this one." with word "Try again". |
| **Voice, LIVE** (while recording) | Section 3.2.1. |
| **Screenshot** | Headline = Hi's reading (title), e.g. "A pricing page with three tiers." The still is printed under it: width 228pt (60% of content), 4pt corner radius, no border, no shadow. A burst of screenshots is one headline "3 screenshots, 2 duplicates folded in." with up to 3 stills in a fixed row (no scroll), tap opens the viewer (E2). |
| **Show & Tell** | While recording: caption row "Recording the screen. Say what you're showing." plus the LIVE dot and timer. After: headline = narration gist, `1:12` micro, 3 keyframe stills in a row (96 x 96, 4pt radius) and "+4" micro. Tap a still opens E2. |
| **Photo** | Same as screenshot. |
| **Link / share sheet** | Headline = page title. Under it, domain in `micro` (`GITHUB.COM`). Your share note, if any, is a You turn under it. No preview card; an image is shown only if the provider supplied one, as an inline still. |
| **File** | Headline = file name; `micro` type and size; tap = Quick Look. |

#### 3.2.1 Recording with live transcript

The page below the last item becomes the live area; everything else dims to 40% and stops moving.
- Top caption row: red LIVE dot, `0:14` micro, and a small word toggle `中 / EN` (switch starts a new analyzer on the same audio, per doc 03). The speech language is independent of UI language.
- `live` text (34/40) in three tones: confirmed = ink, firm = ink at 70%, tail = ink at 40%. The tail never shrinks when retracted; refresh throttled to about 8 Hz; the last 4 lines are visible and older lines scroll up and step down in size.
- The waveform underline is live (drawn from the existing 20fps level source, outside the observable stream).
- Mic becomes a stop square (56pt). Hints in caption: "Slide up to lock, slide left to cancel" appear only during the first 3 uses.
- If live transcription fails: headline "Listening." plus waveform. Recording continues; the file transcribes after stop (existing path). Never block capture on speech.
- On stop: live text settles into the final item with a 200ms tone-to-ink crossfade and the waveform keeps its shape as the underline. Final text replaces the live text only if it differs, as a quiet crossfade.

### 3.3 Ask answers

```
        What did we decide about the quote?        <- You (indent 40, 26, ink-2)

You decided to hold the quote until Friday,        <- lede, now 38
pending the new numbers. [1][2]

Mira said the old figure was too high, and you     <- body 20/28
asked for a revised version before sending.

1  Voice, Tue 24 Nov  "hold it until Friday"       <- sources, reading 17
2  Link, Mon 23 Nov   Quote template v3

Used 2 memories. 2 details hidden before sending.  <- caption 13
Answered by DeepSeek.   What was sent
```

- Citations: `[n]` inline as superscript Geist Mono 11, ink-3. The sources list (reading 17) is one line each with a `micro` date; tap jumps the note to that entry (highlight fades over 1.2s) and a "Back to answer" word appears above the dock.
- Privacy line: caption, one sentence for what was used and hidden, one for the provider. "What was sent" (action word) expands the redacted outbound text in place (what the model got), body size, ink-3.
- Streaming: words reveal as they arrive (M2). If cloud Ask is off: "Ask uses the cloud. Turn that on?" with words "Turn on" and "Not now" (writes a SETTING line with Undo).
- Offline: headline "I can't reach DeepSeek right now." caption "Your question is kept. I'll answer when you're back." and below, local memory results as a list ("Here's what I found on this phone:") at `reading`. Tap "Answer now" retries.
- Question without a good answer: "I don't have anything on that yet." + "Search anyway" word.

### 3.4 Command: tasks and approvals

- **Task draft** (you said something command-like, or chose Task): headline is Hi's restatement, e.g. "Ask the research agent to summarise the quote thread by Friday." Caption: "To: Research agent. Needs: read notes." Words: `Send` `Edit` `Not now`. Before pairing, the primary word reads `Keep for later` and the headline is followed by caption "You haven't paired with your Agent Network yet. Nothing has been sent." State line afterwards: `Kept for later` (ink-3, hollow dot), and a standing `Pair now` word.
- **Task progress.** One living line (`body`): "Working. Step 2 of 3: reading the repo." plus a 1pt progress hairline across the content width (the only container-like thing; it is a progress indicator). "Steps" caption word expands the list at `reading`. The line updates in place; it never spawns turns per step. Live Activity continues to mirror it.
- **Result.** Becomes the Now line: headline = result gist, body = details, caption `Research agent, 3 min`, words `Keep in note` (already kept; shown as `Pinned` toggle), `Ask a follow-up`. Failure: "The research agent couldn't finish." caption reason, words `Try again` `Reassign`.
- **Approval, low risk.** Headline question at `lede` (26): "Let the research agent read your calendar?" Caption: "For this one task." Words side by side at `action` 20: **Allow once** (ink) and Deny (ink-3), over a 0.5pt hairline. Long-press Allow once: "Always allow for this agent...".
- **Approval, high risk.** A 2pt ink rule above the block (the only strong rule in the app; this is the justified container). Caption "Needs your OK. This can't be undone." Three fact lines at `reading`: what, where, reversibility. Primary word: **Hold to allow** with a hairline that fills over 0.6s under the word (haptics at start and at completion). Deny beside it. No red. Cannot be dismissed or collapsed.
- **Trust.** Section 7.

### 3.5 Settings, permissions, errors

- **Settings change.** A one-line `body` from Hi: "Done. Answers now stay on this phone." caption `Undo` word for 5 s, then it stays as a plain history line (still a SETTING record in the ledger).
- **Slash commands** stay deterministic: typing `/` at line start shows a vertical list of words at `body` above the dock (`/language`, `/privacy`, `/backup`, `/deleted`, `/archive`, `/settings`). No chip row.
- **Permission priming** appears at the moment of need, in Hi's voice: headline "May I use the microphone?" caption "To hear you. Audio stays on this phone." words `Allow` `Not now`; then the system prompt. After denial: "No problem. You can type instead." with `Open Settings`.
- **Errors.** Inline at the place of failure, never a banner: "I couldn't save that photo." `Try again`. Non-blocking errors are `caption`; blocking ones take `now`. Offline is a standing caption above the dock (`Offline. I'm still keeping everything.`), not a headline once a thread exists.
- **Undo for delete.** The item is replaced by a `caption` line "Deleted. Undo" for 5 s; 7-day Recently deleted lives in Settings.

### 3.6 What collapses

Old tiers (size), long text (3 lines), steps, "what was sent", screenshot bursts, digests, delete undo. What is never collapsed: waiting approvals, privacy line on any cloud answer, Not-sent status on unpaired tasks.

### 3.7 Container justification

Only these are containers: (1) inline images and keyframes (they are objects, not text); (2) the high-risk 2pt rule; (3) full-screen viewers E1/E2/E3 and the Settings detail screens; (4) the progress hairline. Everything else is text on the sheet.

---

## 4. Composer

### 4.1 Writing
The dock text line is the next line of the note. Tap it and the keyboard rises; the line grows upward to a maximum of 40% of the screen height while the note above dims to 60% and stays scrolled to the end. Typing size is `composer` 24/30. Above the keyboard an accessory row of words appears right-aligned: `Keep`, `Ask`, and (only if command-like) `Task`; the predicted one is ink, others ink-3 (ends with ? or contains "what/when/why/how" selects Ask). Return = Keep by default (per existing `hiEnterSaves` setting; a "New line" word sits in the accessory row). Dates found are annotations after saving, not chips.

### 4.2 Hold to talk
Mic gesture state machine reuses v2 semantics: tap starts locked recording; hold >= 280ms is hold-to-talk with release saving; slide left > 80pt cancels; slide up > 60pt locks. While touching the mic or recording, the pager is disabled. Immediate haptic (.rigid) at start, .soft at stop.

### 4.3 Attach
Tapping `+` swaps the text line for four text words stacked vertically above the dock at `body`: **Photo**, **Screenshot**, **Show & Tell**, **Camera**, plus **Paste** when relevant and `More` for Files. No chip row; tap outside closes. Share-sheet, widget, Back Tap and App Intents entries are unchanged.

### 4.4 The moment of sending
Keep: the typed line lifts out of the dock, the text scales from 24 to the Now size (38) while translating to its position, the previous Now item demotes to R1 (38 to 26) and everything above steps down one tier (the relay, M1). A hairline underline is drawn under the new line for 200ms then fades (this replaces the SAVED stamp). The save is committed before animation starts (<50ms). Ask: the same but the lifted line becomes a You turn, and Hi's answer takes the Now slot with word reveal.

---

## 5. Swipe-left strip

**Gesture.** Anywhere on the note page (not only the edge; the left edge belongs to the system). Implementation: horizontal `ScrollView` with two items, [note page full width, strip 168pt], custom snapping to offsets 0 and 168, so paging, velocity, and vertical/horizontal arbitration are native and inner vertical scroll still works.

| Parameter | Value |
|---|---|
| Start | horizontal pan after 12pt where abs(dx) > 1.5 x abs(dy) |
| Commit open | drag > 56pt or predicted end > 84pt or velocity > 400pt/s |
| Rubber band | beyond 168pt resistance 0.35; right swipe on closed page bounces 0.3 |
| Haptic | `.soft` impact when passing the commit threshold, `.light` at settle |
| Keyboard | resign focus when drag begins |
| Width | 168pt; note stays visible 260pt wide, translated left and dimmed to 40% |

**Contents** (labels `lede`-ish 24/30 weight 500, left-aligned at x24 inside the strip; Lucide icons 20pt to the left of labels; tap area full width, 56pt tall):

```
 Note          (current, ink)
 Find          search
 Waiting   2   bell, red dot if > 0
 Agents        network
 Library       layers

 (spacer)
 Settings      settings-2     44pt hit, bottom
```

**What each opens** (all are full pages in the same typographic language, they slide over the note with 340ms parallax):
- **Find**: section 6.
- **Waiting**: every item waiting on you, the same typeset blocks as in the note (approvals, clarifications, "N to send" queued tasks).
- **Agents**: each agent as a 26pt name line, a caption of its last activity, and its trust ladder (section 7).
- **Library**: a typographic index: "212 voice, 340 screenshots, 58 links, 21 tasks, 14 asks" at 38pt in a vertical list. Tap one and the note re-renders as a lens showing only that type, with a caption `Showing voice. Clear` above the dock. This replaces the filter chips.
- **Settings**: sentences, not toggles. Language (English / 简体中文), Voice language (Auto / 中文 / English), Privacy (Ask uses the cloud: on/off, sensitive details), Permissions, Quick entries, Backup, Recently deleted, About. Each row: label 17 ink-3, value at 26 ink; tap changes inline or drills in. Every change leaves a one-line SETTING note with Undo in the note.

**Closing.** Swipe right anywhere, tap the visible note strip, the Note item, or the smile (top-left on every tab). Back from a tab page: swipe right (returns to the note with the strip closed).

**Conflicts and resolutions.**
- Vertical scroll: native paging arbitration.
- Row swipe (v2): **dropped**. Delete, Pin, Copy, Share, Info are in the long-press menu and VoiceOver custom actions.
- Text selection: disabled in-page by default; long-press menu offers "Select text", opening a selectable sheet. This avoids loupe/pager conflicts with large text.
- Mic hold: pager disabled in mic region and while recording.
- Nested horizontal scrollers: none exist in v3.
- Pull to refresh: removed; history loads by sentinel. Overscroll at top reveals Find (section 6).
- System: no NavigationStack, so the left-edge back gesture is free; leave Control Center area alone.

---

## 6. Recall without traditional navigation

- **Scroll back months.** The page is the history. Tier recession plus weekly digests keep it light. A 12pt wide scrubber hairline appears at the right edge during fast scrolls; dragging it shows a floating `micro` label (`SEP 2026`) and jumps the window (`window(around:)`).
- **Find (strip tab, or overscroll at the very top of the page by 72pt).** A headline-size field "What are you looking for?" (38pt placeholder, ink-4). Results appear as typeset lines: gist at 20, then `micro` `TUE 24 NOV . VOICE`. Type words instead of buttons: under the field, inline words `Voice  Shots  Links  Tasks  Asks` and `Any time` (wrapping text, not a scroller). Tap `Any time` to type naturally ("last week", "november") using the existing range parser, or tap months in the listed `2026 / Dec 212 / Nov 340 ...` index (counts from SQL aggregates).
- **Reading old memories.** Tap a result: you return to the note scrolled to it, lifted to R1 scale with a 1.2s highlight, and a word `Back to now` appears above the dock if you are more than 2 screens away.
- **Ask.** There is no Ask tab: you ask by typing a question in the dock or speaking it. If a Find query ends with "?" the first result is the word line "Ask Hi instead".
- **Jump to a date.** Find with `on 12 Nov`; the date parser also runs on typed words in Find. No calendar dropdown.

---

## 7. Command: who is waiting on me, and trust

- **Waiting line.** When anything waits (approval, clarification, "N to send" tasks after pairing), a line sits directly above the dock: red 6pt dot, then `body` 20pt "2 waiting on you" and a caption of the first one. It is fixed and cannot scroll. Tap expands it in place upward into the actual approval blocks (3.4), the note dims; collapse by tapping outside. One approval expands at a time; "2 more" caption below.
- **Redundancy so nothing is missed.** (1) The waiting line in the note. (2) The Now line becomes "Two things are waiting on you." on open (greeting priority). (3) Red dot on the strip button and on the Waiting tab. (4) Existing notifications and Live Activity for approvals. (5) A high-risk approval cannot be dismissed, only resolved.
- **Queued before pairing.** The Waiting tab shows "3 kept for later. Nothing has been sent." plus `Pair now`. After pairing: `Review` and `Send all`.
- **Trust UI (Agents tab).** A ladder of four lines at 22pt, current one in ink with weight 500, others ink-3, and a one-sentence caption under the current one. Tap to set; the change writes a SETTING line with Undo. Draft wording (to reconcile with CommandHub):
  - T0 "Ask me every time."
  - T1 "Ask me before anything that changes something."
  - T2 "Ask me only when it's risky."
  - T3 "Don't ask. I trust it." (high-risk still always holds)
  Raising trust shows a confirm sentence with `Hold to confirm`.

---

## 8. Motion (transitions.dev style; use `Motion.smooth` / `smoothOut` / `blurFade` tokens; durations are targets)

| # | Signature | Spec | Reduce Motion |
|---|---|---|---|
| M1 | **The relay.** On any new item, old Now demotes tier by tier while the new item arrives | sizes interpolate over 380ms `smoothOut`; each older tier steps 40ms later (max 4 steps); position by matched geometry | Instant tier change with 150ms crossfade, no scale |
| M2 | **Word reveal.** Hi's lines appear word by word | each word: opacity 0 to 1, blur 6 to 0, y 4 to 0, 220ms ease-out; stagger 28ms; total capped at 900ms (stagger shrinks for long text); tap anywhere skips; streaming appends by chunk | Whole line fades 150ms |
| M3 | **Send lift.** Typed text lifts from dock into the Now slot | 24 to 38 scale, 320ms `smoothOut`; underline draws 200ms | Crossfade 120ms |
| M4 | **Capture landing.** A voice or still settles on the page | text from live tones to ink over 200ms; waveform underline draws left to right 420ms; a still rises 8pt and fades from blur 8 over 300ms | Fade 150ms |
| M5 | **Peel.** Strip opens | page translates -168 with interactive progress, dims to 40%, strip labels stagger 30ms with 8pt rightward travel; settle spring response 0.35, damping 0.9 | Fade the dim and place labels, no stagger, no translate |
| M6 | **Mic grow.** Hold to talk | mic 56 to 72 over 180ms spring; dock text fades out 120ms; live area fades in 200ms; LIVE dot pulses 1.2s loop at 0.5 to 1.0 opacity | No pulse, simple fades |
| M7 | **Hold to allow.** Hairline fills under the word | linear 600ms, haptic rigid on start, success notification at the end; releasing early retracts in 150ms | Same fill (it is an input state, not decoration) |
| M8 | **Lift.** Tap an old item to re-read | size tier interpolation 260ms `smooth` | Instant with crossfade |
| M9 | **Waiting expand.** Waiting line unfolds | height spring 0.4s, note dims 120ms | Instant, no dim animation |
| M10 | **Tab slide.** Strip item to full page | page 340ms `smooth` with 30% parallax; smile morphs back arrow (`MorphIcon`) | Crossfade 150ms |

Only new items animate; scrolling history never plays reveal, which keeps a 5000-entry stream cheap.

---

## 9. Dark mode, Dynamic Type, VoiceOver

- **Dark.** All colours via tokens. Headline weight drops 500 to 450 (light-on-dark looks heavier), hairlines at 12% white, live-transcript tones become 100/72/42% white, image stills get a 0.5pt white-10% hairline outline for separation. Red unchanged.
- **Dynamic Type.** `now` scales relative to `.largeTitle` but is capped at 56pt (about AX2); other roles scale to AX3 (`.accessibility3`), `caption` and `micro` cap at `.xxxLarge`. At AX sizes: margins 20, You indent drops to 20, the dock grows to 88pt with 56pt icons, the strip becomes 220 wide, the waveform keeps 1.5pt but taller. Headlines are limited to 4 lines then truncate with `... more` (tap to read in full). Tracking relaxes to -0.3 above 48pt. Chinese leading 1.35 x size.
- **VoiceOver.** Each turn is one element: "Hi, 14:02. You decided to hold the quote until Friday." Order is chronological, headings trait on the Now line and day markers. Custom actions on each turn: Copy, Pin, Delete, Share, Info, Play. The page has a custom action "Open menu" plus the visible strip button; the strip items are normal buttons. The waiting line is announced via `.announcement` when it appears and is the first element of the toolbar group. The live transcript is not read while recording (avoids noise); on stop Hi announces "Saved. [first sentence]". Mic: "Hold to talk. Double-tap to start or stop." Hold to allow offers an alternative action "Allow", with a confirm dialog because VoiceOver cannot hold. All tap areas >= 44pt. Words-as-buttons carry the `.isButton` trait.

---

## 10. Wireframes (English copy, 428 wide shown as about 42 columns)

### 10.1 First run

```
+----------------------------------------+
| (smile)                           [|>] |
|                                        |
|                                        |
|                                        |
| Hi. Tell me                            |  38pt
| anything. I'll                         |
| keep it.                               |
|                                        |
| Everything stays on this phone.        |  17 ink-3
|                                        |
| Hold the mic and talk.                 |  20 ink-3, reveals
| Or just type.                          |  one after another
| Share anything to Hi from any app.     |
|                                        |
|                                        |
|----------------------------------------|
|  +   Say something               (mic) |
+----------------------------------------+
```

### 10.2 Typical home (returning, afternoon)

```
+----------------------------------------+
| (smile)                           [|>] |
|  TUE 1 DEC ---------------------------- | micro + hairline
|  Picked up the quote draft             |  20
|  Pricing page, three tiers             |  20
|                                        |
|  WED 2 DEC ---------------------------- |
|    What did we decide about the quote? |  26 You (indent)
|                                        |
|  Hold it until Friday, pending         |  26 Hi
|  the new numbers.                      |
|                                        |
|    Remind me to call Dan at 5          |  26 You
|                                        |
|  Remind me to call Dan                 |  38 Now
|  at 5.                                 |
|  ____________________                  |  underline, fades
|  Kept 14:02   Set for 17:00. Undo      |  13 caption
|----------------------------------------|
|  +   Say something               (mic) |
+----------------------------------------+
```

### 10.3 Recording, live

```
+----------------------------------------+
| (smile)                           [|>] |
|  (dimmed history, 40%)                 |
|                                        |
|  (o) 0:14                       中 / EN |  LIVE dot, micro
|                                        |
|  Let's make sure the KV cache          |  34, tone: ink
|  eviction doesn't hurt the             |  ink 70%
|  latency when we ver_                  |  ink 40% tail
|  ||||||||||||||||||||||||||||||||||    |  live waveform
|                                        |
|  Slide up to lock                      |  caption (first 3 uses)
|----------------------------------------|
|                                  [ ■ ] |
+----------------------------------------+
```

### 10.4 Ask answer with citations and privacy line

```
+----------------------------------------+
|                                        |
|    What did we decide about the quote? |  26 You
|                                        |
|  You decided to hold                   |  38 Now
|  the quote until Friday,               |
|  pending new numbers. [1][2]           |
|                                        |
|  Mira said the old figure was too      |  20 body
|  high, and you asked for a revised     |
|  version first.                        |
|                                        |
|  1  TUE 24 NOV  Voice "hold it..."     |  17
|  2  MON 23 NOV  Link  Quote template   |
|                                        |
|  Used 2 memories. 2 details hidden.    |  13
|  Answered by DeepSeek.  What was sent  |
|----------------------------------------|
|  +   Say something               (mic) |
+----------------------------------------+
```

### 10.5 Approval waiting (high risk expanded)

```
+----------------------------------------+
| (smile)                         [|>](.)|
|  (dimmed note)                         |
|========================================|  2pt rule
|  Needs your OK. This can't be undone.  |  13
|                                        |
|  Let the deploy agent push to          |  26
|  production?                           |
|                                        |
|  What   Push build 214                 |  17
|  Where  production (anet-prod)         |
|  Undo   Not possible                   |
|                                        |
|  Hold to allow          Deny           |  20 / 20
|  =========                             |  fills 0.6s
|  2 more waiting                        |  13
|----------------------------------------|
|  +   Say something               (mic) |
+----------------------------------------+
```

Collapsed state above the dock: `(.) 3 waiting on you` at 20pt.

### 10.6 Strip open (note translated left by 168)

```
+---------------------+------------------+
| (smile)             |                  |
|                     |  Note            |
|  Hold it until      |                  |
|  Friday, pending... |  Find            |
|  (note dimmed 40%)  |                  |
|                     |  Waiting  (.)  2 |
|                     |                  |
|                     |  Agents          |
|                     |                  |
|                     |  Library         |
|                     |                  |
|                     |                  |
|                     |  (gear)          |
+---------------------+------------------+
```

### 10.7 Find

```
+----------------------------------------+
| (smile)                                |
|                                        |
|  What are you                          |  38 ink-4 placeholder
|  looking for?                          |
|                                        |
|  Voice  Shots  Links  Tasks  Asks      |  15 words
|  Any time                              |
|----------------------------------------|
|  KV cache eviction, latency notes      |  20
|  TUE 24 NOV . VOICE                    |  micro
|                                        |
|  Quote template v3                     |
|  MON 23 NOV . LINK                     |
|                                        |
|  2026                                  |
|  Dec 212   Nov 340   Oct 291   ...     |
+----------------------------------------+
```

---

## 11. Copy deck (English / Simplified Chinese)

| Key | English | zh-Hans |
|---|---|---|
| hero.first | Hi. Tell me anything. I'll keep it. | 你好。想到什么都告诉我，我替你记着。 |
| hero.firstSub | Everything stays on this phone. | 所有内容只保存在这部手机上。 |
| hero.hint1 | Hold the mic and talk. | 按住麦克风说话。 |
| hero.hint2 | Or just type. | 也可以直接打字。 |
| hero.hint3 | Share anything to Hi from any app. | 在任何 App 里都可以分享给 Hi。 |
| hero.afterFirst | Kept. That's how it works. | 记下了。就是这样。 |
| greet.morning | Good morning. | 早上好。 |
| greet.afternoon | Hi again. | 又见面了。 |
| greet.evening | Good evening. | 晚上好。 |
| greet.late | Still up? | 还没睡？ |
| greet.waiting | Two things are waiting on you. | 有两件事在等你。 |
| greet.done | Your research agent has finished. | 研究助手完成了。 |
| greet.away | Welcome back. It's been 9 days. | 欢迎回来，已经 9 天了。 |
| greet.offline | I'm offline, but I'm still keeping everything. | 我现在离线，但仍会记下一切。 |
| placeholder | Say something | 说点什么 |
| action.keep | Keep | 记下 |
| action.ask | Ask | 问 Hi |
| action.task | Task | 交办 |
| action.undo | Undo | 撤销 |
| kept | Kept {time} | 已记下 {time} |
| long.more | + {n} more words | 另有 {n} 个词 |
| voice.reading | Listening back... | 正在回听... |
| voice.fail | I couldn't read this one. | 这段我没听清。 |
| voice.retry | Try again | 重试 |
| live.cancel | Slide left to cancel | 向左滑动取消 |
| live.lock | Slide up to lock | 向上滑动锁定 |
| live.fallback | Listening. | 正在听。 |
| shot.burst | {n} screenshots, {m} duplicates folded in. | {n} 张截图，已合并 {m} 张重复。 |
| tell.live | Recording the screen. Say what you're showing. | 正在录屏。边操作边说。 |
| ask.privacy | Used {n} memories. {m} details hidden before sending. | 用到 {n} 条记忆，发送前隐藏了 {m} 处细节。 |
| ask.provider | Answered by {model}. | 由 {model} 回答。 |
| ask.sent | What was sent | 发出去的内容 |
| ask.empty | I don't have anything on that yet. | 这方面我还没有记录。 |
| ask.offline | I can't reach DeepSeek right now. | 暂时连不上 DeepSeek。 |
| ask.offlineSub | Your question is kept. I'll answer when you're back. | 问题已记下，联网后我再回答。 |
| ask.cloudOff | Ask uses the cloud. Turn that on? | 提问需要使用云端。要开启吗？ |
| task.keepLater | Keep for later | 先留着 |
| task.unpaired | You haven't paired with your Agent Network yet. Nothing has been sent. | 你还没有连接 Agent Network，任务尚未发出。 |
| task.keptLater | Kept for later | 已留存，待发送 |
| task.pair | Pair now | 现在连接 |
| task.send | Send | 发送 |
| task.progress | Working. Step {i} of {n}: {step}. | 进行中。第 {i} / {n} 步：{step}。 |
| task.fail | The research agent couldn't finish. | 研究助手没能完成。 |
| approve.low | Let the research agent read your calendar? | 允许研究助手读取你的日历吗？ |
| approve.once | Allow once | 允许一次 |
| approve.deny | Deny | 拒绝 |
| approve.high | Needs your OK. This can't be undone. | 需要你确认。此操作无法撤销。 |
| approve.hold | Hold to allow | 按住以允许 |
| waiting.line | {n} waiting on you | {n} 件事等你处理 |
| waiting.more | {n} more waiting | 还有 {n} 件等待 |
| settings.done | Done. Answers now stay on this phone. | 好了。回答现在只在本机处理。 |
| perm.mic | May I use the microphone? | 可以使用麦克风吗？ |
| perm.micSub | To hear you. Audio stays on this phone. | 用来听你说话。音频只留在本机。 |
| perm.denied | No problem. You can type instead. | 没关系，你可以改用打字。 |
| perm.open | Open Settings | 打开设置 |
| err.photo | I couldn't save that photo. | 这张照片没能保存。 |
| offline.caption | Offline. I'm still keeping everything. | 已离线。我仍会记下一切。 |
| deleted | Deleted. Undo | 已删除。撤销 |
| find.ph | What are you looking for? | 想找什么？ |
| find.any | Any time | 不限时间 |
| find.askInstead | Ask Hi instead | 改为问 Hi |
| back.now | Back to now | 回到现在 |
| back.answer | Back to answer | 回到回答 |
| strip.note | Note | 便笺 |
| strip.find | Find | 查找 |
| strip.waiting | Waiting | 待办 |
| strip.agents | Agents | 助手 |
| strip.library | Library | 资料库 |
| strip.settings | Settings | 设置 |
| lens | Showing {type}. Clear | 仅显示{type}。清除 |
| trust.t0 | Ask me every time. | 每次都问我。 |
| trust.t1 | Ask me before anything that changes something. | 会改动东西的操作才问我。 |
| trust.t2 | Ask me only when it's risky. | 有风险时才问我。 |
| trust.t3 | Don't ask. I trust it. | 不用问，我信任它。 |
| lang.ui | Language | 语言 |
| lang.speech | Voice language | 语音识别语言 |
| week.digest | Week of {date}. {titles}. | {date} 这一周：{titles}。 |

---

## 12. Reuse map

**Stays as-is (engine):** `Packages/HiKit/Sources/HiCore/Stream/*` (Vault v2, Projection, NoteStore, StreamEntry, FixtureData), capture engines (VoiceRecorder aside from live changes, ShowAndTell, ScreenshotIngestor, share extension, Intents, PermissionCoordinator), `CommandHub`, `ANetClient`, privacy and Ask pipeline, `SettingsLedger`, `HiSettings`, `Keychain`, `LiveActivityBridge`, tokens, fonts, Motion, Icons, `Sh*` components, `HiHoldToConfirm` behaviour, `HiLevelMeter` data source.

**Small additive engine work:** `Projection` options (no clustering/folding in the main view, weekly digest rows, tier computed per entry); language + speech-locale settings; live-transcript wiring in VoiceRecorder (AVAudioEngine tap + SpeechTranscriber volatile results); central `L10n` language bundle (doc 03); `NoteViewModel` split into session and view state.

**Replaced:** `NoteScreen`, `NoteRows`, `NoteSlips`, `NoteCovers.CalendarDropdown`, `HiComposer`, `HiNoteHeader`, `HiMarginRow`, `HiMarginNote`, `HiSlip`, `HiCluster`, `HiDayBreak`, `HiStamp`, `HiPendingTray`, `HiSwipeRow`, `NoteTokens`, `NoteTypography`, `Index/*` (becomes strip tabs; `IndexData` aggregation reused), restyled `Command/*Slip` views and `OnboardingSlips`.

**New (suggested):** `HiDesign/Poster/{HiPosterType, HiAgeTier, HiWordReveal, HiWaveLine, HiTextAction, HiHairline, HiLivePanel}`; `App/Sources/Page/{PageScreen, PagePager, NowLine, TurnView, CaptureViews, Dock, Strip, FindTab, WaitingTab, AgentsTab, LibraryTab, SettingsTab}`; `SlipContentProvider` returns semantic content, not chrome. Extensions that use `HiSlip` chrome (`ShareSlip`, `HiLiveActivities`) get a compat layer until restyled.

---

## 13. Risks and device tests

| Risk | Test on iPhone 13 Pro Max |
|---|---|
| Scale recession is cute but hurts scanning old items | Give 10 people 20 recall tasks; measure time-to-find vs v2; check that R3 and R4 stay readable outdoors |
| Bottom-anchored list with big variable heights jumps on load | 5000-row fixture, cold start, jump-to-date, scrub; assert no visible shift after first frame; Instruments Hitches < 5 ms/s |
| Word reveal slows reading | Time-to-comprehend test with reveal on and off; tap-to-skip always available; hard cap 900ms |
| Chinese headline at 34pt gives only 11 chars per line | Render 30 real Chinese answers mixed with English terms; check wrapping and the 30-char budget |
| Live transcript flicker and battery | 10-minute recording; tone logic never shrinks text; refresh capped at 8 Hz; background and lock-screen behaviour; thermal state |
| Mixed zh/en vocabulary ("KV Cache", "Agent") | Run the corpus with and without `contextualStrings` and report word error rate |
| Strip is invisible, so undiscoverable | First-run hint at the 3rd open: strip button tooltip once; 5 user test: how many find Settings without help |
| Pager vs mic vs keyboard conflicts | Scripted gesture suite (swipe over images, text, mic; mid-recording drag; with keyboard up) |
| Dropping row swipe loses fast delete | Check that long-press delete takes < 1 s; compare taps-to-delete with v2 |
| Greeting nags or feels fake | Ghost line only after 2 h away, never stored; diary test over 2 weeks; kill if more than 20% of users find it annoying |
| `PasteButton` style limits | Prototype text-only styling; fall back to the system look if needed |
| Waiting items missed | Kill the app with 3 pending approvals, relaunch from notification and from icon; verify the waiting line and red dot on every path |
| Dynamic Type AX | Walk every state at AX3 and AX5 in English and Chinese; no clipped headline, no horizontal scroll |
| Language switch live | Switch EN/zh with the page open; every string and date updates without relaunch; extensions follow the App Group value |
| Performance of blur reveals | Animate only new items; Instruments Core Animation on a stream of 30 streamed tokens/s |
