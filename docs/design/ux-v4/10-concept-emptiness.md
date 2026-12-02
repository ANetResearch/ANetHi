# ANet Hi UX v4, Concept A: "Ma" (Emptiness as the interface)

Status: concept v1 | 2026-12-02 | Docs only, no code changed.
Angle: re-base on negative space. The page is mostly empty paper; the present exchange sits at the optical centre in large type; the past recedes into a small typographic index that you pull down; shadcn components are used sparsely and quietly.
Master: Naoto Fukasawa (primary: behaviour first, design that dissolves into the act). Kenya Hara (secondary: emptiness as a vessel, the margin around the task). Yugo Nakamura (motion supplement). "P#" below refers to the 14 principles in `01-master.md` section 4. "C#" are this concept's own principles.
Aesthetic references: `02-aesthetic-references.md` (lieflat-charts, transitions.dev, morphicons, shadcn new-york-v4 neutral). Hard rules: no emoji; brand red only for the ANet smiley, the recording dot and the unread dot; English default, zh-Hans live switch.

---

## 1. Core idea and principles

### 1.1 Core idea
Hi is one sheet of paper with one thing written on it. At any moment the sheet carries exactly one **Stage**: the sentence the user just said, or Hi's answer, or the approval being asked. Everything else is either a hairline-quiet trace (the exchange just before), a numbered index you pull down (the older past), or lives behind the left menu. The composer is the only permanent object, and it is a single line.

Fukasawa: the interface should be what the body already does, then disappear (P1, P4). Hara: the emptiness is not "no content yet", it is the vessel that makes the next utterance possible (P6). So v4 treats blank space as a deliverable: at rest, at least 55% of the screen is background (measured, see C2).

### 1.2 Eight testable principles

| # | Principle | Master link | Test |
| --- | --- | --- | --- |
| C1 | **One layer.** The screen has exactly one primary element (the Stage). Anything else is secondary (muted, 13 pt) or absent. | P4, Fukasawa "design that dissolves into the act" | Screenshot at any state: count elements at 100% foreground and size >= 17 pt. Must be 1 (the composer text while typing counts as that one, and then the Stage dims). |
| C2 | **Sixty percent paper.** At rest, background pixels (excluding the composer) are >= 55% of the area; margins are 28 pt; no card, chip, stat, or suggestion fills the space. | P6, Hara "because it is empty there is possibility" | Pixel-ratio check on `final/` screenshots of first run and returning states. |
| C3 | **Optical centre, size follows length.** The Stage block is centred on 43% of screen height (not 50%); type size steps down as the text grows (32, 24, 18) so a long answer never fills the page edge-to-edge until it must. | P4, P7; Hara "margin around the task" | Blank-top ratio on the three length bands; centre of mass within +/- 24 pt of y = 398 for short text. |
| C4 | **The past is an index, not a scroll.** One trace line (the exchange just before) plus a pull-down numbered index. No scrolling backlog on the home page. | P5, Super Normal "history as wear, not label" | After 20 turns the home screen shows the Stage + at most 1 trace line. Index reachable in <= 1 gesture. |
| C5 | **Swipe right anywhere opens the menu on the left.** A rightward drag that starts anywhere on the Stage area (or the 24 pt edge) opens a 288 pt left panel. No right-side strip exists. | P1, P3, Fukasawa "unconscious movements" | First-time tester opens it within 5 s with no hint. View-tree grep: no right-edge pager. |
| C6 | **Citations are footnotes.** Inline markers are small mono superscript squares; the source list is a single quiet line until opened; each source is a shadcn Item. | P9, P7 | Answer with 3 sources adds exactly 1 muted line below the text (the source rail) until tapped; zero "[1] [2]" rows, zero caption links. |
| C7 | **Weight, not decoration; failure is ordinary.** Hierarchy comes from size and foreground/muted only. No underline, no coloured text, no red banners. A failure is a normal Stage line with one verb. | P7, P12 | Desaturate + remove bold: hierarchy still reads. Kill network/mic permission: user words intact, one line, no alert. |
| C8 | **Every motion has a cause.** Each transition is tied to a user act (drag, release, send) and uses one transitions.dev item. No idle loops except the recording dot and the shimmer on a pending word. | P11, Nakamura | Motion table in section 8 has a "cause" column with no blanks. |

---

## 2. Home screen (428 x 926 pt, iPhone 13 Pro Max, notch)

### 2.1 Exact layout (portrait, keyboard closed)

Safe area: top 47, bottom 34. Side gutter 28 pt for content, 16 pt for chrome (top bar and composer).

| Zone | y range (pt) | Content | shadcn |
| --- | --- | --- | --- |
| Status bar | 0-47 | system | n/a |
| Top bar | 47-91 (44) | leading: `panel-left` icon button, 44x44 hit area, visual size-9 ghost, x = 8-52. Trailing: empty (reserved for nothing, P3). Centre: empty. | `Button` ghost `icon` + `SidebarTrigger` role |
| Trace slot | 99-119 (20) | tier-2 trace line: one line, Geist 13/18, muted-foreground, truncated tail; trailing mono count "· 7 earlier". Hidden when there is nothing before. | plain text; `Button` ghost sm hit target |
| Stage zone | 128-820 | Stage block, vertically centred on y = 398 (43% of 926). Max height 520 pt, then top-anchored at y = 140 and the block scrolls internally. Width 372 (x 28-400). | Typography, `Item`, `Card`-less |
| Composer | 828-884 (56), bottom margin 42 | `InputGroup`: addon-start `plus` (attach), textarea, addon-end mic / send. x 16-412. Radius xl 14, border, `shadow-xs`, bg-background. | `InputGroup`, `Button` ghost icon-lg, `Button` default icon |
| Home indicator | 892-926 | system | n/a |

No pager dots, no tab bar, no right handle, no Hi logo on the page (P14: the smiley appears once, in the menu header).

### 2.2 Type scale (Geist, Geist Mono bundled)

| Role | Font | Size / leading | Weight | Tracking | Colour |
| --- | --- | --- | --- | --- | --- |
| Stage, short (<= 90 chars) | Geist | 32 / 40 | 500 | -0.02em | foreground |
| Stage, medium (91-320 chars) | Geist | 24 / 34 | 400 | -0.01em | foreground |
| Stage, long (> 320 chars) | Geist | 18 / 28 | 400 | 0 | foreground (scrolls) |
| Echo of what the user said (above an answer) | Geist | 17 / 26 | 400 | 0 | muted-foreground |
| Trace line (tier 2) | Geist | 13 / 18 | 400 | 0 | muted-foreground |
| Receipt / label | Geist Mono | 11 / 14, uppercase | 500 | +0.08em | muted-foreground |
| Composer text | Geist | 17 / 24 | 400 | 0 | foreground; placeholder muted-foreground |
| Button text | Geist | 14 / 20 | 500 | 0 | per variant |
| Sidebar item | Geist | 15 / 20 | 400 (active 500) | 0 | per sidebar tokens |
| Citation marker | Geist Mono | 10 / 10 | 600 | 0 | foreground |
| Numbers (counts, dates) | Geist Mono, tabular | as role | 500 | 0 | muted-foreground |

Why one size jump only (C1, P7): the Stage is the only large type on the screen. Contrast ladder: foreground #0A0A0A, muted-foreground #737373 (4.7:1 on white; fixes v3's sub-4.5:1 greys). Dynamic Type: Stage scales up to AX2, then stops growing and scrolls; trace line and labels cap at AX1.

### 2.3 States (what Hi says)

Hi's voice: short, plain, no exclamation marks, no emoji, no "tap here" (P2). The Stage text is Hi's or the user's, never a UI instruction.

| State | Stage | Trace slot | Other | Composer |
| --- | --- | --- | --- | --- |
| **First run** | "Hi." (32/40, 500). Below, 17/26 muted: "Everything you tell me stays on this phone." | empty | Nothing else. No suggestions. No tour. | Placeholder "Say something". Mic is the right addon. |
| **Returning, no recent exchange** (> 10 min idle or fresh launch) | Greeting from `GreetingPolicy`: "Good evening." (32/40). | Trace of the last exchange, e.g. "You asked about the router · 7 earlier" | If tasks await: one muted 17/26 line "2 tasks are waiting." (tap opens Tasks) | Placeholder "Say something" |
| **Mid-conversation** | Last exchange: user's echo (17 muted) above, Hi's answer (24/34) below, source rail below that (13). | The exchange before that, one line | Receipt mono "ASKED 21:04" only if the answer is > 1 min old (otherwise nothing) | Placeholder "Ask or add" |
| **After a capture** | The captured content itself (typed text, transcript, or thumbnail) at Stage size, not "Kept." as a hero. Under it mono receipt with `check` icon: "KEPT 21:04 · ON THIS PHONE". | prior exchange | Receipt holds 8 s then dims to 50% and stays | Placeholder "Say something" |
| **Waiting approval** | The approval (section 4.4): sentence at 24/34, two buttons below. | exchange before | Sidebar trigger shows brand-red unread dot (ShDot 8 pt) | Composer dimmed to 60%, still usable |
| **Offline** | Capture still works (on-device): Stage behaves normally. If the user asks: Stage = "I can't reach the model right now. Your question is kept." (muted-foreground, 24/34) + `Button` outline sm "Ask again" | normal | No banner. Mono receipt "OFFLINE" `cloud-off` icon appears in the receipt slot only while offline. | Normal |
| **Unpaired** | Capture and Ask unaffected. A command: Stage = the task title + muted "Queued. Not sent, no agent is paired." + `Button` outline sm "Pair". Never says "sent". | normal | Drawer footer pairing Item shows "Not paired" | Normal |

Rest rule (return to rest): the Stage holds until (a) the user acts, or (b) 10 minutes idle, or (c) app returns from background after > 10 minutes. On rest, the exchange is demoted to the trace slot and the Stage shows the greeting only. This makes "now" always mean now.

---

## 3. History policy

Three tiers plus two non-tiers.

| Tier | Name | Where | Weight |
| --- | --- | --- | --- |
| 1 | **Stage** (primary) | optical centre | foreground, 32/24/18 |
| 2 | **Trace** (secondary) | one line in the trace slot, y 99 | 13/18 muted, 1 line |
| 3 | **Index** (collapsed) | pull-down sheet, one line per turn | 15/22, muted + mono time |
| 4 | **Memory** (hidden from home) | Memory page via the menu; full detail, search, charts | full |
| 5 | **Never shown** | diagnostics only in Settings > Developer | n/a |

Rendering of each tier:
- **Stage**: only the live or just-finished item. Full text, full sources rail, actions available.
- **Trace**: `<kind icon 14> <first ~44 chars of the question or note>` + `· N earlier`. Tap or pull down opens the Index.
- **Index**: `ShSheet(side: .top)` (shadcn Sheet, top) covering 62% height. A `Command`-styled list grouped by day: day label = `Separator` with centred 11 mono uppercase text (shadcn Typography small); row = 44 pt tall, left mono time 11, middle one line 15/22 truncated, right trailing state word 11 mono ("DONE", "DENIED"). Tapping a row closes the Index and **recalls** that item onto the Stage (tagged mono "RECALLED 18:22", plus a ghost `Button` sm "Now" with `arrow-down-to-line` at the trace slot to return). Drag the Index up to dismiss.
- **Memory**: full thread by day, Accordion-collapsed per day, Command search at top, lieflat charts header (section 7).

Item-kind table (every kind from the v3 audit):

| Item kind | Default tier on arrival | After it is superseded | Rendering at Stage | Rendering in trace / index | Reach the hidden past |
| --- | --- | --- | --- | --- | --- |
| Typed note | Stage | Trace | Text at Stage size + KEPT receipt | `pen-line` + first words | Index, Memory |
| Voice note | Stage | Trace | Final transcript at Stage size + mono "0:14" + KEPT | `audio-lines` + first words + mono duration | Index, Memory (audio plays in Item sheet) |
| Screenshot | Stage | Trace | Thumbnail (rounded-md, max 372x300, `AspectRatio`) + one-line caption | `scan-text` + "Screenshot" + time | Index, Memory |
| Photo | Stage | Trace | Thumbnail as above | `camera` + "Photo" | Index, Memory |
| Show & Tell | Stage | Trace | Thumbnail + transcript below (24/34) | `screen-share` + first words | Index, Memory |
| Shared item / link | Stage | Trace | Title (Stage size) + mono domain | `link` + title | Index, Memory |
| Paste | Stage | Trace | Pasted text clamped at 6 lines + "Show all" ghost sm | `clipboard-paste` + first words | Index, Memory |
| Ask question | Stage (as echo, 17 muted) | Trace as "You asked: ..." | Echo above the answer | `message-square-text` + question | Index, Memory |
| Ask answer | Stage | Collapsed with its question (one Index row) | Streaming text, markers, source rail | Hidden inside its question row; opens on recall | Index recall |
| Citation list | Collapsed under answer (rail) | Same | One rail line; expands to Items | Not separately listed | Rail |
| Privacy line | Badge inside the rail (secondary) | Same | `Badge outline` "Redacted 3" | Hidden | Rail > "What was sent" table |
| Hi acknowledgement "Kept." | **Hidden** as text. Replaced by the KEPT mono receipt (`check`) | Gone | Receipt 11 mono | Not listed | n/a |
| Greeting | Stage only at rest | Gone (never persisted into history) | 32/40 | Not listed | n/a |
| Day marker | Hidden on home | n/a | none | Index group label; Memory section header | Index, Memory |
| Command draft | Stage | Trace | Title + "Not sent yet" + Send / Discard buttons | `list-todo` + title + "DRAFT" | Tasks page |
| Command queued (unpaired) | Stage | Trace | Title + "Queued. Not sent, no agent is paired." + `Pair` button | `hourglass` + title + "QUEUED" | Tasks page |
| Command sent / running | Trace (not Stage unless just issued) | Index row "RUNNING" | One line `loader-circle` + title; tap opens task Drawer | trace + index | Tasks page |
| Command step progress | **Hidden** on home | n/a | none (only inside task Drawer, as a Tick Gauge + step Items) | none | Task Drawer |
| Command done | One-word receipt in trace: "Done" | Index "DONE" | Success check 10 on the receipt only | `circle-check` + title + "DONE" | Tasks page |
| Command failed | Stage if it just happened, otherwise trace | Index "FAILED" | Title + muted reason (1 line) + `Retry` button outline sm | `circle-alert` + title + "FAILED" | Tasks page |
| Approval pending (low risk) | Stage (always preempts) | n/a | Section 4.4 | Not listed until resolved | Tasks page > Approvals |
| Approval pending (high risk) | Stage (preempts) with hold-to-confirm | n/a | Section 4.4 | same | same |
| Approval approved / denied | One-word receipt in trace | Index "APPROVED"/"DENIED" | mono receipt | `shield-check` + title + word | Tasks page |
| Approval expired | Trace "Expired" | Index "EXPIRED" | muted one line | listed | Tasks page |
| Trust change | **Hidden** | Index (one row, "Trust T1 for Mac mini") | none | row | Agents page |
| Pairing events | **Hidden** | Hidden | toast only (shadcn Sonner, 1 line) | none | Agents page |
| Permission prompt | System prompt, then nothing on screen | n/a | none | none | n/a |
| Error / offline notice | Folded into the Stage line it belongs to (section 2.3) | Trace | One muted line | Trace only | none |
| Language change | **Hidden** | n/a | text swaps live | none | n/a |
| Undo / delete | Toast (Sonner) with action "Undo" for 6 s | n/a | none | removed from index | n/a |
| Deleted source (citation target gone) | n/a | n/a | rail Item reads "Deleted note" muted, no link | n/a | n/a |
| Debug / diagnostics | **Never shown** | | | | Settings > Developer |

Target: after 20 turns the first screen shows 1 Stage + 1 trace line. Everything else needs one pull-down.

---

## 4. Current-task focus

Mechanism (Fukasawa P4, P10): the layer the user is acting on becomes the Stage; the previous Stage fades to the trace slot. The screen is never a scrolling log.

### 4.1 Typing
- On focus, the keyboard rises; the composer rides up with it (system keyboard layout). The Stage block lifts by half the keyboard inset so its centre stays at the new visual midpoint of the free area; it dims to 40% foreground (Text states swap 04 style cross-fade, 150 ms) so the composer text is the single primary (C1).
- Trace slot hides while the keyboard is up (Texts-reveal returns it on dismiss).
- Composer grows up to 6 lines, then scrolls internally. Send button (`arrow-up`) appears in the end addon only when text is non-empty (mic morphs to `arrow-up` through `MorphIcon`).
- Intent is not shown as chips (v3 `IntentLine` removed). If text looks like a question, the placeholder stays "Ask or add" and the send glyph is the same; Hi decides Ask vs note by `HiBrain`, shown after sending as the echo/receipt. (P8: decide for the user.)
- Send: text lifts out of the composer 12 pt with blur 2 (Input clear dissolve 13) while it Texts-reveals as the echo on the Stage.

### 4.2 Recording (live transcript)
- Press and hold mic (or tap-to-lock via `MicGesture`). The composer's textarea region is replaced by the barcode-style level line (lieflat L3 skin). The Stage cross-fades out (blur 2, 250 ms); the **live transcript becomes the Stage** at 32/40 foreground, streaming word by word (Streaming text 30), last pending word in shimmer (15). Top-centre mono "0:07" with the brand-red recording dot (the one allowed red dot, pulsing 1 s). Menu trigger stays; edge pan is locked (existing mic pager lock).
- Release: transcript holds 400 ms, mic morphs `square` to `mic`, the transcript stays as the Stage with the KEPT receipt. Swipe-away on the composer while holding cancels (receipt "DISCARDED", Undo toast).
- Transcript language follows `SpeechLanguage`; a mono 11 label "EN" at the Stage top-right is the only language hint; tapping it is not an action (switching lives in the menu).

### 4.3 Asking (streaming answer)
- After send, the echo (17/26 muted, 1 line, truncated) sits above; below it a single status line at Stage-medium size 24/34 foreground with Thinking states 28 + shimmer 15: "Searching memory" then "Reading 3 notes" then "Writing". Nothing else on screen. (P10: one quiet indicator in the response position.)
- First token: status line swaps out (Text states swap 04), the answer streams (Streaming text 30: word gap 60 ms, fade 350, blur 1). Type size is chosen by length once the stream ends; during streaming it uses 24/34 and, if the final length band differs, steps once at the end (Card resize 01, 300 ms) so the text does not jitter mid-stream.
- When done: markers are already inline (they fade in with their word); the **source rail** fades in below (Texts reveal 18); the composer returns to normal.
- If the user starts typing or recording mid-stream, the stream stops (partial answer kept, "Stopped" mono receipt) and the new input takes the Stage.

### 4.4 Deciding an approval
- An approval preempts the Stage. Sentence at 24/34: "Run the build on Mac mini?" under it muted 17/26: what exactly ("Runs `make release` in anet-ios. Reads the repo, writes build/.") and a `Badge outline` "T1".
- Low risk: two buttons in a row, left-aligned: `Button` default "Approve" and `Button` ghost "Deny" (both h-9 default size, 14 medium). No underlines (kills v3 `TextAction`).
- High risk: one `Button` default "Hold to approve" with a `Progress` ring (hold 1.2 s, haptic ramp), and `Button` ghost "Deny". Hold-to-confirm replaces AlertDialog for approvals; `AlertDialog` is only for destructive data actions (forget memory).
- Resolved: Stage shows the one-word result ("Approved." 32/40) for 1.2 s with Success check 10, then drops to trace as "Approved: Run the build · DONE". Waiting bar from v3 is deleted (duplicate).
- Multiple approvals: the most urgent one is the Stage; others become the trace line "+2 more waiting" which opens Tasks > Approvals.

### 4.5 Return to rest
Any Stage settles after the rest rule (2.3). Mechanism: Stage content moves up 12 pt, fades with blur 2 (Texts reveal reversed, 250 ms) into the trace slot; the greeting fades in at the optical centre. The movement is caused by time and is the only time-driven transition, kept silent (no haptic).

---

## 5. Ask answers and citations

### 5.1 Design
Fukasawa P9 + Hara: citations are footnotes; the answer is plain typography with no card, no bubble.

**Inline marker.** After the cited clause, a small superscript square: 15x15 pt, radius 5 (shadcn `rounded-sm` scaled), 0.5 pt `border`, Geist Mono 10/600 numeral, raised 6 pt from baseline, 3 pt left margin. Touch hit area 32x32 via padding. Never underlined, never coloured. Repeated citation of the same source reuses its number.

**Marker tap/long-press = preview.** The marker morphs into a shadcn `HoverCard`/`Popover` (width 288): origin at the marker, radius 5 to 12, scale .98 to 1, travels 160 ms between markers (Tooltip 17 semantics). Contents: kind icon (16), title (14/500), mono date (11 muted), 2-line snippet (13/18 muted, with the matched phrase in foreground, no highlight colour), footer ghost `Button` sm "Open note" with `arrow-up-right`. Tapping outside closes (close 50 ms).

**Source rail (collapsed).** One line under the answer, 13/18, muted: AvatarGroup-style stack of up to 3 kind icons in 20 pt circles (`-space-x-1.5`, `ring-2 ring-background`, border, bg-muted), then "3 notes", then trailing `Badge outline` with `shield-check` + "Redacted 3" (only when something was redacted), then `chevron-down` (morphs to `chevron-up`). It is a shadcn `Collapsible` trigger (ghost sm, no background).
Deviation note: P9 asked for zero extra lines; the rail is one line and is the only home for the privacy badge and the sources, so the answer stays clean. If the owner prefers pure footnotes, the rail can be removed and the list opened by the first marker (open decision in section 13).

**Source list (expanded).** Accordion 21 (250 ms, inner blur 2). A shadcn `ItemGroup` with `ItemSeparator` hairlines between `Item size="sm"` rows (no box, no card):
- `ItemMedia variant="icon"` (32x32, border, rounded-sm, bg-muted) with kind icon; for screenshot/photo `variant="image"` thumbnail 32x32 rounded-sm.
- `ItemContent`: `ItemTitle` 14/500 (note title or first words), `ItemDescription` 13/18 muted line-clamp-2 (snippet).
- Trailing: mono 11 date; below it a 5-tick micro gauge (lieflat F11 mini) **if** `HiBrain` returns a rank (not in v3 data; otherwise the numeral index "1" in a 15 pt square, same as the marker, so marker and row match visually).
- Row tap opens the Citation Drawer.

**Citation Drawer (full detail).** Bottom `Drawer` (shadcn vaul style): header kind `Badge`, title, mono date + source app; body blockquote (`border-l-2 pl-4`, 17/26) with the exact excerpt; thumbnail `AspectRatio` for visual notes; footer `Button` outline "Open in Memory" and ghost "Close". Deleted note: `Empty` compact "This note was deleted."

**Privacy detail.** Tapping the "Redacted 3" badge opens a Drawer: title "What was sent", `Table` in lieflat skin (section 7): columns Field, Sent as, State (3 cols max). Footer caption mono "ON THIS PHONE · 21:04". Blocked count (stored in `AskRecord`, never shown in v3) appears as a second badge "Blocked 1" when > 0.

### 5.2 Wireframes (English)

Collapsed (default after streaming ends):
```
 ┌──────────────────────────────────────────┐
 │ [panel-left]                              │
 │ You asked about the router · 7 earlier    │  trace 13 muted
 │                                           │
 │                                           │
 │  What did I decide about the router?      │  echo 17 muted
 │                                           │
 │  You chose the Ubiquiti model¹ because    │  answer 24/34
 │  the old one dropped Wi-Fi twice², and    │
 │  you set a budget of 300.³                │
 │                                           │
 │  (o)(o)(o) 3 notes   [shield Redacted 3] v│  rail 13 muted
 │                                           │
 │                                           │
 │ ┌───────────────────────────────────────┐ │
 │ │ [+]  Ask or add                  [mic]│ │
 │ └───────────────────────────────────────┘ │
 └──────────────────────────────────────────┘
```
Expanded:
```
 │  you set a budget of 300.³                │
 │                                           │
 │  (o)(o)(o) 3 notes   [shield Redacted 3] ^│
 │  ───────────────────────────────────────  │
 │  [pen]  Router shortlist            Nov 14│
 │         Ubiquiti beats the rest on...     │
 │  ───────────────────────────────────────  │
 │  [mic]  Voice note, 0:42            Nov 20│
 │         the old one dropped Wi-Fi twice...│
 │  ───────────────────────────────────────  │
 │  [img]  Screenshot, price page      Nov 21│
 │         300 total including the switch... │
```
Preview (marker tapped):
```
 │  You chose the Ubiquiti model¹ because    │
 │            ┌────────────────────────┐     │
 │            │ [pen] Router shortlist │     │
 │            │ NOV 14                 │     │
 │            │ "...Ubiquiti beats the │     │
 │            │ rest on range and..."  │     │
 │            │ Open note ↗            │     │
 │            └────────────────────────┘     │
```

---

## 6. Left menu (swipe right)

Fukasawa P1/P3: use the movement the thumb already makes; the panel is the only chrome.

### 6.1 Gesture spec
- **Open:** rightward pan that starts anywhere on the Stage zone or the 24 pt leading edge. Recognition: horizontal travel >= 10 pt with |dx| > 1.5 |dy| (otherwise the vertical Index pull-down wins).
- **Ignored when:** composer is focused, mic is held (existing pager lock), a text selection or context action is active, the touch begins on a horizontally scrollable view (thumbnail carousel, chart, table) unless it starts in the 24 pt edge, or any sheet is presented.
- **Follow:** panel `translateX = -288 + dx` 1:1 (shadcn Sheet left, 18 rem mobile width 288 pt). Scrim `black/50 * progress`. Stage does not move (overlay, not push; avoids Thread re-layout). Trigger icon morphs `panel-left` to `panel-left-close` driven by `progress` (`MorphIconFrame`).
- **Commit:** progress > 0.35 or velocity > 400 pt/s; release uses `Motion.snappy` spring seeded with release velocity.
- **Rubber band:** dragging past 288 pt resists at 0.3x; dragging an open panel left past 0 resists likewise.
- **Haptics:** `.selection` light tick when progress crosses the commit threshold (in either direction); `.soft` impact on settle open. None on close.
- **Close:** drag left, tap scrim, tap outside, or choose a destination. Hardware: Escape on iPad keyboard.
- **Reduce Motion:** no parallax or blur; panel appears with a 150 ms fade, still gesture-follow on drag.

### 6.2 Sidebar anatomy (shadcn Sidebar, side left, offcanvas, rendered in a Sheet on mobile)

```
 ┌──────────────────────────┐ 288 wide
 │ (smiley) Hi        [panel-left-close]│  SidebarHeader  (logo red = allowed)
 │                          │
 │ [house]      Now         │  SidebarMenuButton isActive
 │ [book-open-text] Memory  │
 │ [list-checks]  Tasks   2 │  SidebarMenuBadge + ShDot if unread
 │ [bot]        Agents      │
 │                          │
 │                          │  (blank, C2)
 │                          │
 │ ──────────────────────── │  SidebarSeparator
 │ [settings]   Settings    │
 │ [languages]  [EN | 中文] │  ToggleGroup outline sm (live switch)
 │ [wifi] Paired · Mac mini │  Item size xs, muted
 └──────────────────────────┘
```
- Four nav items, one footer group. No history lists in the menu (zen rule). Items 36 pt visual, 44 pt hit target, icon 16 pt, text 15.
- Tokens: `--sidebar` #FAFAFA / #171717, `--sidebar-accent` #F5F5F5 / #262626, `--sidebar-border`, `--sidebar-ring`; `--sidebar-primary` stays neutral (override stock blue).
- "Now" is Home (the Stage). "Memory" opens the Memory page, which carries search (Command) and the date picker (Calendar in a Drawer), not the menu.
- Each destination is a **sibling page**, not a pushed one: the top-bar trigger remains on all four pages and the right-swipe works on all of them, so the user never needs an edge-back. Deeper content (a task, an agent, a day entry, a source) opens in a bottom `Drawer`, so no navigation stack conflicts with the left edge.
- Page change uses Page side-by-side 08 (250 ms, 8 pt nudge, blur 3), direction by menu order. The menu closes first (panel 350 ms close timing) and the new page starts at 150 ms into the close.

### 6.3 Conflicts and resolutions

| Conflict | Resolution |
| --- | --- |
| iOS system back-swipe | No `NavigationStack`; nothing to pop. The 24 pt edge belongs to the drawer. |
| Index pull-down vs menu | Direction lock: first 10 pt decides axis. |
| Horizontal scroll in charts, tables, thumbnails | Pan inside them wins unless it starts in the 24 pt edge; charts use `chartXSelection` on press-and-hold, not drag. |
| Hold-to-confirm, hold-to-talk | Lock the pager while any hold gesture is active (same lock as mic). |
| Text selection handles | Pager disabled while selection active. |
| Control Center / Notification Center | Start from the top; the drawer reads touches from y > 60 only. |
| iPad keyboard | Cmd+B toggles; Esc closes. |
| Muscle memory from v3 right strip | None kept. Swipe left on the Stage does nothing (reserved). |

---

## 7. Charts and tables (lieflat skin on shadcn Chart/Table)

Rules (from `02` section 1): greys only (ladder neutral-950 to 200, darkest = most important), hairline 0.5 pt grid, capsule bar ends, conclusion-style titles, four-piece card (Title, subtitle with legend, chart, ALL-CAPS source line), numbers Geist Mono tabular, `ShChart` wrapper over Swift Charts, Canvas for rung bars and tick gauges. No chart appears on Home (C1, C2). They live one level in.

| Where | Data | Form | Title (conclusion) | Source line |
| --- | --- | --- | --- | --- |
| Memory page header | notes by kind | Rung Bars F1 (one rung = 10 notes) | "412 notes, 38 this week" | ON THIS PHONE · UPDATED 21:04 |
| Memory page, below | captures per day, 30 days | Hairline Line F2 (hollow dot weekends) | "Busiest on Tuesdays" | ON THIS PHONE |
| Memory date picker | days with notes | Calendar Heat L17 mini (dot below the day number) | n/a | n/a |
| Weekly digest (Memory > This week, Drawer) | 7 day counts, top kinds, tasks done | Rung Bars + hero number (Number pop-in 02) | "You kept 38 things this week" | ON THIS PHONE |
| What was sent (Ask privacy badge) | field, sent as, state | `ShTable` | "3 things changed before sending" | REDACTED ON THIS PHONE · 21:04 |
| Task Drawer | steps with state/time | `ItemGroup` of `Item xs`; progress as Tick Gauge F11 | "4 of 6 steps done" | ELAPSED 02:14 |
| Tasks page | done/failed per week | Paired Rungs F7 | "12 done, 1 failed this month" | n/a |
| Agents page | agent, trust, last seen, queue | `ShTable` compact (3 cols: Agent, Trust T-ticks, Seen) | "2 agents, 1 online" | PAIRED DEVICES |
| Settings > Storage | audio/photos/screens/text | Stacked Rungs F7 + Tick Gauge total | "1.2 GB on this phone" | ON THIS PHONE |
| Settings > Developer | Ask latency/tokens | Hairline Line | "Median 2.1 s" | LAST 20 ASKS |
| Model/index progress | 0-100% | Tick Gauge F11 | n/a | n/a |
| Voice level in composer | amplitude | Barcode ticks (L3) hairline, ink 0.9 (fixes v3's sign-flipped zigzag) | n/a | n/a |

Table skin (`ShTable`): no card, no zebra; header 11 mono uppercase muted; 0.5 pt `border` under header and between rows; row min 44 pt; numbers right-aligned Geist Mono; max 3 columns at 428 pt; row selected `bg-muted`. Empty = shadcn `Empty` with the skeleton axis at 40% ink. Reveal: first draw 500 ms smooth-out, bars stagger 40 ms, line via trim; replay on tap; Reduce Motion = instant.

---

## 8. Motion catalogue (transitions.dev)

All via `Motion.animate`/`.motion` so Reduce Motion degrades. Cause column satisfies C8.

| Interaction | Cause | transitions.dev item | Duration / curve | Reduce Motion |
| --- | --- | --- | --- | --- |
| Menu open/close | drag/tap | Panel reveal 07 (X axis) + Modal scrim 06 | open 400 / close 350 smooth-out; scrim 250/150; drag-follow 1:1; release spring snappy | 150 ms fade |
| Page change | menu item tap | Page side-by-side 08 | 250 slide + 250 fade, 8 pt, blur 3 | cross-fade 150 |
| Stage change (new exchange) | send/capture | Texts reveal 18 | 500, 12 pt, stagger 40, blur 3 | opacity 150 |
| Stage to trace (rest) | idle timer | Texts reveal reversed | 250, 12 pt up, blur 2 | opacity 150 |
| Send handoff | tap send | Input clear dissolve 13 | 400 out, 12 pt fly, blur 2 | instant clear |
| Waiting for Ask | send | Thinking states 28 + Shimmer 15 | hold 2000, swap 150, gap 50, 8 pt, blur 2; shimmer 2000 linear | static text |
| Answer streaming | first token | Streaming text 30 | word gap 60, fade 350, blur 1 | whole answer fades 150 |
| Size step at end of stream | stream end | Card resize 01 | 300 smooth-out | instant |
| Live transcript | speech | Streaming text 30 + Shimmer 15 on pending word | as above | plain |
| Recording dot | mic hold | Skeleton pulse 14 values (1000 ms, min .5) | loop only while recording | solid dot |
| Text status swap ("Listening", "Offline") | state change | Text states swap 04 | 150, 4 pt, blur 2 | instant |
| Citation marker preview | tap | Tooltip 17 / HoverCard | in 150 (scale .98, delay 80), out 50, travel 160 | fade 100 |
| Source rail expand | tap | Accordion 21 | 250, chevron 250, inner blur 2 | instant |
| Citation / task / privacy Drawer | tap row | Panel reveal 07 (Y) | open 400 / close 350, blur 2 | fade 150 |
| Index pull-down | drag | Panel reveal 07 (top Sheet, Y) | drag-follow, release spring; rows enter with Texts reveal 18 on first open | fade 150 |
| Attach (+) menu | tap | Plus to menu morph 20 | open 350 (ease .34,1.25,.64,1) / close 250; radius 22 to 14; blur 2 | fade 150 |
| Dropdown / Select | tap | Menu dropdown 05 | open 250 / close 150, scale .97/.99 | fade |
| Dialog / AlertDialog | action | Modal 06 | 250 / 150, scale .96 | fade |
| Toast (Undo, pairing) | event | Toast 22 | 350 / 250, 16 pt, blur 2 | fade |
| Approval resolved | approve/deny | Success check 10 (approve) / Text swap 04 (deny) | 500; 150 | static check |
| Invalid input (bad pairing code) | submit | Error shake 12 | 80/60/80/60, revert 3000/280 | colour-less fade |
| Counts (pending, memory) | data change | Number subtle change 36 | 455, .14em | instant |
| Chart/table enter | appear | lieflat choreography on transitions.dev timing (see 02 section 2.5) | 500, stagger 40 | instant |
| Tabs/ToggleGroup (EN / 中文) | tap | Tabs sliding 16 | 250 | instant |
| Switch | tap | Toggle 27 | 350 | instant |
| Skeleton to content | load | Skeleton reveal 14 | 400 | instant |
| Unread dot appear | event | Notification badge 03 | pop 500 | instant |

### Icon morph pairs (morphicons, `MorphIcon`)
| Place | Pair | Spring |
| --- | --- | --- |
| Menu trigger | `panel-left` to `panel-left-close` (progress-driven by drag) | progress |
| Attach | `plus` to `x` | snappy |
| Mic | `mic` to `square` (recording); `mic` to `mic-off` (denied) | snappy |
| Send | `mic` to `arrow-up` (text present) to `loader` (pending) to `check` (done) to `mic` | snappy |
| Source rail | `chevron-down` to `chevron-up` | smooth |
| Copy | `copy` to `check` | snappy |
| Visibility, lock, wifi | `eye`/`eye-off`, `lock`/`lock-open`, `wifi`/`wifi-off` | snappy |
| Task state | `circle-dashed` to `loader-circle` to `circle-check` / `circle-alert` | smooth |
| Privacy | `shield-check` to `shield-alert` | smooth |
| Offline receipt | `wifi` to `cloud-off` | snappy |
Needs `MorphIcon` upgrades from `02` section 3.3 (Procrustes align, cost-based pairing, `absoluteStrokeWidth`) before chevron and arrow pairs look right. New Lucide names needed: panel-left, panel-left-close, quote, hourglass, cloud-off, list-todo, list-checks, languages, book-open-text, message-square-text, arrow-down-to-line, arrow-up-right, shield-alert, audio-waveform, table-2.

---

## 9. Component map

| # | Element | shadcn component + variant |
| --- | --- | --- |
| 1 | Page | `SidebarProvider` + `SidebarInset`, bg-background |
| 2 | Menu trigger | `SidebarTrigger` = `Button` ghost icon |
| 3 | Menu | `Sidebar` side left, offcanvas (mobile `Sheet` left, 288) |
| 4 | Nav rows | `SidebarMenu > SidebarMenuItem > SidebarMenuButton(isActive)` |
| 5 | Pending count | `SidebarMenuBadge` |
| 6 | Unread / recording dots | `ShDot` (the one brand-red component) |
| 7 | Language switch | `ToggleGroup` outline sm single |
| 8 | Pairing status | `Item` size xs + `ItemMedia icon` |
| 9 | Stage text | shadcn Typography (`p`, no container) |
| 10 | Trace line | `Button` ghost sm (text variant, left-aligned) |
| 11 | Index | `Sheet` side top + `Command` list (`CommandGroup`, `CommandItem`) + `Separator` |
| 12 | Composer | `InputGroup` + `InputGroupTextarea` + `InputGroupAddon` |
| 13 | Attach, mic, send | `Button` ghost icon-lg (pill); send `Button` default icon |
| 14 | Attach menu | `DropdownMenu` with Plus morph 20 |
| 15 | Capture receipts | `Badge` is not used; mono text + icon |
| 16 | Citation marker | custom 15 pt mono square (`Badge` outline compact style) as `HoverCardTrigger` |
| 17 | Citation preview | `HoverCard` (Popover on touch) |
| 18 | Source rail | `Collapsible` + `Button` ghost sm trigger + AvatarGroup |
| 19 | Source rows | `ItemGroup`, `Item` size sm, `ItemMedia icon/image`, `ItemContent`, `ItemTitle`, `ItemDescription`, `ItemSeparator` |
| 20 | Citation / task / privacy detail | `Drawer` + blockquote + `Badge` + `Separator` + `Button` outline |
| 21 | Privacy badge | `Badge` outline + `shield-check` |
| 22 | What was sent | `ShTable` |
| 23 | Approval | Stage text + `Button` default / ghost; high risk: hold `Button` + `Progress`; tier badge `Badge` outline |
| 24 | Destructive confirm (forget memory) | `AlertDialog` |
| 25 | Memory page | `Command` (search) + `Accordion` per day + `Calendar` in `Drawer` + chart cards |
| 26 | Tasks page | `ItemGroup` of `Item` outline + `Badge` (queued outline, running secondary + `Spinner`, done default, failed destructive) |
| 27 | Task steps | `Collapsible` + `Item` xs + Tick Gauge |
| 28 | Agents page | `Item` + `Avatar` + `Badge` outline T-level, detail `Drawer` + `ShTable`; trust edit `ToggleGroup` or `Slider` (38) |
| 29 | Settings | `FieldGroup`, `Field`, `ItemGroup` outline, `Switch`, `Select`, `ToggleGroup` |
| 30 | Pairing code | `InputOTP` + `Button` |
| 31 | Empty states | `Empty` + `EmptyMedia icon` + `EmptyContent` |
| 32 | Toasts | Sonner (`Toaster`) with action |
| 33 | Notices (offline etc.) | Folded into Stage text; `Alert` only in Settings |
| 34 | Loading | `Skeleton`, `Spinner` |
| 35 | Waveform / level | custom Canvas (documented non-shadcn exception, lieflat barcode skin) |

New Sh* components to build (from `02` section 5): `ShSidebar*`, `ShSheet(side:)`, `ShItem*` (replaces `ShRow`), `ShCollapsible`/`ShAccordion`, `ShHoverCard`/`ShPopover`, `ShDropdownMenu`, `ShInputGroup`, `ShToggle`/`ShToggleGroup`, `ShCommand`, `ShDrawer`, `ShAlertDialog`, `ShProgress`, `ShSelect`, `ShField*`, `ShCalendar`, `ShInputOTP`, `ShSpinner`, `ShTable`, `ShChart`, `ShDot`, AvatarGroup; fix `ShBadge` (rounded-md, remove brand) and `ShButton` (remove brand, add icon-lg, pill).

---

## 10. ASCII wireframes (428 pt wide, not to scale vertically)

**First run**
```
 ┌──────────────────────────────────────────┐
 │ [panel-left]                              │
 │                                           │
 │                                           │
 │                                           │
 │                                           │
 │   Hi.                                     │  32/40
 │   Everything you tell me stays on         │  17 muted
 │   this phone.                             │
 │                                           │
 │                                           │
 │                                           │
 │                                           │
 │ ┌───────────────────────────────────────┐ │
 │ │ [+]  Say something               [mic]│ │
 │ └───────────────────────────────────────┘ │
 └──────────────────────────────────────────┘
```
**Typical home (returning)**
```
 │ [panel-left]                              │
 │ You asked about the router · 7 earlier    │
 │                                           │
 │                                           │
 │   Good evening.                           │
 │   2 tasks are waiting.                    │
 │                                           │
 │ ┌───────────────────────────────────────┐ │
 │ │ [+]  Say something               [mic]│ │
```
**Typing**
```
 │ [panel-left]                              │
 │   Good evening.            (40% dim)      │
 │                                           │
 │ ┌───────────────────────────────────────┐ │
 │ │ [x]  Remind me to call the landlord   │ │
 │ │      about the deposit        [arrow-up]│ │
 │ └───────────────────────────────────────┘ │
 │ [        keyboard        ]                │
```
**Recording, live transcript**
```
 │ [panel-left]                  (red dot) 0:07 │
 │                                           │
 │   Remind me to call the landlord          │  32/40, last word shimmering
 │   about the dep▒▒▒                        │
 │                                           │
 │ ┌───────────────────────────────────────┐ │
 │ │ |||||||| ||| ||||||||||||| ||    [square]│ │  barcode ticks
 │ └───────────────────────────────────────┘ │
```
**Ask answer, citations collapsed / expanded / preview**: see section 5.2.

**Approval waiting**
```
 │ [panel-left](o)                           │  red unread dot
 │ You asked about the router · 7 earlier    │
 │                                           │
 │   Run the build on Mac mini?              │  24/34
 │   Runs make release in anet-ios.          │  17 muted
 │   Reads the repo, writes build/.   [T1]   │
 │                                           │
 │   [ Approve ]  Deny                       │
 │ ┌───────────────────────────────────────┐ │  dimmed 60%
 │ │ [+]  Ask or add                  [mic]│ │
```
**Left menu open**
```
 ┌────────────────────┬─────────────────────┐
 │ (smiley) Hi    [<] │▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒│ scrim
 │                    │▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒│
 │ [house]  Now       │▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒│
 │ [book]   Memory    │▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒│
 │ [list]   Tasks   2 │▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒│
 │ [bot]    Agents    │▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒│
 │                    │▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒│
 │ ────────────────── │▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒│
 │ [gear]   Settings  │▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒│
 │ [lang]   EN | 中文 │▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒│
 │ [wifi] Mac mini    │▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒│
 └────────────────────┴─────────────────────┘
```
**Index (pull-down)**
```
 │ ┌───────────────────────────────────────┐ │
 │ │ ───────── TODAY ─────────             │ │
 │ │ 21:04  What did I decide about the...  │ │
 │ │ 20:41  Remind me to call the landlord  │ │
 │ │ 18:22  Run the build          DONE     │ │
 │ │ ───────── YESTERDAY ─────────         │ │
 │ │ 22:10  Voice note        0:42          │ │
 │ └───────────────────────────────────────┘ │
 │   (Stage dimmed beneath)                  │
```
**Memory**
```
 │ [panel-left]  Memory           [calendar]  │
 │ [search] Search memory                    │
 │                                           │
 │ 412 notes, 38 this week                   │  chart title 16.5/700 -0.02em
 │ Text · Voice · Screens · Photos           │  legend in subtitle
 │ ▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮ rungs   │
 │ ON THIS PHONE · UPDATED 21:04             │
 │                                           │
 │ Today                                  v  │
 │ Yesterday                              v  │
 │ Monday                                 v  │
```
**Settings**
```
 │ [panel-left]  Settings                    │
 │ GENERAL                                   │
 │ ┌───────────────────────────────────────┐ │
 │ │ [languages] Language       [EN | 中文]│ │
 │ │ [mic] Speech language          English v│ │
 │ ├───────────────────────────────────────┤ │
 │ │ [shield-check] Privacy redaction  (o ) │ │
 │ └───────────────────────────────────────┘ │
 │ AGENTS                                    │
 │ │ [bot] Paired device         Mac mini  │ │
 │ STORAGE   1.2 GB on this phone            │
 │ ▮▮▮▮▮▮▮▮▮▮                                │
```

---

## 11. Copy (English default, zh-Hans live)

| Key | English | zh-Hans |
| --- | --- | --- |
| first.hi | Hi. | 你好。 |
| first.sub | Everything you tell me stays on this phone. | 你说的一切，只留在这部手机里。 |
| greet.morning / afternoon / evening / night | Good morning. / Good afternoon. / Good evening. / Still up? | 早上好。 / 下午好。 / 晚上好。 / 还没睡？ |
| tasks.waiting | 2 tasks are waiting. | 有 2 个任务在等待。 |
| composer.add | Say something | 说点什么 |
| composer.ask | Ask or add | 提问或记录 |
| receipt.kept | KEPT 21:04 · ON THIS PHONE | 已记下 21:04 · 仅在本机 |
| receipt.discarded | DISCARDED | 已丢弃 |
| receipt.recalled | RECALLED 18:22 | 已调出 18:22 |
| trace.earlier | · 7 earlier | · 更早 7 条 |
| trace.now | Now | 回到现在 |
| status.search | Searching memory | 正在翻看记忆 |
| status.read | Reading 3 notes | 正在读 3 条笔记 |
| status.write | Writing | 正在写 |
| cite.rail | 3 notes | 3 条笔记 |
| cite.redacted | Redacted 3 | 已脱敏 3 |
| cite.blocked | Blocked 1 | 已拦截 1 |
| cite.open | Open note | 打开笔记 |
| cite.deleted | This note was deleted. | 这条笔记已删除。 |
| privacy.title | What was sent | 发送了什么 |
| privacy.caption | REDACTED ON THIS PHONE · 21:04 | 在本机脱敏 · 21:04 |
| approval.approve | Approve | 批准 |
| approval.deny | Deny | 拒绝 |
| approval.hold | Hold to approve | 按住批准 |
| approval.done | Approved. | 已批准。 |
| approval.denied | Denied. | 已拒绝。 |
| offline.ask | I can't reach the model right now. Your question is kept. | 现在连不上模型。你的问题已保留。 |
| offline.retry | Ask again | 再问一次 |
| unpaired.queued | Queued. Not sent, no agent is paired. | 已排队。尚未发送，没有配对的 agent。 |
| unpaired.pair | Pair | 配对 |
| menu.now / memory / tasks / agents / settings | Now / Memory / Tasks / Agents / Settings | 现在 / 记忆 / 任务 / 智能体 / 设置 |
| menu.paired | Paired · Mac mini | 已配对 · Mac mini |
| menu.unpaired | Not paired | 未配对 |
| memory.search | Search memory | 搜索记忆 |
| empty.memory | Nothing yet. Notes appear here as you capture. | 还没有内容。记录后会出现在这里。 |
| toast.undo | Removed. Undo | 已删除。撤销 |

No help text, no "swipe to" strings (P2).

---

## 12. Reuse map vs v3 code

**Keep unchanged (engine and logic):** `Packages/HiKit/**` (Vault, NoteStore, StreamEntry, HiBrain/Ask, PrivacyEngine, CommandHub, AppLanguage, SpeechLanguage, GreetingPolicy, ThreadTiers, MicGesture), `App/Sources/Session/**` (NoteSession), `App/Sources/Speech/**`, `App/Sources/Debug/**` fixtures and scenes (add scenes for each state in section 2.3), `scripts/lint-copy.sh` (extend with emoji rule).

**Change:**
- `ThreadModel` (App/Sources/Thread): keep mapping; replace `promoteLast` hero logic with Stage selection (current item) + Trace (one previous) + Index feed built from `ThreadTiers`. Add Rest timer.
- `StripPager`, `StripTargets` and tests: reverse into a left-drawer controller (sign flip, 288 pt, anywhere-start, edge 24, rubber band); keep window-level pan and the mic/hold pager lock.
- `Composer/*`: rebuild `ComposerField`, `MicButton`, `AttachMenu` on `ShInputGroup`/`ShButton`/`ShDropdownMenu`; `IntentLine` and `LangChip` removed.
- `Shell/*`: replace by `ShSidebarProvider` root + sibling pages.
- `HiDesign/Conversation/*`: `HiTurnText` becomes Stage typography with new marker view; `PrivacyLineView`, `ApprovalBlock`, `TrustList`, `WaitingLine`, `LiveTranscriptView`, `DayMarker`, `ThumbGrid`/`FramedThumb` restyled on shadcn.
- `Motion.swift`: add missing tokens and the items in section 8; fix `AnimatedCheck`.
- `Icons`: add names in section 8; upgrade `MorphIcon`.

**Delete:** `StripView`, `StripTabRow`, `StripButton` (dead), right-edge handle, `TextAction`, `SentenceRow`, the v3 waiting bar, `panelRight` icon, `lint-containers.sh` rules that forbid shadcn primitives (rewrite instead), `promoteLast` hero.

**Fix while there:** `WaveformUnderline.swift:29` sign flip; `ShBadge` capsule to rounded-md; remove `brand` variants.

---

## 13. Risks, open decisions, and on-device checks

Risks
1. **Too empty for a power user.** Mitigation: the Index is one pull away; Memory is full. Test: a returning user finds yesterday's note in under 10 s.
2. **Pull-down vs menu swipe on a diagonal thumb.** Axis lock after 10 pt; tune ratio 1.5 on the 13 Pro Max one-handed.
3. **Optical centre feels too high with a short Stage.** Centre on 43%; verify with the keyboard closed and open; adjust in 2% steps.
4. **Text-length size steps feel jumpy.** Step only at stream end with Card resize 01; during streaming fixed 24/34.
5. **Source rail contradicts P9's "zero extra lines".** Kept to one muted line for discoverability and the privacy badge; open decision (b).
6. **Rest timer surprises** (Stage vanishes after 10 min). Exchange stays in the trace; recall in one tap.
7. **Blur cost** on 13 Pro Max with long text streaming: blur only on words in flight (<= 12 words) and on small elements.
8. **Index depends on `ThreadTiers` accuracy**; add a fixture with 50 turns.
9. **MorphIcon fidelity** for chevron/arrow pairs until Procrustes lands.
10. **lieflat license** is PolyForm Noncommercial; we copy values only, no code (see `02` section 0.8).

Open decisions for the owner (one batch)
(a) Greys-only charts accepted? (b) Keep the source rail line, or pure footnotes with the list opening from the first marker? (c) Menu as overlay (recommended) or push? (d) Rest timer 10 min, or never auto-rest (Stage persists until next input)?

On-device checks (iPhone 13 Pro Max, light and dark, EN and zh-Hans, Dynamic Type default, AX1, AX3)
- Menu opens from a thumb swipe on Stage and edge; rubber band feels like iOS; Index pull-down does not trigger the menu.
- Blank-ratio >= 55% on first run, returning, and mid-conversation screenshots; one primary element per screenshot (C1).
- Recording: transcript is the only large text; red dot is the only red; pager locked.
- Ask: nothing but one status line until first token; the stream has no mid-stream layout jump.
- Citations: marker tap area >= 32 pt; preview never clipped at screen edges; rail expands in 250 ms; Drawer opens for a deleted source without crash.
- Approval: Deny is not underlined; hold-to-confirm hold 1.2 s with haptic ramp; no duplicate approval anywhere.
- Offline, unpaired, no-mic-permission: user words kept, one line, never claims "sent".
- Reduce Motion on: every transition degrades to fade/instant; Reduce Transparency: scrim solid.
- VoiceOver: Stage read first; markers read "Source 1, Router shortlist"; Index rows reachable; charts have summary label + "Show as table".
- Grep: no emoji in strings or `.xcstrings`; no `TextAction` references; no right-edge pager.
