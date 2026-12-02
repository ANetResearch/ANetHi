# ANet Hi UX v4, Concept A: "One thing at a time"

Status: concept v1 | 2026-12-02 | docs only, no code changed
Angle: the stage holds only the current task. Everything finished leaves the stage. History has exactly two levels: the Present (full) and one faint Trace.
Master: Naoto Fukasawa (primary: design that dissolves into the act; "without thought"), Kenya Hara (secondary: emptiness as capacity, "this is enough"), Yugo Nakamura (motion supplement: motion needs a driving cause). Principle ids P1-P14 refer to `01-master.md` section 4. Status of master quotes (VERIFIED/INFERRED) is inherited from that file.
Inputs: `01-master.md`, `02-aesthetic-references.md` (A02), `03-v3-audit.md` (A03).

---

## 1. Core idea and principles

### 1.1 Core idea
Hi is one sentence on a quiet page. The page is a **Stage**: a single area holding exactly one live thing, at body-hero size. Before it, one faint line (the **Trace**) says what just happened. Everything older is not drawn; it lives in Memory, one swipe-right and one tap away. There are no cards, no chips, no history list, no strip. The composer is the only other element.

The Stage has four occupants, never two at once:
1. **Greeting** (idle): one short line from Hi.
2. **Your words** (typing / recording): your text or live transcript, in the same big type Hi uses, so your words become the page.
3. **Hi's answer** (asking / answered): streaming answer text with footnote markers.
4. **The Ask-of-you** (approval waiting): one sentence plus Approve / Deny. It outranks the others (P8: the only real choice).

When the occupant is done, it does not pile up. It is *summarised into the Trace* (one line, muted) and the Stage returns to rest. Fukasawa's "design dissolves into the act": the app is the act (speak, read, decide), not a log of acts.

### 1.2 Testable principles

| # | Principle | Driven by | Test |
|---|---|---|---|
| A1 | **One primary.** At any instant exactly one element has primary weight (Geist 500, foreground, Stage size). Everything else is 15 pt muted or smaller. | P4, P7 | Screenshot count: elements at Stage size = 1. |
| A2 | **Two-level history.** The screen shows the Present and at most ONE Trace line (muted, 15 pt). A second trace line never renders. Older = Memory only. | P5 | After 20 turns, first screen has Stage + 1 Trace line. |
| A3 | **Finished things leave.** Every completed item is summarised (receipt <= 1 line, <= 48 chars) or filed; nothing completed stays at full size past 4 s or the next input, whichever first. | P4, P5, Hara "emptiness" | Time-lapse: no completed full-size item after next input. |
| A4 | **Right swipe, left menu.** Swipe right from the left 28 pt edge (or rightward drag on the idle Stage) opens the left menu; the top-left icon does the same. Nothing exists on the right edge. | P1, P3 | First-time tester opens menu in <= 5 s with no hint; no right-side view in tree. |
| A5 | **Footnote citations.** Answer text carries small markers only; adds zero lines below until the user taps the single quiet "sources" line or a marker. | P9 | 3-source answer adds 1 line (sources line) and nothing else until tapped. |
| A6 | **Weight, not decoration.** Hierarchy via size and muted-foreground only. No underlines, no coloured text, no boxes around prose. Buttons exist only where an act is required (approve, send). | P7 | Greyscale + remove borders: hierarchy still reads. |
| A7 | **Quiet failure.** Offline, unpaired, denied mic: one muted Trace-style sentence with one verb; user words preserved; never "sent" when queued. | P12 | Airplane mode + revoke mic: input intact, one line each. |
| A8 | **Motion with a cause.** Every animation names its driver (finger, release, send, token arrival). No idle loops except the recording dot pulse. | P11 | Table in section 8 has a Cause column; empty cell = delete. |
| A9 | **No instructions.** No "swipe to", "tap to", tips. Composer and mic are recognisable by shape; greeting is a greeting. | P2 | grep UI strings for imperative help: allowed list empty. |
| A10 | **Brand once.** Smiley logo appears once, small, in the menu header; brand red = logo, recording dot, unread dot. | P14 | Home screenshot contains no logo. |

---

## 2. Home screen (428 x 926 pt, iPhone 13 Pro Max, notch)

### 2.1 Exact layout (top to bottom)
Safe area: top inset 47, bottom inset 34. Horizontal gutter 24.

| Zone | y range (pt) | Content | Components |
|---|---|---|---|
| Status | 0-47 | system | n/a |
| Top bar | 47-95 (48 high) | Left: menu trigger, 44x44 hit, 20 pt icon `panel-left`. Right: empty (reserved for nothing). Pending/unread: 6 pt brand-red dot at trigger top-right offset (+8,-8) only when something waits for the user. | `ShSidebarTrigger` = `ShButton(ghost, icon)`; `ShDot` |
| Trace | Stage top - 40 | ONE line, 15/22, muted-foreground, left aligned, max 1 line, truncates tail. | `ShText(.muted)`; tap opens Memory at that entry |
| Stage | 130 to composer top - 24 (approx 130-680, 550 high) | Content anchored to the **lower third of the zone** (bottom-aligned, grows upward) so the eye lands near the thumb and the top stays empty. Max height 8 lines at 32 pt; longer answers scroll inside the Stage with a 24 pt top fade mask. | `ShScrollFade` (native ScrollView + mask), `HiStageText` |
| Composer | 760-892 (bottom: safe-inset 34 + 16 gap) | InputGroup 56 pt min height, grows to 5 lines (~140). Leading `plus` ghost icon button 44; text field; trailing mic (idle) or send (text present) 44 pill button. | `ShInputGroup`, `ShButton(ghost, icon-lg)`, `ShButton(default, icon-lg, pill)` |
| Home indicator | 892-926 | system | n/a |

Idle screen element count (A1, P6): trigger, one greeting, composer = 3. Trace is absent on first run; present afterwards.

### 2.2 Type scale (Geist unless noted)

| Role | Size/leading | Weight | Tracking | Colour | Used for |
|---|---|---|---|---|---|
| Stage | 32/40 | 500 | -0.02em | foreground | greeting, your words, Hi's answer, ask-of-you sentence |
| Stage long (answer > 220 chars) | 24/34 | 400 | -0.01em | foreground | long answers, auto-step down at thresholds 220/520 chars (28/38 at 120) |
| Trace | 15/22 | 400 | 0 | muted-foreground (#737373, 4.7:1) | the one history line |
| Marker | 11/11 | 600 | 0 | muted-foreground, in `Badge(outline)` 16x16 | citation markers |
| Meta | 13/18 | 400 | 0 | muted-foreground | sources line, privacy line, status |
| Composer text | 17/24 | 400 | 0 | foreground | input |
| Button label | 14/20 | 500 | 0 | per variant | Approve, Deny |
| Mono meta | Geist Mono 11/16 | 500 | 0.08em, caps | muted | chart source lines, dates in sources |
| Menu item | 15/20 | 500 | 0 | sidebar-foreground | nav |
| Menu group label | 12/16 | 500 | 0 | muted | group labels |

Rule: nothing between 15 and 24 pt exists except composer 17, so primary vs secondary is a 2x size jump plus a colour step, readable even blurred (P7).

### 2.3 What Hi says (greeting policy)
Reuse `GreetingPolicy`. One line only, at most 8 words, no emoji, no question stack. Sentence case. Never an exclamation. Examples: "Good evening." / "I'm listening." only while recording. Greeting is replaced the moment any input begins and is never added to the Trace.

### 2.4 States

| State | Trace | Stage | Composer | Notes |
|---|---|---|---|---|
| First run | none | "Hi." (32/40) beneath it Meta: "I keep what you tell me on this phone." Both Texts-reveal. | placeholder "Say or write anything" | Menu trigger visible, no dot. No onboarding cards (A9). One-time mic permission occurs on first mic press, not before. |
| Returning (idle) | "Kept: voice note, 0:42" | Greeting "Good evening." | idle | Trace shows only the single latest receipt or answer-question. |
| Mid-conversation (answer shown) | the *previous* exchange as question only: "You asked: where is the contract?" | Hi's answer with markers; below it the one Meta line "3 sources . on this phone" | idle; Ask answer remains until next input | Sending a new input demotes this answer to Trace (becomes "You asked: ...") and a new Stage begins. |
| Waiting approval | Trace stays as is | Ask-of-you: "Send the draft to Aria's agent?" (Stage 32) with Meta line "Trust T1 . reply expected within the day"; `ShButton default` "Approve", `ShButton ghost` "Deny" row (44 high) under the sentence; high risk adds `Hold to approve` variant | **dimmed to 40% and non-focusable** until decided (one thing at a time) except mic still works (voice "approve"/"deny" is parsed by existing intent logic) | Trigger dot lit (brand red) if the user opens the menu while waiting. |
| Offline | Trace becomes "Offline. Will retry." replacing the normal Trace (not stacked) | Greeting or current content unchanged | Send works: queued items show Meta "Queued on this phone" | Never red; muted. Ask requires network: pressing send with Ask intent saves the note and says "Saved. I'll answer when you're back online." |
| Unpaired | "Not paired with your network" | Greeting unchanged | Tasks typed to agents: Stage "Queued. It will go when you pair." + ghost button "Pair" | `Pair` opens Drawer with InputOTP. Never says "sent". |

---

## 3. History policy

Hierarchy vocabulary:
- **Present**: on Stage, 32/40 foreground. At most one.
- **Trace**: ONE line above Stage, 15/22 muted. The newest single item that earned a trace; a newer one replaces it.
- **Folded**: not on the Home screen; reachable in Memory (menu > Memory), one row per item, grouped by day with Accordion.
- **Hidden**: not shown to the user anywhere in the product UI (kept in debug only).

| Item kind | While active | After done | Trace text (exact) | Past access |
|---|---|---|---|---|
| Typed note | Present (your words, 32) | Trace | "Kept: " + first 28 chars + "..." | Memory (Folded) |
| Voice note (recording) | Present (live transcript) | Trace | "Kept: voice, 0:42" | Memory; transcript + audio |
| Voice note duration duplicate | n/a | **Hidden** (A03: v3 repeated it twice) | n/a | n/a |
| Screenshot / photo | Present: 96 pt rounded thumb `AspectRatio` + Meta "Screenshot" | Trace | "Kept: screenshot" | Memory (thumb row) |
| Show & Tell | Present: counter "Watching . 0:12" | Trace | "Kept: show and tell, 1:20" | Memory |
| Share extension / paste / link | Present one-line receipt (shown 2.5 s) | Trace | "Kept: link, example.com" | Memory |
| Ack ("Kept.", "Evening.") | v3 hero promotion is **removed**; ack is the Trace, never a Stage line | n/a | as above | n/a |
| Ask question (yours) | Present while typed | Folded into the answer's Trace as the question | "You asked: " + 36 chars | Memory (Q + A) |
| Ask answer | Present, streaming | Trace on next input | "You asked: where is the contract?" (the answer reopens on tap) | Memory entry; reopens in Stage |
| Ask failure | Stage line "Couldn't reach DeepSeek." + Meta "Your question is saved." | Trace | "Question saved, not answered" | Memory |
| Citation detail | Drawer on demand | closes | n/a | n/a |
| Privacy redaction line | Collapsed Meta inside the sources line (see 5) | n/a | n/a | In source drawer: Table "what was sent" |
| Approval (waiting) | Present (ask-of-you) | Trace | "Approved: send draft" / "Denied: send draft" | Menu > Tasks (Done tab) |
| Approval expired | Present replaced by | Trace | "Expired: send draft" | Tasks |
| Task draft | Present: sentence + Button "Queue it" | next | "Queued: " + title | Tasks |
| Task queued (unpaired/offline) | Present once (2.5 s) | Trace + menu badge | "Queued: write to Aria" | Tasks (badge count in menu) |
| Task running | **not on Stage** (running is background); menu badge shows count; if user opens Tasks they see steps | n/a | n/a (no trace until done) | Tasks |
| Task done | Trace replaces any earlier trace, with the check icon morph | next | "Done: write to Aria" | Tasks > Done |
| Task failed | Present (ask-of-you style): "Couldn't finish: write to Aria." Buttons "Retry" ghost, "Dismiss" ghost | Trace | "Failed: write to Aria" | Tasks |
| Command receipt | n/a | Trace | "Sent to Aria's agent" (only when truly sent) | Tasks |
| Day marker ("Yesterday") | **Hidden on Home** (no scroll history) | n/a | n/a | Memory uses Separator + day label |
| Language switch result | no line; text swaps instantly (04) | n/a | n/a | n/a |
| Permission denied (mic) | Present muted Stage line "Microphone is off." + ghost "Open settings" | Trace | "Microphone off" | n/a |
| Pairing events (paired/unpaired) | Toast (Sonner) 3 s | n/a | n/a | Settings > Network |
| Debug / diagnostics | **Hidden** | n/a | n/a | Settings > Developer |
| Tier "Earlier" summary row (v3) | **Deleted** | n/a | n/a | Memory |

**Rendering of the two levels (explicit):**
- Present: `HiStageText` 32/40 weight 500 foreground, Texts-reveal in.
- Trace: `HiTrace` 15/22 weight 400 muted-foreground; leading 16 pt `MorphIcon` kind glyph (see below) muted; one line; when replaced, the old one slides up 4 pt and blur-fades out (Text swap 04) while the new fades in.
- Trace glyphs: voice `audio-lines`, note `pen-line`, screenshot `scan-text`, photo `camera`, link `link`, ask `quote`, task `circle-check` / `circle-dashed` / `circle-alert`.

**How the user reaches the hidden past:** (1) tap the Trace line: opens Memory scrolled to that entry (page transition 08). (2) Swipe right > Memory. (3) Memory search (`ShCommand`) and date. There is no scroll-up-for-history on Home: scrolling the Stage only scrolls the current long answer (A2).

---

## 4. The current-task focus (how the Stage changes)

Principle: the Stage morphs in place, driven by the user's act (P11); the composer is the only fixture.

| Phase | Stage | Trace | Menu trigger | Composer | Motion (cause) |
|---|---|---|---|---|---|
| Rest | Greeting | latest receipt | visible | idle, mic | none |
| Typing | Greeting dissolves; **your text appears in the Stage**, big, as you type (the page becomes your words, composer keeps the real caret/text field). Composer field shows the same text at 17 pt (mirror). | fades to 50% opacity | visible, 40% | send button replaces mic (arrow-up) | Greeting exit: Texts reveal 18 reversed 150 ms; Mic to send morph |
| Recording (hold or tap-to-lock via existing `MicGesture`) | **Live transcript** streams in the Stage (32/40), last word in Shimmer text (15). Top of Stage: Meta "Listening . 0:07" with 6 pt brand-red pulsing dot. Under the transcript a 1 pt hairline "barcode" level ticks (lieflat L3 style, 24 pt high). | hidden (faded out) | disabled and the pager is locked (existing mic lock) | field replaced by level line; mic icon morphs to `square` | Dot pulse 14; Streaming text 30 for transcript words; Icon morph `mic` to `square` |
| Release (voice) | transcript stays 1.2 s then Trace-dissolve: it shrinks 32 to 15, moves up into the Trace slot, text becomes "Kept: voice, 0:42" | new Trace | visible | idle | Input clear dissolve 13 (fly 12 up, blur 2, 400 ms) |
| Send (typed note) | same dissolve to Trace "Kept: ..." | new | visible | cleared | 13 |
| Send as Ask | Your question moves to Trace as "You asked: ...", Stage shows Thinking line: Meta "Searching memory" then "Reading 3 notes" then "Writing" (hold 2000, swap 150), shimmer. After first token the Stage becomes the answer. | the question | visible | disabled (dim 40%), a `ShButton(default, icon, square)` "stop" in the send slot | Thinking states 28, Shimmer 15, Streaming 30 |
| Answer streaming/complete | Hi's answer; markers appear at the word they follow as it streams; after complete, Meta "3 sources . on this phone" fades in | question | visible | idle | Streaming 30 (60 ms/word, blur 1) |
| Approval arrives (any time) | Takes the Stage: current Present is demoted (answer into Trace) with Texts reveal; ask-of-you sentence + buttons | previous becomes Trace | red dot only if menu is open | dim 40% | Card resize 01 + Texts reveal 18 |
| Decide | Approve: success check (10) inline for 600 ms, then Trace "Approved: ..." | new | visible | restored | Success check 10; Text swap 04 |
| Return to rest | Greeting after 4 s idle or on next focus | latest | visible | idle | Texts reveal 18 |

Interruptions: a recording in progress is never displaced by an approval (approval waits as the menu dot); an approval blocks typing but not voice.

---

## 5. Ask answers and citations

### 5.1 Design
Pillars (A5, P9): footnote markers in the text, one quiet sources line, deep detail only on demand.

**Marker.** After the sentence/word it supports: `ShBadge(outline, compact)` 16x16, `rounded-sm` (shadcn v4 radius sm = 6, compact: 4), text Geist 11/600 muted, 1 pt border (`border`), baseline raised 6 pt (superscript), 2 pt leading margin, hit target expanded to 32x32 with invisible padding. Number is the source order of first appearance. Pressed: `bg-muted`.

**Marker tap/long-press** opens `ShHoverCard` (on touch: Popover anchored to the marker, 288 pt wide, `rounded-md border shadow-md p-3`) containing one `ShItem(size sm, no border)`: kind icon in `ItemMedia(icon)` (32x32 `rounded-sm border bg-muted`), `ItemTitle` (14/20 500, 1 line), `ItemDescription` (13/18 muted, line-clamp 2, the matched excerpt), trailing Mono meta date "02 DEC". Footer row `ShButton(ghost, sm)` "Open" with `external-link` icon. Motion: Tooltip 17 (in 150, scale .98, delay 80; travel 160 ms between adjacent markers). Dismiss on outside tap.

**Sources line (collapsed).** One Meta line under the answer (13/18 muted): stacked 3 `ShAvatar` 20 pt squares-with-radius (kind icons, `-space-x-1`, `ring-2 ring-background`) then text "3 sources . on this phone" then `chevron-down` (morph to up). It is a `ShCollapsible` trigger (Button ghost sm, left aligned, no padding). The "on this phone" part is the privacy line: a `shield-check` icon 12 pt; when anything could not be redacted the icon morphs to `shield-alert` and text becomes "3 sources . 1 detail kept private".

**Sources list (expanded).** Accordion 21 (250 ms, blur 2). `ShItemGroup` of `ShItem(size sm, variant outline)`, 8 pt gap, each:
`ItemMedia(image or icon)` 40 pt (thumbnail for screenshot/photo, else kind icon), `ItemContent`: `ItemTitle` + Marker number prefix (the same 16 pt Badge, so the list ties to the text), `ItemDescription` snippet (2 lines), meta row Mono 11 "02 DEC . VOICE . 0:42"; `ItemActions`: 5-tick micro gauge (lieflat Tick Gauge F11 mini, relevance) 28x8 pt, ink ladder. Below the group: privacy row `ShBadge(secondary)` "3 fields replaced" + ghost sm button "What was sent" opening the table drawer.

**Source preview (Drawer).** Tap an Item: `ShDrawer` (bottom, native detent .6 / .95, handle 100x8 muted). Content: `Badge(outline)` kind + Mono date; blockquote (`border-l-2 pl-4`, Geist 17/26) with the cited excerpt, matched phrase 600 weight (no highlight colour); `ShSeparator`; if image, `AspectRatio` thumbnail `rounded-md`; footer `ShButton(outline)` "Open original" and `ShButton(ghost)` "Forget this note" (confirms via `ShAlertDialog`).

**Privacy "what was sent".** Drawer from the privacy chip: `ShTable` (lieflat skin, 3 cols): FIELD (muted caps 11) / SENT AS (Geist Mono) / STATUS. Rows e.g. "Name" / "[PERSON_1]" / "Replaced". Caption (source line): "SENT TO DEEPSEEK . 0 FILES . UPDATED 21:04". Summary above: Rung Bars of redactions by category, one rung = 1 item.

### 5.2 Wireframes (see section 10 for full screens)

Collapsed:
```
 The contract is in your email note from
 Monday[1], and Aria said the deadline
 moved to Friday[2][3].

 (o)(o)(o) 3 sources . on this phone  v
```
Expanded:
```
 (o)(o)(o) 3 sources . on this phone  ^
 +--------------------------------------+
 | [doc] [1] Contract email         ||||.|
 |       "...signed copy is attached"   |
 |       02 DEC . NOTE                  |
 +--------------------------------------+
 | [mic] [2] Voice, Aria call       |||..|
 |       "deadline moves to Friday"     |
 |       30 NOV . VOICE . 0:42          |
 +--------------------------------------+
 | [img] [3] Screenshot             ||...|
 |       (thumb)  Calendar view         |
 |       29 NOV . SCREENSHOT            |
 +--------------------------------------+
 [3 fields replaced]  What was sent
```
Marker preview (popover):
```
 deadline moved to Friday[2]
                    +--------------------+
                    | [mic] Voice, Aria  |
                    | "deadline moves to |
                    |  Friday..."        |
                    | 30 NOV       Open  |
                    +--------------------+
```

Motion: markers fade in with Streaming 30; Popover 17; list 21; Drawer 07; the `chevron-down` to `chevron-up` morph (Procrustes rotation required, A02 section 3.3).

---

## 6. Left menu (swipe right)

### 6.1 Gesture spec (Fukasawa P1, P3)
- **Start zones:** left edge strip 28 pt wide (always), plus anywhere on the Stage when the composer is not focused and the Stage is idle or showing an answer (rightward drag). Disabled while: composer focused, recording (mic lock), hold-to-approve active, inside Drawer/Popover, horizontal scroll in a chart/table (those claim their own pan first).
- **Intent:** begins when horizontal travel > 10 pt and |dx| > 1.5 |dy| (angle < 34 deg); vertical wins otherwise so Stage scroll is never hijacked.
- **Follow:** 1:1. panel `x = -288 + dx` clamped to [-288, 0]; scrim `black/50 * progress`; Stage translates +16 pt * progress and dims to 0.9 (soft parallax, no re-layout, overlay model from A02 open decision c); trigger icon is driven by `MorphIconFrame(progress:)` (`panel-left` to `panel-left-close`).
- **Commit:** progress > 0.35 or release velocity > 400 pt/s. Otherwise returns. Release uses spring `snappy` seeded with release velocity (no duration: physical).
- **Rubber band:** dragging past fully open: resistance 0.3x up to 12 pt overshoot then springs back. Closing past 0: same.
- **Haptic:** `UIImpactFeedbackGenerator(.light)` once when crossing the 0.35 commit threshold during drag (and again if drag back below it), `.soft` on settle open. None on close.
- **Close:** drag left, tap scrim, tap trigger, choose an item, or Escape/Cmd+B on hardware keyboard.
- **Width:** 288 pt (shadcn `SIDEBAR_WIDTH_MOBILE` 18 rem). Leaves 140 pt of Stage visible at right.
- **System conflicts:** the app has no navigation stack at the root, so the iOS edge-back swipe does not apply there. In pushed pages (Memory entry, Settings child pages) the system back swipe owns the edge and the menu does not open (it opens only from the root); the top-left control on pages is a Back `chevron-left` ghost button. Control Center/Home indicator gestures start outside the 28 pt left zone. Dictation/keyboard text selection handles: the gesture is disabled while composer is focused. HoldWord and other hold controls claim the pager lock (as the mic does today).

### 6.2 Anatomy (`ShSidebar`, side left, offcanvas, mobile = Sheet 288 pt)
```
+-----------------------------+
| (smiley)  Hi          [pen] |  SidebarHeader: logo 24, wordmark Geist 17/600,
|                             |  ghost icon-sm `square-pen` "New note"
| [search] Search memory      |  SidebarMenuButton -> opens ShCommand (inline)
|-----------------------------|
| NOW                         |  SidebarGroupLabel
| [list-todo]  Tasks      2 . |  MenuBadge (count, Number subtle 36) + ShDot
| [check-check] Approvals 1 . |
|                             |
| MEMORY                      |
| [book-open-text] Today      |
| [calendar-days]  Calendar   |
| [chart-no-axes-column] Insights |
|                             |
| NETWORK                     |
| [bot] Agents                |
|-----------------------------|
| [settings] Settings         |  SidebarFooter
| [languages] EN | 中文        |  ButtonGroup (ToggleGroup outline sm)
| (o) Paired . DeepSeek       |  Item size xs, muted
+-----------------------------+
```
- Item: `SidebarMenuButton` h-8 visual, 44 hit, 15/20 500 for active else 400 muted-foreground... (active = `bg-sidebar-accent`, font 500). Icons Lucide 16 pt, via `MorphIcon` where they have state.
- Tokens: `--sidebar #FAFAFA/#171717`, `--sidebar-accent #F5F5F5/#262626`, `--sidebar-border`, neutral `--sidebar-primary`.
- Zen rule (A02 4.4): the menu is navigation only; no history lists in it. Counts only.
- Opens: Tasks, Approvals, Today, Calendar, Insights, Agents, Settings each push a page onto the stage via Page side-by-side 08 (menu closes first, 150 ms). Back: system edge-swipe or `chevron-left` ghost button at top-left; returns to Home with the same Stage state preserved. Search opens the `ShCommand` inline at top of the menu; results grouped by day; selecting opens the entry in Memory.
- Language ButtonGroup swaps live (Text swap 04), no restart; persists in `AppLanguage`.
- Approvals row only visible when count > 0 (hidden otherwise: emptiness).

---

## 7. Charts and tables (lieflat-charts style; neutral ladder per A02 1.3, 1.7)

Cards have no chrome: title (conclusion, Geist 16/600), subtitle (Meta, legend inline separated by " . "), chart, source line (Mono 10 caps tracking .08em muted, "ON THIS PHONE . UPDATED 21:04"). Marks use the grey ladder `#0A0A0A ... #E5E5E5`, hairlines 0.5 pt `border`, capsule bar ends, tooltips shadcn Tooltip. Chart reveal: 500 ms smooth-out, stagger 40 ms, replay on tap (A02 2.5). Each chart has VoiceOver descriptor and a "Show as table" ghost sm button that swaps to `ShTable`.

| Where | Page | Form | Notes |
|---|---|---|---|
| Memory overview | Memory > Insights | Rung Bars F1 by kind (one rung = 10 notes); title "412 notes, 38 this week" | hero number via Number pop-in 02 (G18) |
| Captures per day | Insights | Hairline Line F2, 30 days | hollow dots weekends |
| Weekly digest | Insights | Rung Bars of 7 days + hero number | one line summary on top |
| Privacy what-was-sent | Source drawer | `ShTable` 3 cols | see 5.1 |
| Redactions by category | Insights / Privacy | Rung Bars F1 | |
| Task steps | Tasks > task | `ShItemGroup` timeline + Tick Gauge F11 for progress | |
| Storage | Settings > Storage | Stacked Rungs F7 + Tick Gauge total | |
| Agents | Agents | `ShTable` compact (agent, trust as 4-tick gauge, last seen) or Item list when > 3 columns | max 3 columns |
| Voice level | Stage while recording | Barcode L3 ticks (Canvas) | replaces zigzag waveform (A03 bug) |

None of these appear on Home (A1): charts live in the menu pages only.

---

## 8. Motion catalogue (transitions.dev) and icon morphs

| Transition | Cause | transitions.dev item | Duration / curve | Reduce Motion |
|---|---|---|---|---|
| Menu open/close | finger / tap | Panel reveal 07 on X axis + Modal scrim 06; gesture-driven | open 400 / close 350, smooth-out; scrim 250/150; release spring snappy | instant swap, scrim 150 ms fade |
| Menu items first open | menu opened | Texts reveal 18 | 500, 12 pt, stagger 40, blur 3 | none |
| Page push from menu | tap item | Page side-by-side 08 | 250 + 250 fade, 8 pt, blur 3 | cross-fade 150 |
| Greeting / Stage text appear | state change | Texts reveal 18 | 500 ms, 12 pt, stagger 40 | fade 150 |
| Typing start (greeting leaves) | keystroke | Text swap soft 34 / 04 | 150 ms | instant |
| Mic to send / plus to x | tap | morphicons snappy | spring k420 c30 | instant swap |
| Attach (+) open | tap | Plus-menu morph 20 | open 350 / close 250 | fade 150 |
| Menu dropdowns | tap | Menu dropdown 05 | 250 / 150, .97 | fade |
| Recording dot | recording | Skeleton pulse 14 pattern | 1000 ms min .5 | static dot |
| Live transcript words | speech event | Streaming text 30 | 60 gap, 350 fade, blur 1 | no blur |
| Last transcript word | pending | Shimmer 15 | 2000 linear | static muted |
| Send handoff to Trace | send | Input clear dissolve 13 | 400 out + 400 in, 12 pt, blur 2 | fade 150 |
| Trace swap | new trace | Text swap 04 | 150, y4, blur 2 | instant |
| Thinking | waiting | Thinking states 28 + Shimmer 15 | hold 2000, swap 150 | static first line |
| Answer streaming | token | Streaming text 30 | as above | instant full text |
| Marker popover | tap/hold | Tooltip 17 | in 150 (.98, delay 80) out 50 | opacity only |
| Sources expand | tap | Accordion 21 | 250, blur 2 | none |
| Source drawer | tap | Panel reveal 07 | 400 / 350 | fade |
| Approval enters | event | Card resize 01 + Texts reveal 18 | 300 | fade |
| Approve confirmed | tap | Success check 10 | 500 | static check |
| Invalid / error | event | Error shake 12 | 6/-6/4, revert 3000/280 | no shake, border flash |
| Toast | event | Toast 22 | 350/250, 16 pt | fade |
| Counts (menu badges) | data | Number subtle 36 | 455 ms | instant |
| Chart reveal | scroll/tap | lieflat choreography on 35 / 01 | 500 smooth-out, stagger 40 | instant |
| Menu dot / badge | event | Notification badge 03 | 500 bounce | static |
| Language switch | tap | Text swap 04 | 150 | instant |
| Switch / Tabs / Checkbox / Slider | tap | 27 / 16 / 25 / 38 | per A02 | instant |

Icon morph pairs (morphicons, Lucide): `panel-left`<>`panel-left-close` (progress-driven, smooth); `plus`<>`x`; `mic`<>`square`; `mic`<>`mic-off`; `arrow-up`>`loader`>`check`>`arrow-up` (send/ask); `arrow-up`>`square` (stop); `chevron-down`<>`chevron-up` (accordion); `chevron-right`<>`chevron-down` (rows); `copy`>`check`; `eye`<>`eye-off`; `lock`<>`lock-open`; `shield-check`<>`shield-alert`; `circle-dashed`>`loader-circle`>`circle-check` / `circle-alert` (task); `play`<>`pause`; `wifi`<>`wifi-off`. Non-morphable swaps use Icon swap 09 (250 ms, scale .25, blur 2). No emoji anywhere.

---

## 9. Component map

| Element | shadcn component and variant | Status |
|---|---|---|
| Page shell | `ShSidebarProvider` + `ShSidebarInset` | new |
| Menu | `ShSidebar(side: .left, collapsible: .offcanvas)` mobile = `ShSheet(side: .left)` | new |
| Menu header / nav / footer | `ShSidebarHeader/Content/Group/GroupLabel/Menu/MenuItem/MenuButton/MenuBadge/Footer` | new |
| Menu trigger | `ShSidebarTrigger` = `ShButton(ghost, icon)` + MorphIcon | new |
| Dot | `ShDot` (brand red 6 pt) | new (rename of PulseDotAdapter) |
| Stage text | Typography `p` (no component), `HiStageText` | custom text, tokens |
| Trace | `ShButton(link-like ghost, sm)` styled muted, with `MorphIcon` | existing Button variant |
| Composer | `ShInputGroup` + `ShTextarea` + addons | new |
| Mic / Send / Stop | `ShButton(default or ghost, icon-lg, pill)` | restyle; add `icon-lg`, pill |
| Attach menu | `ShDropdownMenu` with Plus-menu morph | new |
| Approval | `ShCard(outline)` is NOT used on Stage (zen); sentence + `ShButton(default)` + `ShButton(ghost)`; high risk `ShAlertDialog` or hold-to-confirm with `ShProgress` ring | new/rebuild |
| Citation marker | `ShBadge(outline, compact)` | new variant |
| Marker preview | `ShHoverCard` (Popover on touch) + `ShItem` | new |
| Sources line | `ShCollapsible` + `ShButton(ghost, sm)` + `ShAvatar` stack | new |
| Source list | `ShItemGroup` + `ShItem(sm, outline)` + `ItemMedia/Content/Title/Description/Actions` | new (replaces ShRow) |
| Source detail | `ShDrawer` + blockquote + `ShSeparator` + `ShButton` | new |
| Privacy | `ShBadge(secondary)`, `ShTable`, `ShAlertDialog` | new |
| Search | `ShCommand` | new |
| Date | `ShCalendar` in `ShDrawer` | new |
| Settings | `ShField*`, `ShItemGroup`, `ShSwitch`, `ShSelect`, `ShToggleGroup` | new |
| Language | `ShToggleGroup(outline, sm)` | new |
| Trust T0-T3 | `ShToggleGroup` or `ShSlider` (38) | new |
| Empty | `ShEmpty` + `EmptyContent` | fix |
| Toast | `Toaster` (add action) | extend |
| Tables / Charts | `ShTable`, `ShChart` + lieflat skin | new |
| Pairing | `ShInputOTP` + `ShDrawer` | new |
| Alerts | `ShAlert` | existing |
| Loading | `ShSkeleton`, `ShSpinner` | existing / new |
| Remove | `brand` variants of Button/Badge; `TextAction`; `StripTabRow`; `StripButton`; `SentenceRow`; `TrustList` | delete |

New Sh* list: Sidebar family, Sheet(side), InputGroup, DropdownMenu, HoverCard/Popover, Item family, Collapsible/Accordion, Drawer (custom handle), AlertDialog, Command, Calendar, Select, Toggle/ToggleGroup, ButtonGroup, Checkbox, Slider, Progress, Field family, InputOTP, Table, Chart, Spinner, Tooltip, Dot.

---

## 10. ASCII wireframes (428 x 926; 1 char ~ 7 pt; abbreviated)

First run
```
+--------------------------------------+
| (notch)                              |
|  [panel-left]                        |
|                                      |
|                                      |
|                                      |
|                                      |
|                                      |
|                                      |
|  Hi.                                 |  Stage 32/40
|  I keep what you tell me             |  Meta 13
|  on this phone.                      |
|                                      |
|  +--------------------------------+  |
|  | [+] Say or write anything  (mic)| |
|  +--------------------------------+  |
+--------------------------------------+
```
Typical home (returning)
```
|  [panel-left]                        |
|                                      |
|  (audio) Kept: voice, 0:42           |  Trace 15 muted
|                                      |
|                                      |
|                                      |
|  Good evening.                       |  Stage
|                                      |
|  +--------------------------------+  |
|  | [+] Say or write anything (mic)|  |
```
Typing
```
|  [panel-left](40%)                   |
|                                      |
|  Remind me to call Aria              |  your words = Stage
|  about the contract_                 |
|  +--------------------------------+  |
|  | [+] Remind me to call Aria  (^)|  |  send arrow
```
Recording, live transcript
```
|  [panel-left](off)                   |
|  (o) Listening . 0:07                |  dot pulses
|                                      |
|  I think the contract needs          |  Stage
|  another look before Friday and      |
|  I should ask Aria whether the       |
|  deadline [shimmering word]          |
|  |.|||.||..|||.||.|||.|.|             |  barcode level
|  +--------------------------------+  |
|  |             (square)           |  |
```
Ask answer, citations collapsed
```
|  [panel-left]                        |
|  (quote) You asked: where is the     |
|          contract?                   |
|                                      |
|  It is in your email note from       |
|  Monday[1]. Aria said the deadline   |
|  moved to Friday[2][3].              |
|                                      |
|  (o)(o)(o) 3 sources . on this phone v|
|  +--------------------------------+  |
```
Ask, expanded: see 5.2. Source preview: popover (5.2) and Drawer:
```
|  ------ (handle) ------              |
|  [VOICE]  30 NOV                     |
|  | "deadline moves to Friday"        |
|  ---------------------------------   |
|  [ Open original ]   Forget this note|
```
Approval waiting
```
|  [panel-left](o)                     |
|  (quote) You asked: where is...      |
|                                      |
|  Send the draft to                   |
|  Aria's agent?                       |
|  T1 . reply expected today           |
|                                      |
|  [ Approve ]   Deny                  |
|  +--------------------------------+  |
|  | (40%) ...                      |  |
```
Left menu open
```
|+-----------------------------+       |
|| (:)  Hi                [pen]|  ...   |  scrim over Stage
|| [s] Search memory           |       |
|| NOW                         |       |
|| [list-todo] Tasks      2    |       |
|| MEMORY                      |       |
|| Today / Calendar / Insights |       |
|| NETWORK  Agents             |       |
||-----------------------------|       |
|| Settings  [EN|中文]  Paired |       |
|+-----------------------------+       |
```
Memory (page, from menu)
```
|  [<] Memory                  [cal]   |
|  412 notes, 38 this week             |  title (conclusion)
|  VOICE   ||||||||||                  |  Rung Bars
|  NOTE    ||||||                      |
|  SHOT    |||                         |
|  ON THIS PHONE . UPDATED 21:04       |
|  Today                               |  Separator + label, accordion
|   (audio) Voice, 0:42        21:04   |  ShItem xs
|   (pen)   Remind me to call...       |
|  Yesterday  v  (collapsed, 6)        |
```
Settings
```
|  [<] Settings                        |
|  Language    ( EN | 中文 )            |
|  Speech      English (US)         v  |
|  Hi answers  DeepSeek                |
|  Privacy     Redact before asking [x]|
|  Network     Paired . 2 agents     > |
|  Storage     ||||||||.... 1.2 GB     |
|  Developer                         > |
```

---

## 11. Copy (English default; zh-Hans live)

| Key | English | 简体中文 |
|---|---|---|
| greeting.first | Hi. | 你好。 |
| greeting.first.sub | I keep what you tell me on this phone. | 你告诉我的内容只保存在这部手机上。 |
| greeting.evening | Good evening. | 晚上好。 |
| composer.placeholder | Say or write anything | 说点什么，或写下来 |
| listening | Listening | 正在听 |
| trace.kept.voice | Kept: voice, {d} | 已记下：语音，{d} |
| trace.kept.note | Kept: {t} | 已记下：{t} |
| trace.asked | You asked: {q} | 你问：{q} |
| thinking.1/2/3 | Searching memory / Reading {n} notes / Writing | 正在搜索记忆 / 正在阅读 {n} 条笔记 / 正在撰写 |
| sources | {n} sources . on this phone | {n} 个来源 . 保存在本机 |
| sources.private | {n} sources . {k} detail kept private | {n} 个来源 . {k} 项已隐去 |
| privacy.sent | What was sent | 发送了什么 |
| source.open | Open original | 打开原文 |
| source.forget | Forget this note | 忘掉这条笔记 |
| approve | Approve | 批准 |
| deny | Deny | 拒绝 |
| approval.q | Send the draft to {agent}? | 把草稿发给 {agent}？ |
| trace.approved | Approved: {t} | 已批准：{t} |
| trace.queued | Queued: {t} | 已排队：{t} |
| unpaired | Not paired with your network | 尚未连接你的网络 |
| unpaired.queued | Queued. It will go when you pair. | 已排队，连接后发出。 |
| pair | Pair | 连接 |
| offline | Offline. Will retry. | 已离线，稍后重试。 |
| offline.ask | Saved. I'll answer when you're back online. | 已保存，联网后回答。 |
| ask.fail | Couldn't reach DeepSeek. | 无法连接 DeepSeek。 |
| ask.fail.sub | Your question is saved. | 你的问题已保存。 |
| mic.off | Microphone is off. | 麦克风已关闭。 |
| menu.now / memory / network | Now / Memory / Network | 当下 / 记忆 / 网络 |
| menu.items | Tasks, Approvals, Today, Calendar, Insights, Agents, Settings | 任务、审批、今天、日历、洞察、代理、设置 |
| menu.search | Search memory | 搜索记忆 |
| menu.new | New note | 新笔记 |

No emoji. Dots written "." here stand for the middle dot character in UI copy.

---

## 12. Reuse map vs v3

Keep (engine, no change): `Packages/HiKit/**` (Vault, NoteStore, StreamEntry, HiBrain/Ask, PrivacyEngine, CommandHub, AppLanguage, SpeechLanguage, GreetingPolicy, ThreadTiers, MicGesture), `App/Sources/Speech/**`, `Session/NoteSession`, Debug fixtures and scenes (extend with new scenes), copy lint.

Change:
- `Thread/ThreadModel.swift`: map to a Stage model (`present`, `trace`) instead of rows; `promoteLast` removed; `ThreadTiers` reinterpreted as two levels. Keep mapping logic.
- `Composer/**`: restyle onto `ShInputGroup` and `ShButton`; mirror text into Stage while typing.
- `Shell/**`: root becomes `ShSidebarProvider` + Inset.
- `Strip/StripPager`: reuse its window-level pan and mic lock, flip sign (rightward opens), left zone; rename to `MenuPan`. Update `StripTargets` and tests.
- HiDesign `Icons/MorphIcon`: Procrustes alignment, cost pairing, new icons per A02 3.4.
- HiDesign `Motion/Motion.swift`: add tokens and the transitions listed in section 8.
- `lint-containers.sh`: retire or rewrite (it forbids primitives shadcn needs).

Delete: `StripView`, right-edge handle, `StripTabRow`, `StripButton`, `TextAction`, `SentenceRow`, `TrustList`, v3 `ApprovalBlock`, `WaitingBar` (duplicate approval, A03), "Earlier" summary row, `WaveformUnderline` (replace by barcode level), `ShButtonVariant.brand` and `ShBadgeVariant.brand`, `panelRight` icon.

Add: all items in section 9; `HiStageText`, `HiTrace`, `MenuPan`, `HiChart*`.

---

## 13. Risks and on-device checks

| Risk | Mitigation / check |
|---|---|
| Trace-only history feels like data loss | Trace always taps into Memory at the entry; check first-time users find the past without help (no more than 10 s). |
| Rightward drag on Stage conflicts with Stage scroll or text selection | Strict angle test (< 34 deg), 10 pt slop; edge zone always works; verify on a long answer. |
| Edge 28 pt vs iOS back swipe in pushed pages | Menu opens from root only; verify no double trigger from Memory page. |
| Bottom-anchored Stage and keyboard (iPhone 13 Pro Max, keyboard ~ 336 pt) | Stage must shrink; verify 5-line composer + 8-line Stage fit with keyboard; Stage scrolls. |
| Live transcript at 32 pt: long dictation overflows | Auto step 32 > 28 > 24 at char thresholds; top fade mask; verify 60 s dictation. |
| Blur on small elements, many markers streaming on 13 Pro Max | Blur only on <= 2 elements per frame; Instruments Core Animation at 60 fps; Reduce Motion path tested. |
| Dimmed composer during approval frustrates | Mic remains active; verify voice "approve/deny" or add Deny reachable quickly. |
| Approval displacing an answer the user is reading | The answer demotes to the Trace and reopens on tap; consider a 3 s grace if the user is scrolling the Stage (check usability). |
| Citation relevance gauge has no data (A03: no score) | Ship without gauge until `CitationModel` gets a score; layout reserves no space (hidden if nil). |
| Chart/table gestures steal menu pan | Charts only on menu pages (not root); table horizontal scroll claims pan; verify. |
| shadcn "strict" for system pickers | Documented exceptions (A02 4.2): permissions, PhotosPicker, share sheet, keyboard. |
| Brand red leakage | Visual lint: red allowed only on logo, recording dot, unread dot. |
| Greyscale muted #737373 on small 13 pt text | Contrast 4.7:1; verify in sunlight and in dark mode. |
| Haptics overuse | One light haptic on commit and mic engage/release only (P13); test off in Low Power mode. |
| Licence (lieflat PolyForm NC) | No code copied; credit in notices (A02 0.8). |

On-device checklist (iPhone 13 Pro Max): first-run empty screen count = 3 elements; open menu with edge swipe within 5 s unaided; 20-turn history shows Stage + 1 Trace; 3-source answer adds exactly one line; marker popover opens within 150 ms, no clipping at right gutter; recording 60 s transcript stays inside Stage; approval arrival during answer; airplane mode Ask; unpaired task text says Queued; Reduce Motion on/off; Dynamic Type up to AX1 (Stage scales, Trace stays <= 1 line); VoiceOver reads Trace then Stage; dark mode; zh-Hans live switch with no layout break (CJK 32 pt wrapping).
