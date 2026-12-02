# ANet Hi UX v3 — Concept A: "Conversation-first (Pi-faithful)"

Date: 2026-12-02. Status: concept, nothing implemented. Evidence note: the pi.ai study (01) is thin and mostly INFERRED. Where this concept leans on a Pi behaviour, it is marked (Pi-inferred) and is a design choice, not a claim about Pi.

Target device: iPhone 13 Pro Max, 428 x 926 pt, notch (top safe area 47 pt, no Dynamic Island), home indicator (bottom safe area 34 pt).

---

## 1. Core idea and principles

**Core idea.** Hi is one continuous conversation on one quiet page. Hi speaks first, in very large type; you answer in a smaller, quieter voice; every capture, answer, task and approval is something Hi says back, in a sentence, with at most a thin typographic attachment under it. There are no cards, no rails, no headers: the page is the note, and a single swipe to the left reveals a narrow strip with a few tabs and the settings icon.

**Principles (each is testable).**

1. **Hi is the big voice.** The latest Hi turn is >= 32 pt and occupies >= 40% of the screen height on a typical home. Test: screenshot a typical state, measure.
2. **Two voices, told apart by scale and ink, not by boxes or mono.** Hi = 32 pt ink. You = 22 pt secondary ink, indented. Test: cover the labels in a screenshot; a stranger can still tell who speaks.
3. **The page has no chrome at rest.** At rest there is no bar, no tab bar, no chip row, no button except the composer and a 3 pt edge handle. Test: count tappable elements on first run: <= 3 (composer field, mic, edge handle).
4. **Saving is acknowledged by a sentence, not a stamp.** Every capture gets a one-line Hi acknowledgement within 300 ms of Save, and the data is persisted before the acknowledgement appears. Test: kill the app 100 ms after the acknowledgement; the item exists.
5. **History calms down.** Older turns lose size and ink with age, so the eye always lands on "now". Test: the same sentence at turn 1 (latest) and turn 8 differs in size by >= 25% and in ink by >= 35%.
6. **One horizontal gesture, owned by the page.** Swipe-left anywhere on the page reveals the strip; there are no row swipes. Test: 200 scripted diagonal drags on text, none triggers two actions.
7. **Nothing waiting is ever hidden.** Anything that needs the owner (approval, clarification) is always reachable within one tap from any scroll position, and a high-risk approval is Hi's first sentence on every launch until answered. Test: leave 2 approvals pending, scroll to month-old history, the waiting line is still on screen.
8. **Truthful by construction.** Before pairing, a task draft reads "Saved. It will go out once Hi is paired." and never uses "sent". Test: unpaired build, grep the rendered strings for "sent" on task turns.
9. **Restraint is the luxury.** Grandness comes from scale, whitespace (>= 24 pt side margins, >= 32 pt between turns), and slow, calm motion. Colours: ink and paper only; brand red only for logo, recording dot, unread dot.

---

## 2. Home screen

### 2.1 Layout (iPhone 13 Pro Max, points)

```
y=0    +--------------------------------------------+  428 wide
       | status bar / notch                    47   |
y=47   |  [smile 20]                       (handle)|  top strip 44 high: logo only on first run and when scrolled
y=91   |                                            |
       |   Hi turns, newest at bottom of the column |  text column x=24..404 (380 wide)
       |                                            |
y=~690 |                                            |
       |  ........ fade mask 48 high ..............|
y=~742 |  Composer zone: 112 high (see section 4)   |
y=892  |  home indicator safe area           34     |
y=926  +--------------------------------------------+
```

- **Side margins** 24 pt. Text column 380 pt wide. Right edge handle: a 3 x 36 pt rounded bar of 30% ink at x=419, vertically centred on the text area; it carries the unread dot (red 6 pt) when something is waiting. It is a 44 x 88 pt invisible hit area for non-gesture users (tap = open strip).
- **Top strip** 44 pt: the smile logo, 20 pt, brand red, left aligned at x=24, y=57. It is hidden after the first scroll and returns on scroll-to-top or when a pull-down overscroll happens. Tap = scroll to latest; no long-press (Archive is gone, it is in the strip).
- **Scroll model**: a single vertical `ScrollView`, content anchored to the bottom (`defaultScrollAnchor(.bottom)`), newest turn lowest. The content has 32 pt top inset below the logo and the composer zone is a `safeAreaInset(.bottom)`. A 48 pt gradient mask (paper to clear) at the top of the scroll area softens the cut at the top edge, and a 24 pt one above the composer.
- **Turn spacing**: 32 pt between turns of different speakers, 20 pt within a turn (acknowledgement + attachment), 56 pt before a day marker and 28 pt after it.
- **Latest Hi turn is "the headline"**: when there are older turns above, the latest Hi turn is scaled up (see type scale), so the page has one hero sentence at all times.

### 2.2 Type scale (Geist unless noted; sizes in pt; all scale with Dynamic Type via `relativeTo`)

| Role | Size / leading | Weight | Tracking | Ink | Notes |
|---|---|---|---|---|---|
| `display` (first-run hero, empty page) | 44 / 48 | 500 | -1.1 (-2.5%) | ink 100% | 3 lines max. relativeTo `.largeTitle`, cap `.accessibility1` |
| `hi` (latest Hi turn) | 34 / 40 | 400 | -0.7 (-2%) | ink 100% | The headline. zh: 32 / 46 (zh needs >= 1.4 leading), tracking 0 |
| `hiPast` (Hi turn age 2..4) | 28 / 34 | 400 | -0.5 | ink 72% | zh: 27 / 40 |
| `hiOld` (Hi turn age >= 5) | 22 / 28 | 400 | -0.3 | ink 52% | zh: 21 / 32 |
| `you` (your turn, latest two) | 22 / 30 | 400 | -0.2 | ink 62%, 40 pt leading indent | zh: 21 / 32 |
| `youOld` | 18 / 25 | 400 | 0 | ink 46% | |
| `live` (your words while recording) | 30 / 38 | 400 | -0.5 | tail 38% / firm 70% / confirmed 100% | The one time your voice is big |
| `ask` answer (Hi answering a question) | 28 / 36 | 400 | -0.4 | ink 100% (latest), then ages like `hi` | Long answers cap at 10 lines then "More" |
| `caption` | 13 / 18 | 400 | +0.1 | ink 55% | Privacy line, "3 memories", times. Geist, not mono |
| `cite` | 13 / 18 | 500 | +0.1 | ink 100% underlined 1 pt, offset 3 | `[1]` style as superscript-like small numerals |
| `action` (inline text action: "Allow", "Not now") | 20 / 26 | 500 | -0.1 | ink 100%, underline 1.5 pt, offset 4 | Text link, not a button. Min hit 44 pt high via padding |
| `day` (day marker) | 13 / 16 | 500 Geist Mono | +0.8, caps off | ink 40% | e.g. `Tue 2 Dec`. Mono is only for tiny technical details |
| `mono` (durations, ids, paths) | 12 / 16 | 400 Geist Mono | +0.2 | ink 55% | `0:42`, `T1`, file names |
| `composer` (what you type) | 22 / 28 | 400 | -0.2 | ink 100% | placeholder ink 38% |

Rules: age is counted in Hi turns from the bottom. Sizes step down at age boundaries with a 280 ms ease so scrolling never makes text jump (applies when a new turn arrives, not while scrolling; while scrolling, size follows distance from the bottom anchor of the viewport, see 8.9). Maximum measure: ~22-26 Latin characters per line at 34 pt on 380 pt; this produces the "poster" rhythm. Balance wrapping with `text-wrap: balance`-like manual line-break hints is not available in SwiftUI, so use `.multilineTextAlignment(.leading)` and `lineLimit(nil)` and avoid orphans by `fixedSize(horizontal:false, vertical:true)`. Chinese: use `PingFang SC` fallback via the Geist cascade, weight 400, no italic.

Dark mode ink: `ink` = Color.sh.foreground (near white, 96%); ages dim by opacity over the dark paper. Never pure white at 34 pt (halation): cap at 94%.

### 2.3 What Hi says first

Hi's first line is chosen once per cold open (and again if the app was in background > 30 min). It is always one sentence, <= 9 words for the hero, with no chips below it. If anything is waiting, the waiting line wins (rule in principle 7).

Priority order: (1) high-risk approval waiting, (2) other approval or clarification waiting, (3) pairing/permission one-time priming, (4) first-run, (5) returning greeting.

**First run (never has an entry):**
- Screen 1 (`display`, 44 pt): "Hi. I keep what you tell me." After 1.4 s, a second line fades in (caption 13, 55%): "Everything stays on this phone."
- After the first entry: "Got it. Say anything else, or leave it here." (never repeats).

**Returning, no pending (variants; choose by time of day, rotate, never repeat the previous one):**

| When | Variants |
|---|---|
| 05:00-11:59 | "Good morning." / "Morning. What's first?" / "Morning. Anything from last night?" |
| 12:00-17:59 | "Afternoon." / "What's on your mind?" / "Anything to keep?" |
| 18:00-22:59 | "Evening." / "How did today go?" / "Anything to put down before tonight?" |
| 23:00-04:59 | "Still up." / "Put it down here. I'll keep it." |

**State-based (override the table):**
- Some saved today: "You've kept 6 things today." (count from stream).
- Something unseen from the network: "Two things came back while you were away." (tap = scroll to it).
- Waiting approval (low): "One thing needs a yes from you." with action `Review` directly under it.
- Waiting approval (high): "Hi needs your decision before it deletes anything." + `Review`. Appears as the hero until answered.
- Offline: "No connection. I'm still keeping everything." (caption, not hero; hero is the normal greeting).
- Unpaired with queued tasks: "Two tasks are saved. They go out once Hi is paired." + `Pair now`.

If the user addresses nothing for 90 s, Hi does not speak again (low intrusion). Hi never greets twice in one foreground session.

### 2.4 After one day and after six months

**After 1 day (14 entries).** The thread is one short continuous page. Day marker `Tue 2 Dec` sits mid-page once, as 13 pt mono, 40% ink. Opening the app shows the greeting as the hero at the bottom, your last three turns above it in `hiPast` and `you` sizes, and a calm 120 pt of paper above that. Scroll up and you see the entire day at about 8-10 screens.

**After 6 months (~4000 entries).** The home thread contains today only plus a soft fold: yesterday and earlier are one tap/scroll away, but the page does not load them eagerly. Scrolling up past today's first turn hits an overscroll "gate": a line in caption: "Yesterday, 11 things. Keep going up, or ask." After 24 pt more drag the earlier day unfolds in `hiOld` / `youOld` sizes (calm, small). The engine window stays <= 400 rows / 90 days (NoteStore). Beyond that, history is reached via Memory tab (section 6). The hero never gets heavier with age: at 6 months the home looks as clean as day 1, which is the point.

---

## 3. The conversation model

General grammar: a **turn** is a block of text with an optional **attachment line** (<= 1 line of caption + a thumb or waveform only when it earns it). **No containers** except two justified ones: (a) a hairline-bordered 12 pt radius frame around a screenshot/photo thumbnail (an image needs an edge on paper; 1 pt, 14% ink); (b) the high-risk approval "hold" control (a 56 pt circle ring, because it needs a visible progress target). Everything else is text, spacing and ink.

| Item | You (22 pt) | Hi says (big) | Small | Collapses |
|---|---|---|---|---|
| **Typed text** | your words verbatim, `you` | "Kept." for plain text; no reply for follow-up lines within 60 s (Hi stays quiet during flow) | caption time on long-press | > 8 lines: collapse to 6 + "More" |
| **Voice** | final transcript as `you` | "Kept your voice note. 0:42." Title suggestion appended when ready: "Titled it 'Quote follow-up'." | waveform 1 pt line + `0:42` mono + play text action | transcript > 6 lines: 4 lines + "More" |
| **Screenshot** | thumb in frame, 140 x 140 max | "Kept the screenshot." If OCR found text: "It says 'Invoice 4412, due Friday'." (Hi quoting, `hi` size) | caption: source app / time | many screenshots in 60 s merge into one line: "Kept 4 screenshots. 2 were duplicates." |
| **Show & Tell** | up to 3 keyframes in a row of frames, 96 pt | "Watched 1:12 and listened. Here's what I caught." then 2-3 bullet sentences in `hiPast` | caption: duration, "Transcript" action | transcript hidden behind "Transcript" |
| **Photo** | thumb in frame | "Kept the photo." + optional Hi observation | caption | same as screenshot |
| **Link / share sheet** | the host + title in `you`, one line | "Saved the link from stratechery.com." + 1 sentence summary when fetched (only if enabled) | caption: url host in mono | summary > 3 lines collapsed |
| **Paste** | first 3 lines of pasted text, `you` | "Kept what you pasted. 1,240 characters." | caption count | always collapsed to 3 lines + "More" |
| **Ask** | your question in `you` | the answer at `ask` size, citations as `[1]` inline | caption privacy line, source list | answer > 10 lines -> "More"; sources are listed only on tap |
| **Task draft** | your instruction in `you` | "I can hand this to your research agent. Send it?" + actions `Send` `Edit` | caption: "Agent: Research. Trust: Ask each time." | none |
| **Task progress** | none | "Working on it. Step 2 of 4: reading the papers." updates in place, hero only while it is the latest turn | caption steps | steps beyond current fold into "Steps" |
| **Approval low** | none | "Research wants to open 3 links. OK?" + `Allow` `Not now` + caption `Once` | `Allow always` in long-press / under "More" | resolves into "Allowed." in `hiOld` |
| **Approval high** | none | "Research wants to delete 14 files in Drafts." + risk sentence + hold ring "Hold to allow" | caption: exact scope | resolves; ring only during pending |
| **Settings change** | "Turn off cloud answers" | "Done. Cloud answers are off." + `Undo` for 8 s | caption | none |
| **Permission priming** | none | "To hear you, I need the microphone." + `Allow` `Not now` (never asked cold) | caption: "Audio stays on this phone." | resolved: one line "Microphone: on." |
| **Error / offline** | none | "Couldn't reach DeepSeek. Your question is saved; I'll answer when I'm back." + `Try now` | caption: error code in mono only on tap | collapses into "Waiting" line |

### 3.1 Details per item

**User text.** `you` role, 40 pt leading indent so it reads as an aside to Hi's column. Text selection: long-press (system) works on `you` and `hi` text; the long-press menu is the single place for Copy / Pin / Share / Delete / Info. Deleting shows "Deleted. Undo" as a Hi line for 5 s (`caption` + `action`).

**Ask answers.** The question appears as `you`. Hi's answer streams in `ask` role, with a word-by-word reveal (8.1). Citations: `[1]` `[2]` inline, 13 pt, tap opens a bottom sheet (system `sheet`, detent .medium) with the source memory as large text and a "Show in thread" action. Privacy line, caption 13, directly under the answer, one line, ink 55%: "Used 2 memories. Sent to DeepSeek with 2 details hidden." Tap on it expands (inline, 20 pt more) to list what was hidden by category (never the values): "Hidden: a phone number, an email." Wording rule: it names who saw what, always, never "securely".

**Voice with LIVE transcript.** While recording the page enters *listening mode* (4.3): Hi's voice shrinks to a caption "Listening." and *your* words appear at `live` size, filling the page as you speak, in three tones (confirmed / firm / tail). On stop, the words settle into `you` size over 320 ms and Hi's acknowledgement appears below. If the transcriber fails, the page shows a calm line "Recording. I'll write it up when you stop." and the level line continues.

**Screenshots, photos.** The framed thumb is left-aligned at the column edge, max 180 x 180 pt, 12 pt radius, 1 pt border. Tap opens the E2 viewer (existing). Screenshot burst merging: >= 3 within 60 s become "Kept 4 screenshots." with a horizontal-free arrangement: 2 x 2 grid of 84 pt thumbs. No horizontal scrolling anywhere on the page (principle 6).

**Task drafts and progress.** Written as plain Hi sentences, with the agent and trust level in `caption`. Unpaired: "Saved. It goes out once Hi is paired." and a `Pair now` action; the truthful state is never styled as sent. Progress lines update in place with a crossfade (180 ms) and when finished become "Done: <result title>." with an inline result paragraph in `hiPast`, "Open result" action.

**Approvals.** Low risk: two text actions on one line, `Allow` (ink, underlined) and `Not now` (55% ink). A third action, `Allow always`, lives in the long-press menu to avoid accidental persistence. High risk: Hi writes the consequence as a sentence ("This permanently deletes 14 files."), caption lists scope, and a 56 pt ring "Hold to allow" with 0.6 s fill replaces the text actions; `Deny` stays as a text action. VoiceOver exposes both without the hold (custom action requires a second confirm).

**Permission priming** is conversational and never cold: Hi explains in one sentence, then asks. Denial is respected silently ("No problem. I'll ask again when you try voice.").

**Errors** are a Hi sentence, what is saved, and one action. Never a red banner. No red anywhere except as in principle 9.

### 3.2 Day markers
`Tue 2 Dec` in `day` role (mono 13, 40% ink), left aligned, 56 pt above / 28 pt below. No rules, no dashes, no counts, no sticky behaviour. Today shows `Today` after midnight rolls. Tapping a day marker opens the Memory tab at that day.

### 3.3 Time
No time column. Time shows only: (a) as caption on long-press in the context menu header, (b) in the Memory tab, (c) under voice/screenshot as part of caption if the item is older than today.

### 3.4 Unread
A new Hi turn that arrived while you were away carries a 6 pt red dot at the left of its first line (x=8, vertically on the first baseline). It disappears after the turn has been on screen 1 s. The edge handle shows a red dot if any unread turn is off-screen.

---

## 4. Composer

### 4.1 Resting state (112 pt zone)
```
 y=742  [ fade ]
 y=770  Say something...                       (mic 52) 
        ------------------------------------------
 y=852  (+)                                     (home indicator)
```
- A single borderless line of placeholder `composer` 22 pt, ink 38%: "Say or write anything" (rotating hints after day 3: "Ask about last week", "Paste a link", "Tell me what to do"). 1 pt rule under it (14% ink) from x=24..404 at y=822.
- **Mic**: a 52 pt circle at right (x=352..404) inside the zone, ink fill (paper-coloured Lucide `mic` 22 pt). This is the only filled shape on the page. It is the hero action; Pi-inferred ("one large calm affordance").
- **Plus**: a 44 pt hit target at left below the rule; Lucide `plus` 22 pt, ink 55%. Tap opens the attach menu (4.4).
- No send button at rest. When text is non-empty the mic morphs to `arrow-up` (MorphIcon, 220 ms).

### 4.2 Typing
- Tap the field, keyboard rises (system curve), the composer zone follows (`safeAreaInset`); the thread scrolls so the latest turn stays visible, but turns above fade to 30% so the page reads as "you and Hi" (a focus mode: Pi-inferred, iA Writer-verified focus idea). Fields grow to 6 lines, then scroll internally.
- Return key: default is **Return = new line, send arrow = save**? Decision: Return saves (existing `hiEnterSaves` setting), Shift/long text can use the arrow. Keep existing setting; default stays save.
- Ask detection: if text ends with `?` or `？`, the arrow button gets a tiny caption under it "Ask" (13 pt); no chip. If text looks like a command (`NoteFormat.looksLikeCommand`), caption "Hand over". The primary action follows the guess; long-press on the arrow shows a menu: Keep / Ask Hi / Hand to an agent.
- Slash: typing `/` shows a vertical list in `you` size above the field (max 5 rows), replacing chips. These are the deterministic settings/permissions commands.

### 4.3 Hold-to-talk and tap-to-lock (mic)
- **Tap** mic: start recording, locked. **Hold >= 280 ms**: hold-to-talk, release saves. **Drag left > 80 pt**: cancel; **drag up > 60 pt**: lock. These semantics are unchanged from v2, but are communicated by motion instead of captions: the mic circle grows to 76 pt while held; drag left shows the circle leaving a ghost trail and the live text fading to 20% (cancel preview); drag up shows a lock glyph (Lucide `lock`) arriving above the mic.
- **Listening mode**: the page's turns above dim to 20% and the whole text area becomes the live transcript at `live` size, anchored at the bottom of the column. Above it, a caption "Listening." with the red recording dot (the only red). The level is shown as a single 2 pt line that breathes under the text (replaces the 28-bar meter; `HiLevelMeter` remains for widgets), amplitude mapped to 2..10 pt vertical displacement of a sine-ish path, 20 fps via `TimelineView`, outside the stream observation.
- **Language chip**: a quiet text action in caption at the end of the "Listening." line: `中 / EN` (speech language, independent of UI language; one-tap switch restarts the analyzer on the same audio per doc 03). It is the only control on screen during listening besides the stop button.
- **Stop**: the mic becomes a 52 pt square-ish stop (MorphIcon `square`), tap saves. On save the live text eases to `you` size (8.3) and Hi acknowledges.

### 4.4 Attach (`+`)
Tap `+`: a vertical list rises from the composer in `you` 22 pt text rows, no chips, no icons beyond a 18 pt Lucide at left: "Photo", "Screenshot", "Show & Tell", "Camera", "Paste", "Link". 56 pt rows, 5 rows visible. Dismiss by tapping outside or swiping down. The share sheet, widgets, back-tap and Control Center entry points are unchanged.

### 4.5 The moment of sending (motion, detailed in 8.2)
Your text lifts from the composer baseline, scales from 22 pt to the `you` slot (same size, so no scale), travels up ~ 56 pt into the thread with a 380 ms spring while the composer line clears (160 ms). A 60 ms later Hi's acknowledgement begins its reveal. Haptic: `.soft` impact at the lift. Save happens on the same frame as the lift (before the animation completes).

---

## 5. Swipe-left strip

### 5.1 Definition
- **Where**: anywhere on the note page, not just the edge. It is a horizontal paging layer: `ScrollView(.horizontal)` with two pages, [note page, strip], `scrollTargetBehavior(.viewAligned)`, `scrollIndicators(.hidden)`, `scrollBounceBehavior(.basedOnSize)`. The strip is 288 pt wide; the note page stays full width. When open, the note page has moved left 288 pt, leaving 140 pt of it visible at the left, dimmed to 40% ink and non-interactive (a tap on it closes the strip).
- **Threshold**: commit to open if the translation is >= 72 pt or the predicted end > 144 pt (velocity > ~450 pt/s). Otherwise return. Rubber band: past the fully-open position, resistance 0.35 (so drag 100 pt = 35 pt) up to a cap of 48 pt. Swiping right closes with the same rules mirrored; or tap the dimmed page; or tap the active tab.
- **Haptic**: `.light` impact when the 72 pt threshold is crossed (arming), `.soft` when settled open. No haptic on cancel.
- **Gesture arbitration**: the pager arbitrates vertical vs horizontal natively. A horizontal-first drag (> 8 pt in x, ratio |dx| > 1.4 |dy|) belongs to the pager; otherwise the vertical scroll wins. The keyboard resigns when the pager starts moving.
- **A visible alternative** exists for every user: the 3 pt edge handle (tap), a `Open menu` VoiceOver custom action, and a small settings-style Lucide `panel-right` icon in the top strip that appears for 2 s after launch and when scrolled to top? To keep the page clean, the visible fallback is the edge handle (hit area 44 x 88) and Voice Control "Show menu".

### 5.2 Conflicts and resolutions

| Conflict | Resolution |
|---|---|
| v2 row swipe (delete/pin) | **Dropped.** Delete, Pin, Copy, Share, Info live in the long-press menu. VoiceOver gets custom actions on turns. |
| Vertical scroll | Native paging arbitration; no custom DragGesture on the thread. |
| Text selection | Selection is enabled by long-press (system); the pager does not claim a drag that starts on a selection handle (handles are UIKit and take precedence). Verified on device item R3. |
| Mic hold/slide-left cancel | Pager scrolling is disabled (`scrollDisabled`) while the composer mode is recording or the mic is down; the 80 pt cancel travel is internal. |
| Keyboard | Opening the strip resigns first responder; composer stays on the note page. |
| System back swipe (left edge) | No NavigationStack; the strip is not an edge-only swipe, so no conflict. Right swipe from the left edge while open simply closes the strip. |
| Horizontal scrolling inside content | None on the page: no chip scrollers, no horizontal carousels. |
| Tabs that become full pages | They are pushed *inside the strip* as a stack (not a NavigationStack at the app level), see 5.4. |

### 5.3 Contents of the strip (288 pt wide, full height, paper background, hairline left border 1 pt 10% ink)

```
 x=0                                288
 +----------------------------------+  y=47
 |  Hi                      [gear]  |   `hi` role 28 pt? no: "Hi" 22 pt; gear = settings icon 44 pt hit
 |                                  |
 |  Memory            ......  (s)  |   tabs: 28 pt text rows, 64 pt tall hit rows
 |  Tasks             . 2 waiting  |
 |  Agents                          |
 |                                  |
 |                                  |
 |  Today 6 kept                    |   footer caption: 13 pt, ink 55%
 +----------------------------------+
```
- **Tabs** (text, `hiPast` 28 / 34, ink 100% for selected, 62% otherwise; no icons beside them; no underline): **Memory**, **Tasks**, **Agents**. Three is the limit (Pi-inferred: side menu is short).
- **Settings icon**: Lucide `settings` 22 pt in a 44 pt hit area at the top-right of the strip (x=232..276, y=55). This is the only icon in the strip, matching the owner's "a settings icon". It opens Settings as a page inside the strip.
- A subtle count appears next to a tab as caption: "2 waiting" on Tasks, with a red 6 pt dot if an approval is waiting.
- Footer: caption "6 kept today. 4,102 in memory." (tap = Memory).

### 5.4 What each tab opens
Tapping a tab slides a full-width page over the whole screen from the right (320 ms `Motion.smooth`), keeping the pager structure: the page has a top-left `chevron-left` Lucide icon (44 pt hit) and the swipe-right gesture to return to the strip; the title is `hi` 34 pt at the top (this is the tab's "hero" text, mirroring the home).
- **Memory**: a big search field in `composer` role at top ("Search your memory"), then below it a vertical list of days (see 6). Calendar is a month grid in a lower sheet, not a dropdown. Filter by type is an inline sentence ("Show: Everything"), tapping cycles a vertical list (Voice, Screenshots, Links, Tasks, Asks, Pinned).
- **Tasks**: "Waiting for you" section first (approvals + clarifications), then "In progress", then "Done", all as Hi-style sentences, with trust level text. See 7.
- **Agents**: a list of agents on the network (name in 28 pt, trust level and status caption), tap = agent page with its trust level controls (7.3), recent runs, and pairing state. Unpaired state: "Hi isn't paired yet." + `Pair`.
- **Settings** (gear): a short sentence-based settings page, not a grouped list. Each setting is one row of 20 pt text with the value at right in ink 55%: Language (English / 简体中文), Speech language (Auto / 中文 / English), Cloud answers, Model, Privacy, Permissions, Faster entries, Recently deleted, Backup, About. Each toggle is a text value that cycles on tap with a 220 ms crossfade (no iOS switch, which would be a container). Changes still leave a one-line Hi note in the thread: "Cloud answers are off." with Undo.

### 5.5 Closing
Swipe right, tap the dimmed page, tap the active tab in the strip root, or press the system home gesture (nothing special). Opening a tab and then swiping right goes tab -> strip -> note in two steps. State of the note page (scroll position, composer draft) is preserved while the strip is open.

---

## 6. Recall

No traditional navigation; recall is conversation plus the Memory tab.

1. **Ask is the primary recall.** Typing a question and sending asks Hi. Hi answers on the page with citations. "What did we decide about the quote last week?" resolves the date range through `NoteFormat.parseRange` (keeps bilingual input).
2. **Pull-up gate for earlier days.** At the top of today, a pull of > 24 pt surfaces yesterday as calm `youOld`/`hiOld` text. Continuing upward is the endless note, but in small calm type: days are small `day` markers, text is 18-22 pt, 46-52% ink. Only a window (existing <= 400 rows) is held in memory.
3. **Memory tab search.** The field is large (`composer` 22 pt). Typing searches FTS live (<= 60 results). Results are sentences, one per memory, in `hiPast` 28 pt with the date as caption above: `Tue 25 Nov`. Tap a result: the app returns to the note page and scrolls to that turn (with a 1.2 s underline highlight, no yellow), preserving the "jump" used in v2 (`window(around:)`).
4. **Jump to a date.** The Memory tab has a quiet `Jump to date` text action that opens a native lower sheet with a month grid (graphical `DatePicker` style) tinted ink, with the day counts as dots under days (from `IndexData`). Choosing a day returns to the note page at that day marker.
5. **Reading old memories.** A tapped old turn expands in place when long-pressed: "Open" shows the memory in a reading page at `hi` size, with the full transcript, an "Ask about this" action, and the enrichment (title, rewrites with Revert).
6. **Scrolling back months.** Not by dragging for 4000 rows: a vertical scrubber appears at the right edge while scrolling fast (a 2 pt line with month labels `Nov`, `Oct` in `day` mono), draggable; it is the way to cross months. It disappears at rest.
7. **Ask scope.** When a question is time-scoped ("last week"), Hi says it in the answer: "From 24 to 30 Nov." in caption under the question; tapping it lets you widen or change.

---

## 7. Command

### 7.1 Where "who is waiting on me" lives
Three layers, so nothing is missed:
1. **Hero rule**: at launch or return from background, waiting approvals are Hi's first sentence (2.3).
2. **In-thread**: an approval is a Hi turn at the point it arrived, *and* a pinned "waiting line" above the composer whenever a waiting item is off-screen: `Waiting: 1 approval` at `caption` 13 pt in ink, right-chevron Lucide icon, 44 pt high, with a 6 pt red unread dot when unseen. Tap = scroll to the oldest waiting item and flash its underline. It is a line, not a tray; it disappears when nothing is waiting.
3. **Strip**: the edge handle's red dot, the Tasks tab "N waiting", and the Tasks page's first section "Waiting for you". Plus Live Activity / push for approvals (existing).

A high-risk approval cannot be dismissed by scrolling: the pinned line escalates to `hiPast` text ("Needs your decision: delete 14 files.").

### 7.2 Resolving
Approvals are resolved in place with text actions (low) or the hold ring (high). On resolution the turn rewrites in place to a one-sentence outcome ("Allowed once.") and ages normally. Unanswered approvals never expire silently; after the agent's own timeout Hi writes "That approval timed out. Research stopped." (truthful).

### 7.3 Trust levels (T0-T3)
Lives on the agent page (Agents tab) and as a one-line caption in task drafts ("Trust: Ask each time"). UI: a vertical list of four sentences, one selected (ink 100% with a Lucide `check` 18 pt at right), others at 55%:

- T0 "Ask me every time." (default)
- T1 "Read freely. Ask before writing."
- T2 "Do routine things. Ask for risky ones."
- T3 "Do anything, and tell me after."

T3 requires hold-to-confirm and a confirmation sentence: "Research will act without asking. You can undo this any time." Below the list: caption "Recent: allowed 6, denied 1." No sliders, no coloured chips.

---

## 8. Motion

Style: transitions.dev tokens (`Motion.smooth`, `Motion.smoothOut`, `blurFade`). All durations below are defaults; every item has a Reduce Motion fallback (opacity only, <= 120 ms, no translation/blur/scale; no autoplay reveals).

| # | Name | What | Duration / curve | Reduce Motion |
|---|---|---|---|---|
| 1 | **Word reveal** | Hi's turn appears word by word; each word fades from 0 to 100% with 4 pt upward travel and a 4 pt blur to 0 | 36 ms stagger per word, each word 220 ms ease-out (0.2, 0.8, 0.2, 1); capped at 1.4 s total (longer answers stagger faster, and streamed text reveals as chunks arrive) | Whole turn crossfade 120 ms |
| 2 | **Send lift** | Your text lifts from the composer into the thread | 380 ms spring (response 0.38, damping 0.86); composer clears in 160 ms ease-in; haptic soft | Crossfade 120 ms, no travel |
| 3 | **Capture landing** | A screenshot thumb, voice line or link settles on the page: scale 0.96 -> 1, blur 6 -> 0, opacity 0 -> 1 | 320 ms `Motion.smoothOut`; Hi's acknowledgement starts 120 ms later | Opacity 120 ms |
| 4 | **Age shift** | When a new Hi turn arrives, the previous hero shrinks (34 -> 28 pt) and dims | 420 ms `Motion.smooth`, text scale via `scaleEffect` anchored top-left (not font change, avoids reflow jitter), swapped for the real font at end | Instant swap |
| 5 | **Listening bloom** | Entering recording mode: older turns dim to 20%, composer mic grows to 76 pt, the live-text zone opens | 280 ms ease-out; mic spring 0.3; red dot `PulseDot` 1.6 s loop | Dim only, 120 ms, dot static |
| 6 | **Live word settle** | Volatile words crossfade from 38% to 100% ink as they confirm; the tail never reflows backwards (text never shrinks) | 140 ms linear per word, throttled to 8 Hz | No crossfade between tones |
| 7 | **Peel (strip open)** | Page slides left 288 pt following the finger 1:1, dims to 40%, 2 pt of parallax on text (text moves 8% more than the page) | Interactive; release spring (response 0.34, damping 0.9); velocity carries over | Slide with no parallax, 160 ms |
| 8 | **Turn fade by distance** | While scrolling, turns above the viewport middle drift to smaller ink: opacity from 100% to 52% across 0..480 pt from the bottom anchor, via `scrollTransition` | Continuous, no timing | Fixed ink by age, no continuous change |
| 9 | **Waiting line arrival** | The waiting line rises from the composer rule: 8 pt translate + fade | 260 ms `Motion.smoothOut`; red dot pops 0.6 -> 1 in 180 ms | Opacity 120 ms |
| 10 | **Approval resolve** | Actions fade to 0 while the sentence rewrites: old text blur-fades out 160 ms, new text reveals via item 1 compressed | 160 + 220 ms | Crossfade 120 ms |

Haptics: soft (send, settle), light (strip arm), rigid ticks every 0.2 s during hold-to-confirm, `.success` on a high-risk allow.

---

## 9. Dark mode, Dynamic Type, VoiceOver

**Dark mode.** Paper = `Color.sh.background` dark; ink = 94% white cap. Ages dim with opacity over the background, not by changing hue. The thumb frame border stays 1 pt at 18% ink in dark. Red only as in principle 9. All images are not dimmed. The fade masks use the background colour token, so they work in both modes.

**Dynamic Type.**
- All roles use `relativeTo` styles. Caps: `display` and `hi` cap at `.accessibility1` (so 34 pt max reaches ~ 60 pt); `hiPast`, `ask`, `you`, `composer` cap at `.accessibility3`; `caption`, `day`, `mono` cap at `.accessibility2`.
- At AX sizes: side margins stay 24 pt; aging is flattened (all turns at `hiPast` scale, ink difference only) because 3x sizes would make age shrinking illegible; longer words use `.minimumScaleFactor(0.85)` and `lineBreakStrategy` hyphenation off; Chinese is unaffected by hyphenation.
- At AX >= accessibility3 the composer zone becomes a full-width row: field above, mic below at 64 pt (stacked via `ViewThatFits`); the strip becomes full-width (96% of the screen) and tab text drops to 24 pt.
- Test strings: "Anthropomorphization-resistant", "KV Cache 命中率提升了 37%", "https://example.com/very/long/url".

**VoiceOver.**
- Each turn is one element: label = speaker + text ("Hi: Kept your voice note, forty-two seconds."). Attachments are children reachable by swiping into the turn ("Voice note, 42 seconds, play").
- The page has a rotor for "Turns", "Days", "Waiting".
- Custom actions on turns: Copy, Pin, Share, Delete, Info; "Open menu" on the page (reveals strip); "Review waiting" on the waiting line.
- Live transcript: announced with `.announcement` priority at confirmed-phrase boundaries only (not volatile), debounced to 2 s; a "Stop recording" action is the first focusable element in listening mode.
- Hold-to-confirm: accessibility alternative is a double-tap-and-confirm alert ("Allow deleting 14 files? Allow / Cancel") so that VoiceOver users are not required to hold.
- Reduce Motion, Reduce Transparency (masks use solid colours), Bold Text (weights step up one), Increase Contrast (ink floors raise from 52% to 66%).

---

## 10. ASCII wireframes (English copy, 428 pt wide, not to scale vertically)

### 10.1 First run
```
+------------------------------------------+
|  (notch)                                 |
|  [smile]                                 |
|                                          |
|                                          |
|                                          |
|   Hi.                                    |
|   I keep what                            |
|   you tell me.                           |   display 44 pt
|                                          |
|   Everything stays on this phone.        |   caption 13, 55%   (fades in at 1.4 s)
|                                          |
|                                          |
|                                          |
|  Say or write anything            (  o )|   mic 52 pt (the only filled shape)
|  ---------------------------------------|
|  +                                       |
+------------------------------------------+     handle at the right edge
```

### 10.2 Typical home (returning, evening, 4 turns)
```
+------------------------------------------+
|  [smile]                                 |
|  (fade)                                  |
|   Tue 2 Dec                              |   day, mono 13
|                                          |
|        Remind me to send Mia the quote   |   you 22 pt, indent 40, 62% ink
|                                          |
|   Saved. It goes out once                |   hiPast 28 pt, 72% ink
|   Hi is paired.                          |
|        [thumb screenshot]  Pricing page  |   framed thumb + caption
|                                          |
|   Kept the screenshot.                   |   hiPast
|                                          |
|   Evening.                               |   hi 34 pt, ink 100% (hero)
|   How did today go?                      |
|                                          |
|  Waiting: 1 approval  >                  |   waiting line (only if off-screen)
|  Say or write anything            (  o )|
|  ---------------------------------------|
|  +                                       |
+------------------------------------------+  | handle
```

### 10.3 Recording live (listening mode)
```
+------------------------------------------+
|  [smile dim]                             |
|   (older turns at 20% ink)               |
|                                          |
|   * Listening.                    中 / EN|   red dot, caption 13
|                                          |
|   Okay so the KV Cache hit rate          |   live 30 pt: confirmed 100%
|   went up after we moved the             |   firm 70%
|   agent to the new qu|                   |   tail 38%
|                                          |
|   ~~~~~~~~~~~~~~~~~~~~~~~~~~~            |   2 pt breathing level line
|   0:18                                   |   mono 12
|                                          |
|                                    ( [] )|   stop, 52 pt
+------------------------------------------+
```

### 10.4 Ask answer
```
+------------------------------------------+
|        What did we decide about the      |   you 22 pt
|        quote last week?                  |
|   From 24 to 30 Nov.                     |   caption, tappable scope
|                                          |
|   You agreed to hold the price at        |   ask 28 pt, streaming reveal
|   $4,800 if Mia signs by Friday [1].     |
|   Legal asked for the extra clause       |
|   on the 27th [2].                       |
|                                          |
|   Used 2 memories. Sent to DeepSeek      |   caption privacy line
|   with 2 details hidden.                 |
|   More from these memories               |   action 20 pt underlined
+------------------------------------------+
```

### 10.5 Approval waiting (high risk)
```
+------------------------------------------+
|   Research wants to delete               |   hi 34 pt (hero while pending)
|   14 files in Drafts.                    |
|                                          |
|   This can't be undone.                  |   hiPast
|   Folder: Drafts / Quotes (14 files)     |   caption
|                                          |
|                (  Hold  )                |   56 pt ring, 0.6 s fill
|              Hold to allow               |   caption
|              Deny                        |   action
|                                          |
|  Waiting: 1 approval  >                  |
|  Say or write anything            (  o )|
+------------------------------------------+
```

### 10.6 Swipe-left strip open
```
+--------------+---------------------------+
| (note, 140pt |  Hi                [gear]|
|  visible,    |                           |
|  dim 40%)    |  Memory                   |
|              |                           |
|  ...Evening. |  Tasks        . 1 waiting |
|  How did     |                           |
|  today go?   |  Agents                   |
|              |                           |
|              |                           |
|              |  6 kept today.            |
|              |  4,102 in memory.         |
+--------------+---------------------------+
   tap = close              288 wide
```

### 10.7 Search (Memory tab)
```
+------------------------------------------+
|  <                                       |
|  Memory                                  |   hi 34 pt
|                                          |
|  quote                          [x]      |   composer 22 pt, rule below
|  ----------------------------------------|
|  Tue 25 Nov                              |   caption
|  Mia wants the quote by Friday.          |   hiPast 28
|  Fri 21 Nov                              |
|  Draft quote, v2: $4,800.                |
|  Mon 17 Nov                              |
|  Pricing page screenshot                 |
|                                          |
|  Jump to date                            |   action
+------------------------------------------+
```

---

## 11. Copy deck (Hi's voice: warm, brief, confident, never cute, no emoji)

| Key | English | zh-Hans |
|---|---|---|
| first.hero | Hi. I keep what you tell me. | 你好。你说的，我都替你记着。 |
| first.sub | Everything stays on this phone. | 一切只保存在这部手机上。 |
| first.after | Got it. Say anything else, or leave it here. | 记下了。还有的话继续说，没有就放在这儿。 |
| greet.morning | Good morning. | 早上好。 |
| greet.morning2 | Morning. What's first? | 早。先做什么？ |
| greet.afternoon | Afternoon. | 下午好。 |
| greet.afternoon2 | What's on your mind? | 在想什么？ |
| greet.evening | Evening. | 晚上好。 |
| greet.evening2 | How did today go? | 今天怎么样？ |
| greet.late | Still up. | 还没睡。 |
| greet.late2 | Put it down here. I'll keep it. | 放在这儿，我替你留着。 |
| greet.count | You've kept %d things today. | 今天你已记下 %d 件事。 |
| greet.back | %d things came back while you were away. | 你不在时，有 %d 件事有了结果。 |
| waiting.low | One thing needs a yes from you. | 有一件事需要你点头。 |
| waiting.high | Hi needs your decision before it deletes anything. | 删除任何东西之前，需要你来决定。 |
| waiting.line | Waiting: %d approvals | 等你处理：%d 项审批 |
| offline | No connection. I'm still keeping everything. | 没有网络。我仍在为你记录。 |
| queued | Saved. It goes out once Hi is paired. | 已保存。配对完成后才会发出。 |
| action.pair | Pair now | 现在配对 |
| composer.ph | Say or write anything | 说点什么，或写下来 |
| composer.hint1 | Ask about last week | 问问上周的事 |
| composer.hint2 | Paste a link | 贴一个链接 |
| composer.hint3 | Tell me what to do | 告诉我要做什么 |
| composer.ask | Ask | 提问 |
| composer.hand | Hand over | 交给代理 |
| attach.photo | Photo | 照片 |
| attach.shot | Screenshot | 截图 |
| attach.tell | Show & Tell | 边演示边讲 |
| attach.camera | Camera | 相机 |
| attach.paste | Paste | 粘贴 |
| attach.link | Link | 链接 |
| kept.text | Kept. | 记下了。 |
| kept.voice | Kept your voice note. %@ | 语音已记下。%@ |
| kept.title | Titled it "%@". | 我把它命名为“%@”。 |
| kept.shot | Kept the screenshot. | 截图已记下。 |
| kept.shots | Kept %d screenshots. %d were duplicates. | 已记下 %d 张截图，其中 %d 张重复。 |
| shot.says | It says "%@". | 上面写着“%@”。 |
| kept.photo | Kept the photo. | 照片已记下。 |
| kept.link | Saved the link from %@. | 已保存来自 %@ 的链接。 |
| kept.paste | Kept what you pasted. %d characters. | 已记下你粘贴的内容，共 %d 个字符。 |
| tell.done | Watched %@ and listened. Here's what I caught. | 看了 %@ 并听了讲解。我捕捉到这些。 |
| listen | Listening. | 在听。 |
| listen.fail | Recording. I'll write it up when you stop. | 正在录音。停下后我来整理成文字。 |
| lang.switch | 中 / EN | 中 / EN |
| ask.scope | From %@ to %@. | 范围：%@ 至 %@。 |
| ask.privacy | Used %d memories. Sent to DeepSeek with %d details hidden. | 用了 %d 条记忆。已发送给 DeepSeek，其中 %d 项细节已隐藏。 |
| ask.privacy.local | Used %d memories. Answered on this phone. | 用了 %d 条记忆。在本机完成回答。 |
| ask.hidden | Hidden: %@. | 已隐藏：%@。 |
| ask.more | More from these memories | 查看这些记忆 |
| ask.err | Couldn't reach DeepSeek. Your question is saved; I'll answer when I'm back. | 连不上 DeepSeek。问题已保存，恢复后我会回答。 |
| ask.retry | Try now | 现在重试 |
| task.draft | I can hand this to %@. Send it? | 我可以把这件事交给 %@。要发出吗？ |
| task.send | Send | 发出 |
| task.edit | Edit | 修改 |
| task.progress | Working on it. Step %d of %d: %@. | 进行中。第 %d 步，共 %d 步：%@。 |
| task.done | Done: %@. | 完成：%@。 |
| task.open | Open result | 查看结果 |
| appr.low | %@ wants to %@. OK? | %@ 想要%@。可以吗？ |
| appr.allow | Allow | 允许 |
| appr.deny | Not now | 暂不 |
| appr.once | Once | 仅此一次 |
| appr.high | %@ wants to delete %d files in %@. | %@ 想删除 %@ 中的 %d 个文件。 |
| appr.irrev | This can't be undone. | 此操作无法撤销。 |
| appr.hold | Hold to allow | 按住以允许 |
| appr.timeout | That approval timed out. %@ stopped. | 该审批已超时。%@ 已停止。 |
| appr.allowed | Allowed once. | 已允许一次。 |
| appr.denied | Not allowed. | 未允许。 |
| settings.done | Done. %@ is %@. | 好了。%@ 已%@。 |
| settings.undo | Undo | 撤销 |
| perm.mic | To hear you, I need the microphone. | 要听到你说话，我需要使用麦克风。 |
| perm.mic.sub | Audio stays on this phone. | 音频只保存在这部手机上。 |
| perm.denied | No problem. I'll ask again when you try voice. | 没关系。下次你用语音时我再问。 |
| tab.memory | Memory | 记忆 |
| tab.tasks | Tasks | 任务 |
| tab.agents | Agents | 代理 |
| tab.settings | Settings | 设置 |
| strip.footer | %d kept today. %d in memory. | 今天记下 %d 条，共 %d 条记忆。 |
| memory.search | Search your memory | 搜索你的记忆 |
| memory.jump | Jump to date | 跳到某天 |
| gate.earlier | Yesterday, %d things. Keep going up, or ask. | 昨天有 %d 件事。继续上滑，或直接问我。 |
| trust.t0 | Ask me every time. | 每次都问我。 |
| trust.t1 | Read freely. Ask before writing. | 读取不用问，写入前先问。 |
| trust.t2 | Do routine things. Ask for risky ones. | 日常操作自行处理，有风险的先问。 |
| trust.t3 | Do anything, and tell me after. | 任何事都可以做，事后告诉我。 |
| trust.t3.warn | %@ will act without asking. You can undo this any time. | %@ 将不再询问就执行操作。你随时可以撤销这个设置。 |
| delete.done | Deleted. | 已删除。 |
| lang.setting | Language | 语言 |
| lang.en | English | English |
| lang.zh | 简体中文 | 简体中文 |
| speech.setting | Speech language | 语音识别语言 |
| speech.auto | Auto | 自动 |

---

## 12. Reuse map

### 12.1 Stays as-is (engine, no presentation)
- All `Packages/HiKit` (Vault v2, `Records`, `Projection`, `NoteStore`, `NoteStreaming`, `StreamEntry` models, Privacy engine, `HiBrain`, `CommandHub`, `ANetClient` variants, `Titler`, `Settings` data).
- Capture engines: `VoiceRecorder` (to be extended for the live tap, see doc 03), `ShowAndTell`, `ScreenshotIngestor`, share extension processing, `Intents/`, `PermissionCoordinator`, `LiveActivityBridge`.
- `SettingsLedger` + `OnboardingCommands` logic (slash commands and SETTING events), `FasterEntries` logic.
- Tokens, Motion, Icons, `Sh*` components, bundled Geist fonts; `HiLevelMeter(live:false)` for widgets; `HiHoldToConfirm` behaviour (restyled ring).
- `NoteViewModel` engine-facing parts (send, ask, mic gesture semantics, search, range, row actions); they move into a `NoteSession` as recommended in audit 3.2.

### 12.2 Replaced (presentation)
| Replace | With |
|---|---|
| `NoteScreen.swift` | `ConversationPage` (bottom-anchored thread) + `StripPager` (two-page horizontal pager) |
| `NoteRows.swift`, `NoteSlips.swift` | `Turn` views: `HiTurn`, `YouTurn`, `AttachmentLine`, `FramedThumb`, `InlineVoice`, `AskTurn`, `ApprovalTurn`, `TaskTurn` |
| `HiMarginRow`, `HiMarginNote`, `HiSlip`, `HiCluster`, `HiDayBreak`, `HiStamp`, `HiPendingTray`, `HiSwipeRow`, `HiNoteHeader` | `DayMarker`, `WaitingLine`, `UnreadDot` (re-used), `TextAction`; none of the boxes |
| `HiComposer.swift` | `ComposerZone` (rule + field + mic) + `LiveTranscriptView`; the mic gesture state machine is extracted to `MicGesture` |
| `NoteTypography.swift`, `NoteTokens.swift` | `ConversationTypography` (roles in 2.2), `ConversationTokens` (margins, spacing, ink ages) |
| `Index/*` | `StripView`, `MemoryTab` (reusing `IndexData` aggregation), `TasksTab`, `AgentsTab`, `SettingsPage` (sentence rows) |
| `Command/*Slip.swift`, `Onboarding/OnboardingSlips.swift` | Provider returns semantic content (text + actions); render as turns. `SlipRegistry` becomes chrome-agnostic |
| `NoteCovers.swift` | E1 / E2 / E3 kept (adapt); `CalendarDropdown` replaced by a native month sheet |
| `NoteGallery`, `StreamFixtures`, `DebugLaunch` | Re-pointed; add `-HiLang zh-Hans` |

Extensions: keep what widgets and share use; provide a thin `HiSlip` compatibility wrapper for widgets until they are redesigned.

New engine work: language mechanism (doc 03 B), live transcription (doc 03 A), Projection options (`showsTime`, fold and cluster toggles off for this layout), `DaySection.build` memoised in the view model.

---

## 13. Risks and how to test on device

| # | Risk | Why | Test on iPhone 13 Pro Max |
|---|---|---|---|
| R1 | Big type makes long answers tiring and the page scroll-heavy | 28 pt answers consume 10+ screens | Run 5 real Ask answers (80, 200, 400 words); measure screens; adjust the "More" cutoff (10 lines) and `ask` size (26 / 28) |
| R2 | Age-based shrinking feels unstable while scrolling | Size changes under the thumb | Prototype both: fixed-size-by-age vs. distance-based opacity only; choose the calmer one. Default plan uses opacity by distance and size by age only on new arrivals |
| R3 | Pager vs text selection, keyboard and vertical scroll conflicts | One horizontal gesture on a dense text page | 200 diagonal drags on 34 pt text, selection handle drags, mic holds; log double fires. Fallback: `UIPanGestureRecognizer` subclass |
| R4 | No row swipe: delete and pin are less discoverable | Long-press is hidden | Test with 5 users: find "delete" within 20 s. Fallback: a tiny `Delete` text action appears after a long-press selection |
| R5 | Live transcript flicker and mixed zh/en errors ("KVcash") | Volatile results rewrite | 20 recorded mixed sentences; log the volatile retraction rate; throttle 8 Hz; test `contextualStrings`; per doc 03 E1-E10 |
| R6 | Chinese at 32-34 pt looks heavy, leading wrong | CJK needs air | Render 30 mixed lines in zh; tune leading 1.4-1.5 and weight 400; compare to PingFang SC Light |
| R7 | The page without chrome hides state (pairing, offline, pending) | No header | Scenario test: unpaired, offline, pending approval; confirm each appears as a Hi sentence within the first screen. Waiting never missed (principle 7) in 10-person scroll-away test |
| R8 | Performance: large text rows and `scrollTransition` | Variable heights | 5000-entry fixture; Instruments (Hitches): <= 1% hitches; no `DaySection.build` in `body` |
| R9 | Hero rule at launch is annoying for a heavy user | Hi speaking every open | Rate-limit: one greeting per foreground session after 30 min away; setting "Quiet greeting" in Settings |
| R10 | English-first default conflicts with a Chinese system language | In-app language | Test with system language zh: UI English; switching to 简体中文 applies live; widgets and share follow system (documented) |
| R11 | Pi-inferred behaviours are wrong | The Pi study is thin | Owner supplies 6 Pi screenshots (first screen, mid-thread, listening, speaking, side menu, voice picker); adjust sections 2, 4.3, 5 |
| R12 | Dark mode halation of large text | White on black | Check at 34 pt on the device in a dark room at 3 brightness levels; floor ink at 94% |
| R13 | Truthfulness of "queued" copy | Core promise | Automated test: unpaired build must not render "sent" for tasks; manual with airplane mode |
| R14 | Battery and heat during live transcript with 20 fps level line | Continuous work | 10 min recording on device, record thermal state and battery drop; fall back to 10 fps on `.fair` thermal |
