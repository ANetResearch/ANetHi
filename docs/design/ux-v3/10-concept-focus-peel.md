# ANet Hi UX v3 — Concept A: "Focus + Peel"

Date: 2026-12-02. Angle: a conversation focused on NOW, with a hidden back.
Status: concept only. No code changed. Evidence labels: pi.ai specifics are INFERRED (see 01-pi-study.md). Motion numbers are proposals to be matched to `Motion.swift` tokens during build.

---

## 1. Core idea and principles

**Core idea.** Hi is one quiet sheet of paper on which only the current exchange is written large; everything older shrinks and recedes as you move on, so the home screen reads like someone speaking to you, not like a log. Everything that is not conversation (memory, agents, settings) lives on the back of that sheet: a left swipe peels the sheet back a little and shows a narrow strip of four icons.

**Principles (each is testable).**

1. **One big voice at a time.** In any screenshot of Now, at most one exchange is set above 22pt. Test: screenshot audit across 20 fixture states.
2. **Zero chrome at rest.** Resting Now contains only: the smile logo, one 44pt peel button, the conversation, the dock. No bars, chips, borders, cards, dashed rules or rails. Test: count of bordered/filled containers in the viewport is 0 (the dock mic circle excepted).
3. **Text is the container.** A container is allowed only when it carries a touch target that text cannot (hold bar, transient menu, image). The full list is in section 3.8, and it has 4 entries.
4. **The back is one gesture from anywhere.** From Now, any tab is reachable in 2 actions (peel, tap). Test: scripted tap counts.
5. **Nothing waiting is invisible.** A pending approval is visible on Now in one glance in every state except full-screen recording, and the waiting line cannot be dismissed while anything is pending. Test: fixture with 1 high-risk approval across all states.
6. **Saves before it speaks.** Every capture gives visible feedback in under 50ms; Hi's reply may come later. Never show "sent" before pairing.
7. **English-first, Chinese-safe.** Every screen is designed in English and must not break when the same strings run in zh-Hans (line height, wrapping, width). Test: the same fixtures rendered in both languages at default and AX2 sizes.

---

## 2. Home screen

### 2.1 Geometry (iPhone 13 Pro Max, 428 x 926 pt, notch top inset 47, bottom inset 34)

```
y   0 ─ 47    status bar / notch (system)
y  47 ─ 95    top zone 48pt: logo at x=28 (24pt, red), peel button at right (44x44, hit area x 372-416)
y  95 ─ 790   conversation field (695pt tall), side gutter 28pt, text width 372pt
y 790 ─ 892   dock (102pt: 12 top pad + 56 mic row + 34 safe) — no divider line
y 892 ─ 926   home indicator inset
```

- Conversation is bottom-anchored (`defaultScrollAnchor(.bottom)`), so the current exchange sits just above the dock with air above it. When the exchange is short the page is mostly white space, by design.
- A soft top mask (fade over y 95-150) lets old text dissolve instead of being clipped.
- Waiting line (section 7) occupies y 760-790 only while something is pending.
- Right-edge peel handle: a 4 x 28pt rounded bar at x=420, vertically centred at y=468, 25% ink. It is shown for the first 3 launches and after any long idle; then removed. The 44pt peel button (Lucide `panel-right`, 20pt) stays permanently as the visible and VoiceOver route.

### 2.2 Type scale (Geist unless stated)

Two voices: **Hi** is ink, regular weight, large. **You** is smaller, medium, and a step lighter in tone. Voice is told apart by size, weight and tone, never by mono versus sans, bubbles or alignment.

| Role | Size / leading | Weight | Tracking | Colour | Use |
|---|---|---|---|---|---|
| `hi.display` (Hi, current exchange, ≤ 90 chars) | 34 / 40 | 400 | -0.8 | foreground | Hi's current line |
| `hi.display2` (91-220 chars) | 28 / 34 | 400 | -0.5 | foreground | Medium answers |
| `hi.long` (> 220 chars) | 22 / 31 | 400 | -0.2 | foreground | Long answers; first sentence stays 28/34 |
| `you.now` | 22 / 28 | 500 | -0.3 | foreground 72% | Your current turn; also the composer text |
| `hi.past1` (previous exchange) | 22 / 30 | 400 | -0.2 | foreground 80% | Hi, one exchange back |
| `you.past1` | 17 / 24 | 500 | -0.1 | muted-foreground | You, one exchange back |
| `hi.past` (older) | 17 / 25 | 400 | 0 | foreground 70% | Hi, older |
| `you.past` | 15 / 22 | 500 | 0 | muted-foreground | You, older |
| `caption` | 13 / 18 | 400 | 0 | muted-foreground | Privacy line, citations text, transcript meta, status |
| `action` | 20 / 26 | 500 | -0.2 | foreground, underlined 1pt offset 3 | Inline text actions ("Allow once") |
| `micro` (Geist Mono) | 11 / 14 | 500 | +0.6, caps | muted-foreground | Day markers, times, LIVE, durations, IDs |
| `greeting` (first-run only) | 48 / 52 | 400 | -1.2 | foreground | "Hi." |
| `panel.title` | 28 / 34 | 400 | -0.5 | foreground | Tab page titles |
| `panel.row` | 20 / 26 | 400 | -0.2 | foreground | Settings and list rows |

Rules.
- Line length: 372pt wide gives about 22 characters at 34pt. A single Hi display line should be a sentence of at most 90 characters (about 4 lines). Hi's prompt for the UI voice caps `display` replies at 90 characters and writes longer content as `display2` or `hi.long`.
- Size ladder is chosen once per message from its length and fixed (no reflow while streaming: the final tier is chosen from the expected length when streaming begins and may step down once, never up).
- Focus transition between tiers is animated as a scale from the leading anchor plus cross-fade (section 8, M4), not by re-flowing the font live, so Dynamic Type and CJK wrapping stay cheap.
- zh-Hans: sizes minus 2pt (display 32/46, display2 26/38, you.now 20/30, past 16/24), tracking 0, leading about 1.45x, system PingFang SC as fallback glyph face (Geist has no CJK).
- Dynamic Type: section 9.

### 2.3 What Hi says first

The greeting is a derived "system line", not stored in the vault, so it never accumulates in history. It appears once per session (app open after more than 3 hours away) as the top of the current exchange. It disappears when you speak (it fades into the past tier and then drops out of the transcript on the next launch).

**First run** (two beats, 700ms apart; no chips, no tour):
1. `Hi.` (greeting, 48pt)
2. `I keep what you tell me, on this phone. Say something, or hold the mic.` (hi.display2, 28pt)

Permissions are never asked on first run. They are primed in context (3.12).

**Returning, by time of day** (rotate deterministically per day, never random per open):

| Window | Variants |
|---|---|
| 05:00-11:59 | "Good morning. What's on your mind?" / "Morning. Anything to put down before the day starts?" |
| 12:00-17:59 | "Hi again. What's next?" / "What are you working on?" |
| 18:00-22:59 | "Good evening. Anything to keep from today?" / "Evening. Want to put the day down?" |
| 23:00-04:59 | "It's late. I'll keep whatever you say." |

**By state** (these override the time-of-day line):

| State | Line |
|---|---|
| Something waiting (approvals) | "Two things are waiting on you." (the waiting line also shows) |
| Back after 3+ days | "Welcome back. It's been four days." |
| Offline | "You're offline. I'll keep everything here." |
| Not paired, queued tasks | "I'm holding 2 tasks until you pair an agent network." |
| Language just changed | "Switched to English." |

### 2.4 After one day and after six months

**After one day.** The page opens on the greeting, with today's exchanges above it shrinking into the past tier. A micro day marker `TODAY` precedes the first item of the day, and a time (`14:32`) precedes an exchange that follows a 30+ minute gap. It looks like a short, calm chat.

**After six months** (5,000+ entries, engine windowing unchanged at 400 rows / 90 days). The first screen is identical to day one: greeting plus the last one or two exchanges. History is the same single scroll upward, with micro day markers (`TUE 24 NOV`, `OCT 2026` after 30 days back) and a date scrubber on fast scroll (section 6). Nothing in the home screen grows with age. The weight of six months lives in the Memory tab (month ribbon, search, pins), not in the home screen. Optional, off by default: one quiet "From a year ago" line in Memory, never on Now.

---

## 3. The conversation model

### 3.1 Exchange

The unit is an **exchange**: your turn (typed text, voice, or capture) plus Hi's response, if any. The exchange at the bottom is NOW and is the only one in `display` tiers. Streaming, thinking and pending approvals all belong to NOW.

**Focus follows touch.** Tapping an older exchange enlarges it in place to its NOW tiers (M4 reversed, 280ms) and the real NOW dims to past tier until you tap away or scroll. This is how you read old things big without any navigation. Long-press gives the action menu (Copy, Pin, Info, Delete, Share), which replaces v2 row swipes.

### 3.2 Your text
`you.now` 22pt, medium, 72% ink, left-aligned, no bubble. Long text clamps at 6 lines with `More` in `caption`. After an exchange passes, it drops to `you.past`.

### 3.3 Hi replies
Big, plain, left-aligned. Short replies are `display`. Hi speaks only when it has something to say. A bare save is acknowledged with a one-word `display` line, "Saved." for 1.6s, which then drops into the past tier. That moment of generous type for something trivial is the "grand" feel and costs nothing in intrusion.

### 3.4 Ask answers
- Your question at `you.now`.
- The answer streams at the length-chosen tier (3.3 ladder).
- **Citations** are inline superscript numerals in Geist Mono 11, tappable, 44pt hit area via padding. Tap opens the memory in a bottom peek (a standard sheet, 40% detent) in `panel.row` type, with "Open in Memory".
- **Privacy line** under the answer in `caption`: `Used 2 memories · 2 details hidden · Answered by DeepSeek`. Tapping it opens "What was sent" (the redacted text and the restored mapping) in the same bottom peek. For on-device-only answers: `Used 3 memories · Stayed on this phone`.
- No "Ask more" control. The dock is the follow-up.

### 3.5 Captures

| Capture | Rendering |
|---|---|
| **Voice, while recording** | Takes over the focus field (section 4.3). The transcript is live at `display` size in three tones. |
| **Voice, after** | A `you.now` text: the transcript (clamped at 5 lines, `More`). Under it a `caption` line `0:42 · Play`, with the Lucide `play` icon inline (20pt, hit 44pt via padding). Playing is inline with a thin 2pt progress line below the caption, no sheet. Low-confidence words are not marked. |
| **Screenshot** | The image inline below a `you.now` line, 168pt wide, 12pt corner radius, no border (the image is the container). Hi adds one `hi.past1`-size line only when it learned something ("Looks like a quote from Anna."), otherwise the exchange ends with "Saved.". Tap opens E2. |
| **Show & Tell** | While recording: LIVE caption plus a plain line "Recording your screen. Talk me through it." After: a 2 x 2 grid of keyframes (80pt, 8pt gap, 10pt radius), then the narration as `you.now`, then Hi's summary as `display2` ("You showed me the quote template and said the totals row is wrong."). Tap a frame opens E2. |
| **Photo** | Image inline, 260pt wide, 14pt radius. |
| **Link / share** | No card. Domain in `micro`, title in 20/26 medium, one-line summary in `caption`. Whole block is a single tap target (opens link in the in-app browser). |
| **Paste** | Rendered as `you.now` text with `caption` "Pasted". Long pastes clamp at 6 lines. |
| **Files** | `caption` line with the Lucide `file` icon, name, size. Tap opens QuickLook. |

All capture exchanges end with Hi's one-word ack unless Hi has something better to say.

### 3.6 Task drafts
Hi, `display2`: "Here's the task. I'll hand it to Claude Code on mac-mini." Below it, `you.now`: the task text in the user's words, editable by tap. Below that, `caption`: `Claude Code · Ask before changes · Needs repo access`. Actions: `Send` and `Edit` as `action` text on one line. Before pairing, the primary action reads `Keep for later` and Hi's line becomes "I can't send this yet. I'll hold it until you pair an agent network." The stamp "Queued, not sent" is the caption `Queued · not sent`. Never "Sent" before pairing.

### 3.7 Task progress
One line that updates in place at `hi.past1` size (22/30) with an ink breathing dot (not red): `Working · step 2 of 4 · reading the repo`. It is not big, because the thing is in the background. On completion it becomes a `display2` line: "Done. Claude Code changed 3 files." with `action` "See what changed" (expands the steps as `caption` lines). Failure: "That didn't work. The repo was locked." with `action` "Try again". Progress also lives in the Agents tab.

### 3.8 Approvals
Handled in two layers (section 7). In the conversation they are Hi turns:

- **Low or medium risk:** `display2`: "Claude Code wants to push 3 commits to anet-ios." Below, `caption`: `Medium risk · expires in 10 min`. Below, one line: `Allow once` · `Deny`, both `action`. Long-press `Allow once` for `Always allow this`, as a context menu, never a split button.
- **High risk:** `display2`: "Claude Code wants to delete 14 files in ~/work/quote. This can't be undone." Caption `High risk · expires in 10 min`. Actions: a full-width **hold bar** (56pt tall, 12pt radius, ink fill, white label `Hold to allow`, fills left to right over 0.6s with a soft haptic ramp) and `Deny` as `action` beneath.

**Containers allowed in the whole design (4):** (1) the hold bar, (2) image and keyframe thumbnails, (3) the transient attach menu, (4) the dock mic circle. Everything else is text on the sheet.

### 3.9 Settings changes
A past-tier Hi line: "Cloud answers are on." plus `Undo` as `action` for 5s, then it stays as a plain line (it is a note entry like v2, undo continues through "Recently changed" in Settings).

### 3.10 Permission priming
At the moment of need only. Example for the mic: Hi `display2`: "To hear you, I need the microphone." Actions: `Allow microphone` (system prompt follows) and `Not now`. If refused: caption "Microphone is off. You can still type." with `action` "Open Settings".

### 3.11 Errors and offline
- Offline: `caption` under the dock, "Offline. Saved on this phone." No banner. Asks say "I can't answer that offline. I've kept your question and will answer when you're back." and the question becomes a pending exchange.
- Voice transcription failure: "I kept the recording but couldn't read it." `action` "Try again".
- Cloud answer failure: "I couldn't reach DeepSeek. Try again, or I can answer from memory only." Two `action` options.

### 3.12 What collapses
- Exchanges older than P1 collapse to 3 lines with `More`.
- Streamed intermediate states (thinking) collapse into the breathing dot.
- Task steps collapse behind `See what changed`.
- Day groups never fold; they are only marked.
- v2 STACK clusters are gone. A burst of 3+ screenshots within 5 minutes renders as one exchange with a keyframe grid and "Saved 4 screenshots. 1 duplicate merged."

---

## 4. Composer (the dock)

### 4.1 Idle
At y 790-892. A text line and a mic, no field border, no divider.

```
 (+)   Say or write…                      ( mic )
 44pt  22pt Geist 400, muted, caret       56pt ink circle,
       blinks as a hint (Reduce Motion:   white Lucide mic 24pt
       steady)
```

- Tapping the line brings up the keyboard; the dock rides the keyboard (interactive dismiss by scrolling the conversation).
- The text line grows upward to 6 lines at 22/28, then scrolls.
- With text present, the mic circle morphs (MorphIcon) into `arrow-up`. Return key label is "Send" (setting: return inserts newline instead).
- Smart chips are removed. `Ask Hi` is inferred (trailing "?"), and the send button's long-press menu offers `Ask Hi`, `Hand to agent`, `Save only`. Hi decides when unambiguous: a question mark means Ask; an imperative with an agent name means a task draft (see v2 `looksLikeCommand`).

### 4.2 Attach (+)
Tap `+` and a transient menu rises above the dock (material blur, 16pt radius, 5 rows of 17pt text, Lucide icon 18pt): Photo, Screenshot (latest), Show & Tell, Paste, Camera. It closes on any outside tap. When the clipboard has something new, a `caption` text-button "Paste from clipboard" shows under the dock for 6 seconds.

### 4.3 Talk
- **Hold the mic**: starts after 280ms; release saves. While held the mic circle grows to 72pt and breathes with the level.
- **Tap the mic**: starts locked listening. `Done` and `Discard` appear as `action` text above the dock.
- v2's slide-left-to-cancel and slide-up-to-lock are **removed**. They fight the page peel gesture and need instructional copy. Cancel is `Discard` (tap), plus a 5s Undo on any saved voice note.
- The page peel is disabled while recording.

**Recording live view (the focus field is replaced):**
- Top left, `micro`: red 6pt dot + `LIVE 0:12`. Top right, `micro` button `中 / EN` for the speech language (one tap switches and restarts the analyzer on the same audio, see 03-speech-and-language.md).
- The transcript at `display` (34/40) in three tones as the SpeechTranscriber delivers them: **confirmed** 100% ink, **firm** 70%, **tail** (volatile) 40%. Text only grows and never shrinks on a retracted tail; refresh throttled to ~8Hz; cursor is a 2pt ink bar at the end of the tail.
- If nothing is heard for 2s, the field shows `caption` "Listening…" instead of a blank.
- The older conversation recedes to 20% and slides up 24pt.
- If live transcription fails, the transcript shows "Recording…" with a time and the existing batch transcription runs after stop. The recording is never at risk.

### 4.4 The moment of sending
Typed text: the composer text lifts out of the dock to its place in the thread (translate + scale 22 to 22, so the same size, 360ms spring), the previous NOW exchange shrinks to past (420ms), the dock empties, and a breathing ink dot appears where Hi will speak. When tokens arrive, Hi's text reveals word by word with blur-fade (M2). Saves are acknowledged by the dock before anything else: a haptic `.soft` and the lifted text within 50ms.

---

## 5. Swipe-left strip (the peel)

### 5.1 Gesture
- **Anywhere on the page**, not only the edge, because the 6.7" phone is hard to reach at the edge and the whole page is one object. A right-edge 20pt zone also starts the peel with a lower begin threshold (6pt).
- Recogniser: a `UIPanGestureRecognizer` through `UIGestureRecognizerRepresentable`, begins only if `dx < -10` and `|dx| > 1.5 * |dy|` (so vertical scrolling wins on ambiguous motion). When the peel is open, a rightward drag with the same rule closes it.
- **Not active** while: recording, mic held, peek sheets or covers presented, a text selection loupe is active.
- If the keyboard is up, a begun peel first resigns focus (no keyboard on the back).

### 5.2 Physics

```
x = front sheet offset (0 = closed, -72 = peeked, -(428-20) = tab open)
drag follows the finger 1:1 up to -72
past -72: x = -72 - 24 * (1 - e^(-over/60))        rubber band, max about -96
release decision (any of):
   - translation < -36 pt                          → peek (x = -72)
   - predicted end (velocity * 0.2s) < -96 pt      → peek
   - velocity < -450 pt/s                          → peek
   otherwise                                       → back to 0
```
- Settle: spring, response 0.38, damping 0.86, initial velocity from the gesture.
- Haptic: `.soft` impact when crossing the commit point (-36), `.light` on settle. A reverse crossing gives the same.
- While peeked the front sheet is inert: tap anywhere on the visible sheet closes it; a right swipe closes it.

### 5.3 What the peel looks like
- The front sheet keeps its background and gains a 1pt `border` hairline on its trailing edge and 28pt top and bottom corner radii on the revealed side (it reads as a sheet lifted from a surface). No shadow. The back layer is the `muted` tone (#F5F5F5 light, #171717 dark).
- Parallax: the rail icons move from +24pt to 0 and fade 0 to 1 over the first 60pt of drag. The front sheet content does not scale. The dock travels with the sheet.

### 5.4 The strip (rail), 72pt wide (96pt at AX sizes)

```
 ┌─────┐
 │  ●  │ Now        message-circle (selected = ink, others 55%)
 │     │
 │  ○  │ Memory     book-open
 │     │
 │  ○  │ Agents     network       (ink dot count when waiting)
 │     │
 │     │
 │     │
 │  ○  │ Settings   settings      (bottom, separated by space)
 └─────┘
```
Each item is 56pt tall, 72pt wide, icon 22pt, label Geist 11 / 500 under it. Selected item: ink icon and a 2pt x 16pt ink tick on its leading side. Waiting count on Agents is an ink-filled 16pt circle (not red; red is reserved) with a white number in `micro`.

### 5.5 Opening a tab
Tapping Memory, Agents or Settings continues the sheet to x = -(428-20) with the same spring but 0.46 response. The tab page appears on the back under the rail: page area x 0-356, rail at x 356-428; the 20pt front sheet edge on the left is a visible "note edge" and a tap or right-swipe returns to Now. `Now` in the rail also returns. Switching between tabs crossfades (180ms) with no sheet movement. Back page titles use `panel.title`.

### 5.6 Conflicts and resolutions

| Conflict | Resolution |
|---|---|
| v2 row swipe (delete / pin) | Removed. Long-press menu has Copy, Pin, Delete, Share, Info. VoiceOver gets the same as custom actions. Principle: one horizontal gesture, owned by the page. |
| Vertical scroll | Begin rule `|dx| > 1.5|dy|`; a failing begin does not block scroll. |
| Text selection | Conversation text is not directly selectable; Copy is in the long-press menu, "Select text" opens a focused view of that one exchange where selection works and peel is disabled. |
| Mic hold and slide gestures | Slide gestures removed; peel disabled while recording. |
| Keyboard | Peel resigns focus first. |
| Horizontal scrollers | None in v3 (no filter chips, no chip rows). Keyframes use a grid. |
| System edge back / Control Center | No NavigationStack. Right-edge peel zone is on the trailing edge, so it does not conflict with the leading-edge system back. |
| Pull to refresh | Replaced by "pull past the top to search" (section 6). |

---

## 6. Recall

- **Scrolling back.** One continuous scroll up through months. Micro day markers appear as inline text lines. Fast scroll shows a date scrubber (a 2pt x 64pt track at the trailing edge, with the date in `micro` at `display` size 34 beside the thumb, only while dragging). The engine windows older data on demand using the existing `loadEarlier` sentinel (now not a pull-to-refresh).
- **Pull past the top** (overscroll 80pt at the oldest loaded entry, or at any position by tapping the logo twice): an elastic line "Search your memory" appears at the top; releasing opens Memory with focus in the search field.
- **Search** lives in the Memory tab (7 below) and is also reachable by typing. Results are rendered in big type, one result per paragraph, with a `micro` date, so they read as memory fragments rather than a list.
- **Jump to a date.** Type or say "last Tuesday", "in October", "Nov 24". The date parser (existing `NoteFormat.parseRange`) shows a `micro` range line "NOV 24 – 30" and the results. Tapping "Open day" jumps Now to that day's first exchange (the engine's `window(around:)`).
- **Reading an old memory.** Tapping a result opens a memory page on the back layer: the item in `display2`, with `micro` date and source, and below it `action` "Ask about this", "Show in conversation", "Pin". Hi's annotations (title, date) show as `caption`.
- **Ask.** Anything ending in a question mark in the dock asks, with scope "everything" by default. In Memory, "Ask about November" scopes it. The answer lands in Now with the same citation and privacy treatment.

---

## 7. Command: who is waiting on me

### 7.1 The waiting line
Whenever any approval, clarification or draft needs you, a single line sits above the dock at y 760-790, on every Now state except full-screen recording:

```
 ●  Two things are waiting on you                  ↑
```
`hi.past1`-size text in 17/24 medium, with a 8pt ink dot (breathing 1.6s), plus a Lucide `chevron-up`. For a high-risk item the line is inverted (ink fill, white text, 36pt tall, 18pt radius). It cannot be dismissed while pending > 0 and its count is always accurate. Tap scrolls Now so the oldest waiting approval is the current exchange (and does not change history order).

### 7.2 Rules for calm
1. The approval is **also** an ordinary Hi turn at the bottom of the thread (3.8). New Hi text never pushes it out of the last two exchanges; if it would, it is re-inserted as the latest item.
2. Notification: one local notification per approval (existing). High risk uses `time-sensitive`. No badge accumulation on lower risk.
3. Only the waiting line, the Agents rail count, and the Live Activity represent it. No toasts.
4. Silent hours (Settings, default off) delay medium risk notifications but not the waiting line.
5. While you are typing or recording, the waiting line stays; the approval turn does not interrupt (no focus theft).

### 7.3 Agents tab
```
 Agents                          28pt

 WAITING ON YOU                  micro
 Claude Code wants to push 3 commits.
 Allow once   Deny               (same rows as in Now)

 RUNNING
 Refactor the quote template     20pt
 Claude Code · step 2 of 4       caption

 QUEUED · NOT SENT
 Summarise last week's notes     (shown only until paired)

 AGENTS
 Claude Code on mac-mini         20pt
 "Ask before changes"            caption       T1 control below
```

### 7.4 Trust levels UI (T0-T3)
Per agent, a four-stop track (2pt line, 4 stops of 12pt circles, active stop 20pt filled ink), with the current level written as a sentence in 20pt below. Dragging snaps to stops with a light haptic; going **up** a level requires hold-to-confirm (0.6s) on a `Confirm` text; going down is immediate. Proposed sentences (names must be matched to the `CommandHub` semantics before build):

| Level | Sentence |
|---|---|
| T0 | "Ask me for everything." |
| T1 | "Ask me before anything that changes things." |
| T2 | "Ask me only for risky things." |
| T3 | "Don't ask. Tell me afterwards." |

Also reachable by saying "trust Claude Code less".

---

## 8. Motion (transitions.dev style; map to `Motion.smooth / smoothOut / blurFade`)

| # | Name | Spec | Reduce Motion |
|---|---|---|---|
| M1 | Hi arrives | Breathing dot (scale 0.9-1.0, 1.2s ease-in-out) until the first token | Static dot at 100% |
| M2 | Text reveal | Word-by-word fade, blur 6pt to 0, 8pt rise to 0; 24ms stagger, 180ms per word, ease-out `cubic-bezier(.22,1,.36,1)`; total capped at 600ms (long answers reveal by chunk after that) | Whole message crossfade 120ms |
| M3 | Send | Typed text lifts from dock to thread: spring (response 0.34, damping 0.88), 360ms; mic/arrow MorphIcon 180ms | Text fades in place 120ms |
| M4 | Shrink to past | Old NOW exchange: scale from the leading anchor to its past tier (scale ≈ 0.64 for Hi 34 to 22) with crossfade between laid-out tiers, 420ms `cubic-bezier(.4,0,.2,1)` | Cross-fade only, 150ms |
| M5 | Capture lands | Thumbnail scales 0.92 to 1, fade 0 to 1, blur 8 to 0 over 320ms, then "Saved." reveals (M2) 120ms later | Fade 120ms |
| M6 | Peel | Spring (response 0.38, damping 0.86) with velocity hand-off; rail parallax and fade as in 5.3 | Linear 180ms slide, no parallax, no rubber band |
| M7 | Focus follows touch | Old exchange enlarges in place 280ms; NOW dims to past; focus ring none | Cross-fade 120ms |
| M8 | Live transcript | New confirmed words tone from 40% to 100% over 240ms; the tail updates without animation | Same, no tone ease |
| M9 | Waiting line | Slides up 12pt and fades in 240ms; count change uses a vertical numeric roll 160ms | Fade 120ms |
| M10 | Hold-to-confirm | Fill progress linear over 600ms, haptic ramps; release drains in 180ms | Same (it is functional) |

---

## 9. Dark mode, Dynamic Type, VoiceOver

**Dark mode.** Background #0A0A0A, foreground #EDEDED (not pure white: at 34pt on near-black, pure white glows), tones expressed as opacity of foreground. Minimum effective contrast: text under 22pt never goes below 4.5:1 (past tiers have a floor of 62% in light, 66% in dark); the 40% live tail tone is allowed only at 34pt (3:1 large-text rule). The peel back layer is #171717; hairline #262626. Red stays on the logo, LIVE dot and unread dot only.

**Dynamic Type.**
- All roles use `relativeTo` styles. The display tiers cap at `.accessibility2` to avoid single words overflowing; the cap gives `hi.display` about 44pt at AX2 and wraps on characters for long words (`lineBreakStrategy` + `allowsTightening`).
- From AX1, tiers collapse: `display2` and `hi.long` equal `hi.display` minus 4pt, past tiers do not shrink further than 17pt, and the exchange count visible is not important.
- The dock goes two-row at AX3 (text line, then a row with `+` and mic). The rail grows to 96pt and shows labels at 13pt.
- Chinese: leading 1.45x, tested with mixed zh/en strings ("KV Cache 的命中率是多少？").
- Minimum 44pt hit areas for every control (peel button, citations, play, actions).

**VoiceOver.**
- The conversation is an accessibility container read chronologically; on load focus goes to the current exchange.
- The rotor offers "Exchanges" to jump by exchange; day markers are headings.
- Custom actions on any exchange: Copy, Pin, Delete, Share, Info (replacing row swipe). On the page: "Open panel".
- The waiting line has `.updatesFrequently` and posts an announcement when a new approval arrives: "Claude Code is asking to push 3 commits. 2 waiting." High risk adds "High risk. Hold to allow."
- The live transcript announces only confirmed segments (polite), never the volatile tail.
- Mic: activate = start locked listening (VoiceOver users never need hold). Hold bar: alternate action "Allow" with a confirmation alert.
- The peel button is a plain button labelled "Open back of the note" and the rail is a tab bar with selected traits.

---

## 10. Wireframes (428 x 926; shown condensed. `█` = ink, `░` = muted tone)

### 10.1 First run

```
┌──────────────────────────────────────────┐
│  (:)                                [▯▯]  │  logo red / peel button
│                                          │
│                                          │
│                                          │
│                                          │
│  Hi.                                     │  greeting 48
│                                          │
│  I keep what you tell me,                │  display2 28
│  on this phone. Say something,           │
│  or hold the mic.                        │
│                                          │
│                                          │
│                                          │
│  (+)  Say or write…              ( mic )  │  dock
└──────────────────────────────────────────┘
```
(The mic in the dock is the Lucide `mic` icon, not an emoji. ASCII only for sketching.)

### 10.2 Typical home

```
┌──────────────────────────────────────────┐
│  (:)                                [▯▯]  │
│  ░ the quote template's totals row       │  you.past 15
│  ░ is wrong                              │
│  Noted. I've added it to Anna's          │  hi.past 17
│  quote.                                  │
│                                          │
│  ░ TUE 14:32                             │  micro
│  What did we decide about the quote      │  you.past1 17
│  last week?                              │
│  You agreed to ship the quote on         │  hi.past1 22
│  Friday, with the new totals row.        │
│                                          │
│  ░ Remind me to call Anna                │  you.now 22
│                                          │
│  Done. I'll remind you at 9.             │  hi.display 34
│                                          │
│  (+)  Say or write…              (  ↑  ) │
└──────────────────────────────────────────┘
```

### 10.3 Recording, live

```
┌──────────────────────────────────────────┐
│  • LIVE 0:12                       中 / EN │  micro (red dot)
│                                          │
│                                          │
│  I think we should move                  │  confirmed 34
│  the KV cache discussion                 │  firm 70%
│  to the next ░░░░░░░                     │  tail 40%
│  |                                       │
│                                          │
│            Discard      Done             │  action
│                                          │
│                  ( ◉ )                   │  mic 72pt, breathing
└──────────────────────────────────────────┘
```

### 10.4 Ask answer

```
┌──────────────────────────────────────────┐
│  (:)                                [▯▯]  │
│  ░ What did we decide about the quote?   │  you.now 22
│                                          │
│  You agreed to ship it on                │  display2 28
│  Friday, with the new totals             │
│  row¹ and Anna's discount².              │
│                                          │
│  Used 2 memories · 2 details hidden ·    │  caption
│  Answered by DeepSeek                    │
│                                          │
│  (+)  Say or write…              ( mic )  │
└──────────────────────────────────────────┘
```

### 10.5 Approval waiting (high risk)

```
┌──────────────────────────────────────────┐
│  (:)                                [▯▯]  │
│  ░ Clean up the quote folder             │  you.past1
│                                          │
│  Claude Code wants to delete             │  display2 28
│  14 files in ~/work/quote.               │
│  This can't be undone.                   │
│  HIGH RISK · expires in 10 min           │  caption/micro
│                                          │
│  ┌────────────────────────────────────┐  │
│  │ ███ Hold to allow                  │  │  hold bar 56pt
│  └────────────────────────────────────┘  │
│  Deny                                    │  action
│ ┌──────────────────────────────────────┐ │
│ │ ●  1 thing is waiting on you      ↑  │ │  inverted waiting line
│ └──────────────────────────────────────┘ │
│  (+)  Say or write…              ( mic )  │
└──────────────────────────────────────────┘
```

### 10.6 Swipe-left strip open (peeked, 72pt)

```
┌─────────────────────────────────┬────────┐
│ (:)                             │   ●    │
│ ░ Remind me to call Anna        │  Now   │
│                                 │        │
│ Done. I'll remind               │   ○    │
│ you at 9.                       │ Memory │
│                                 │        │
│                                 │   ○ ② │
│                                 │ Agents │
│                                 │        │
│                                 │        │
│ (+) Say or write…      (mic)     │   ○    │
│                                 │Settings│
└─────────────────────────────────┴────────┘
   front sheet slid left 72pt        back layer, muted tone
```

### 10.7 Search (Memory tab, open)

```
┌──┬───────────────────────────────┬───────┐
│▌ │ Memory                        │  ○    │
│  │                               │  Now  │
│  │ What are you looking for?     │       │
│  │ ───────────────────────────   │  ●    │
│  │ quote                         │Memory │
│  │                               │       │
│  │ NOV 24 · VOICE                │  ○    │
│  │ Anna wants the totals row     │Agents │
│  │ fixed before Friday.          │       │
│  │                               │       │
│  │ NOV 19 · LINK                 │       │
│  │ Quote template, v3 draft      │  ○    │
│  │                               │Settngs│
│  │ Ask about "quote"             │       │
└──┴───────────────────────────────┴───────┘
```

### 10.8 Settings tab

```
 Settings                         28pt
 Language              English  中文     (immediate switch)
 Speech                Auto · 中文 · EN
 Cloud answers         [on]
 Privacy               What I've sent today
 Permissions
 Backup
 Recently deleted      7 days
 About
```

---

## 11. Copy deck (English first; Hi's voice: warm, brief, confident, never cute)

| Key | English | 简体中文 |
|---|---|---|
| greeting.first | Hi. | 你好。 |
| greeting.first2 | I keep what you tell me, on this phone. Say something, or hold the mic. | 你告诉我的，我都留在这部手机里。说点什么，或者按住麦克风。 |
| greeting.morning | Good morning. What's on your mind? | 早上好。在想什么？ |
| greeting.afternoon | Hi again. What's next? | 又见面了。接下来做什么？ |
| greeting.evening | Good evening. Anything to keep from today? | 晚上好。今天有什么要留下的吗？ |
| greeting.night | It's late. I'll keep whatever you say. | 很晚了。你说的，我都会留着。 |
| greeting.away | Welcome back. It's been four days. | 欢迎回来。已经四天了。 |
| greeting.offline | You're offline. I'll keep everything here. | 你现在离线。我会把一切留在这里。 |
| greeting.unpaired | I'm holding 2 tasks until you pair an agent network. | 有 2 个任务，我先留着，等你配对智能体网络。 |
| composer.placeholder | Say or write… | 说话，或者写下来… |
| composer.paste | Paste from clipboard | 粘贴剪贴板内容 |
| attach.photo / screenshot / tell / paste / camera | Photo / Screenshot / Show & Tell / Paste / Camera | 照片 / 截图 / 边演示边讲 / 粘贴 / 相机 |
| ack.saved | Saved. | 已保存。 |
| ack.shots | Saved 4 screenshots. 1 duplicate merged. | 已保存 4 张截图，合并了 1 张重复的。 |
| voice.live | LIVE | 录音中 |
| voice.listening | Listening… | 正在听… |
| voice.done / discard | Done / Discard | 完成 / 放弃 |
| voice.failed | I kept the recording but couldn't read it. | 录音留下了，但我没能听写出来。 |
| tell.recording | Recording your screen. Talk me through it. | 正在录屏。边操作边讲给我听。 |
| ask.privacy | Used 2 memories · 2 details hidden · Answered by DeepSeek | 用了 2 条记忆 · 隐藏了 2 处细节 · 由 DeepSeek 回答 |
| ask.local | Used 3 memories · Stayed on this phone | 用了 3 条记忆 · 未离开这部手机 |
| ask.offline | I can't answer that offline. I've kept your question and will answer when you're back. | 离线时我答不了。问题已留下，联网后我来回答。 |
| ask.fail | I couldn't reach DeepSeek. Try again, or I can answer from memory only. | 连不上 DeepSeek。重试，或者只凭记忆回答。 |
| task.draft | Here's the task. I'll hand it to Claude Code on mac-mini. | 任务在这里。我会交给 mac-mini 上的 Claude Code。 |
| task.unpaired | I can't send this yet. I'll hold it until you pair an agent network. | 现在还发不出去。等你配对智能体网络后再发。 |
| task.queued | Queued · not sent | 已排队 · 未发送 |
| task.keep | Keep for later | 先留着 |
| task.send / edit | Send / Edit | 发送 / 修改 |
| task.progress | Working · step 2 of 4 · reading the repo | 进行中 · 第 2 步，共 4 步 · 正在读取仓库 |
| task.done | Done. Claude Code changed 3 files. | 完成。Claude Code 修改了 3 个文件。 |
| task.failed | That didn't work. The repo was locked. | 没成功。仓库被锁定了。 |
| approve.low | Claude Code wants to push 3 commits to anet-ios. | Claude Code 想把 3 个提交推送到 anet-ios。 |
| approve.high | Claude Code wants to delete 14 files in ~/work/quote. This can't be undone. | Claude Code 想删除 ~/work/quote 里的 14 个文件。此操作无法撤销。 |
| approve.allow / deny / hold | Allow once / Deny / Hold to allow | 允许一次 / 拒绝 / 按住以允许 |
| approve.always | Always allow this | 始终允许 |
| waiting.one / many | 1 thing is waiting on you / Two things are waiting on you | 有 1 件事在等你 / 有两件事在等你 |
| setting.cloud | Cloud answers are on. | 云端回答已开启。 |
| undo | Undo | 撤销 |
| perm.mic | To hear you, I need the microphone. | 要听到你说话，我需要使用麦克风。 |
| perm.allow / later | Allow microphone / Not now | 允许麦克风 / 暂不 |
| perm.denied | Microphone is off. You can still type. | 麦克风已关闭。你仍然可以打字。 |
| offline.caption | Offline. Saved on this phone. | 离线。已保存在这部手机上。 |
| search.prompt | What are you looking for? | 想找什么？ |
| search.pull | Search your memory | 搜索你的记忆 |
| search.ask | Ask about "quote" | 就“quote”提问 |
| tabs | Now / Memory / Agents / Settings | 现在 / 记忆 / 智能体 / 设置 |
| trust.t0 | Ask me for everything. | 所有事都先问我。 |
| trust.t1 | Ask me before anything that changes things. | 任何会改动东西的事都先问我。 |
| trust.t2 | Ask me only for risky things. | 只有风险较高时才问我。 |
| trust.t3 | Don't ask. Tell me afterwards. | 不用问，事后告诉我。 |
| lang.switched | Switched to English. | 已切换为中文。 |
| a11y.panel | Open back of the note | 打开便笺背面 |

---

## 12. Reuse map

**Stays as is (engine, no presentation):** all of `Packages/HiKit` (Vault v2, `Projection`, `NoteStore`, `NoteStreaming`, `StreamEntry`, fixtures), `CommandHub`, `ANetClient` family, privacy (`PrivacyEngine`, `HiBrain`, redaction), the Ask pipeline (`NoteStore.ask`, `AskEvent`), `SettingsLedger`, `HiSettings` (extended), `VoiceRecorder` (extended per 03), `ShowAndTell`, `ScreenshotIngestor`, Intents, share extension logic, `LiveActivityBridge`, `PermissionCoordinator`, Tokens, Geist fonts, Motion, Icons, `Sh*` components, `HiHoldToConfirm` (behaviour reused), `HiLevelMeter` (reused as the mic ring driver).

**Needs small engine options:** `Projection` / `StreamFilter` gains `foldDays=false`, `cluster=burst-only`, `showsTime=gap-based`; `NoteViewModel` split into engine facade and view model (3.2 of the audit); central `AppLanguage` and `speechLocale` (03).

**Replaced (new presentation):**
- `App/Sources/Note/NoteScreen.swift`, `NoteRows.swift`, `NoteSlips.swift` become `Now/NowScreen`, `Now/ExchangeView`, `Now/Attachments`.
- `HiDesign/Note/*` v2 vocabulary: `HiMarginRow`, `HiMarginNote`, `HiSlip`, `HiCluster`, `HiDayBreak`, `HiStamp`, `HiPendingTray`, `HiSwipeRow`, `HiNoteHeader`, `HiComposer`, replaced by `HiTurn`, `HiWaitingLine`, `HiDock`, `HiPeelContainer`, `HiRail`, `HiHoldBar`.
- `HiDesign/Theme/NoteTokens.swift` and `NoteTypography.swift` are replaced by the tier table in 2.2.
- `App/Sources/Index/*` become the Memory and Settings tab pages (`IndexData` reused).
- `App/Sources/Command/*Slip*.swift` re-chromed as conversational blocks (logic untouched), `TrustPickerView` becomes the 4-stop track.
- `Onboarding/OnboardingSlips.swift` becomes priming turns.
- `NoteCovers` E1/E2/E3 stay; `CalendarDropdown` is removed (replaced by month ribbon in Memory).
- Extensions: check removed HiDesign components used by `ShareSlip` and `HiLiveActivities` first; keep a compatibility shim for `HiSlip` until they are rebuilt.

---

## 13. Risks and device tests

| Risk | Why | Test on the 13 Pro Max |
|---|---|---|
| Peel conflicts with scroll or selection | Whole-page horizontal gesture | 50 diagonal scrolls on a long answer: 0 accidental peels. Selection moved to a focused view; verify it works. |
| Big type produces tall, sparse pages | 34pt is about 22 characters per line | Check with 5 real Ask answers; verify the tier ladder keeps answers under 6 screen lines. Adjust thresholds. |
| Size changes feel jumpy (M4, M7) | Two laid-out tiers cross-faded | Record 120fps video of 10 exchanges; no layout jank, no text jump. |
| Live transcript latency and flicker | Volatile results | Measure first-text latency (target under 800ms), tail churn, battery; confirm the file survives a kill (E-checks in 03). |
| Mixed zh/en errors ("KV Cache" to "KVcash") | Model weakness | Contextual strings test with 30 real sentences, word error rate before and after. |
| Waiting line becomes noise | Always visible while pending | One week of real use; count dismissals and misses. Risk of ignored items: expiry copy and Live Activity checked. |
| Removing slide-to-cancel loses a habit | Owner may expect it | Observe 3 recordings; check Discard discoverability and Undo. |
| Focus-follows-touch conflicts with long-press and links | Tap semantics overload | Verify tap on link blocks, thumbnails and text each do exactly one thing. |
| Chinese layout | Taller leading, wider glyphs | Render all fixtures in zh at default and AX2; no truncation. |
| 5,000-entry performance | Variable row heights | Instruments (Hitches, Time Profiler) on `FixtureData` 5,000 rows: scroll to oldest and back under 1% hitch time; memoise sections. |
| Dark mode glare and tone contrast | 34pt on near-black | Check the live-tail tone outdoors and at night. |
| pi.ai assumptions are INFERRED | Site was unreadable | Compare with 6 real Pi screenshots from the owner before finalising layout and motion. |
