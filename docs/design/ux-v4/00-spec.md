# ANet Hi UX v4 — Final spec: "One thing at a time" (一次一事)

Status: FINAL, implementation-ready | 2026-12-02 | docs only (no code changed in this step)
Supersedes: `docs/design/ux-v3/00-spec.md` (presentation layer only; the v3 engine is kept, section 12).
Superseded in part (ANet Hi 0.3.0, 2026-12-23): the navigation of section 7 (left menu, swipe, sibling pages), the Home stage of
sections 3 to 5 and the Settings page of 8.3 are replaced by tab navigation; see `docs/design/navigation.md`.
Inputs: `01-master.md` (P1-P14), `02-aesthetic-references.md` (R2), `03-v3-audit.md` (R3), concepts A `10-concept-one-thing.md` (= "A"), B `10-concept-emptiness.md` ("B"), C `10-concept-without-thought.md` ("C"), three judge reports (owner, flows, craft).
Target device: iPhone 13 Pro Max, 428 x 926 pt, notch, top safe inset 47, bottom safe inset 34, keyboard height 336. All point values below are for this device; layout uses safe-area-relative rules so other sizes follow.

Hard rules (unchanged, enforced by lint, section 12): NO emoji anywhere (Swift, xcstrings, assets); brand red `Color.sh.brand` only for the ANet smiley logo, the recording dot and the unread/waiting dot; neutral shadcn palette only; English default with live zh-Hans switch (`AppLanguage`); every UI element is a shadcn component (`Sh*`), every icon is a Lucide icon rendered through `MorphIcon`, every motion is a transitions.dev item through `Motion`, every chart/table wears the lieflat-charts skin.

---

## 0. Decision record

### 0.1 Winner

Combined score (owner lens x2 + flows + craft): A 86x2+74+83 = **329**; B 79x2+71+74 = 303; C 70x2+79+68 = 287. **Concept A wins** (owner, craft). C is ahead only on flows (79 vs 74) and the flows margin is slim, so A is built, with the flows judge's fixes applied (0.3).

### 0.2 Grafts adopted (all compatible)

| From | Graft | Where |
|---|---|---|
| B | Swipe-right start anywhere on the idle Stage (angle test) plus the always-on edge zone; B's conflict table | 7.2, 7.3 |
| B | Destinations are **sibling pages**, deeper content opens in bottom Drawers; no `NavigationStack`, so the system back swipe can never conflict | 7.4 |
| B | Marker opens the preview card from the marker itself (card scales from the marker origin, marker stays pressed) | 6.2 |
| B | "Redacted" Badge is a one-tap entry to "What was sent" (kept inside A's single sources line, not a second line) | 6.3 |
| B | Memory landing is an index-style Command list grouped by day (inside the Memory page only, no pull-down on Home) | 8.1 |
| B | Principle-to-test pairing; "paper ratio" test (idle screen >= 60 % background) | 1.2 |
| B | Rest timer: reserved as an optional Setting, **default off, not built in v4.0**; never clears an approval or unread item | 5.6 |
| C | One primary round button with a fixed centre across mic / send / stop (approve is excluded, 0.3 #1) | 3.2, 5 |
| C | Marker hit area 44 x 44 plus long-press alternative; deleted-source Empty state; "REPLACED / BLOCKED" counts in the privacy caption | 6 |
| C | Copy lint rejects Emoji_Presentation code points including inside `.xcstrings` | 12.6 |
| C | Ask-vs-Keep inference with an override | 5.2 |
| A | Everything else (Stage + one Trace, A1-A10, history rule, menu overlay, citations, copy table) | all |

### 0.3 Must-fix resolution (every item from the three judges)

| # | Must-fix | Resolution (section) |
|---|---|---|
| 1 | Trace-to-past path unmistakable; Trace tap must be ONE behaviour | Trace tap = opens the **Peek Drawer** for exactly that entry (full content, citations, actions) with a footer "Show in Memory". No other tap behaviour exists. Menu > Memory is the other route. First-time test: find yesterday's note in <= 10 s (4.5, 13) |
| 2 | Live transcript overflow | Fixed size ladder with char thresholds, CJK weighting, top fade mask, bottom-anchored with pinned scroll; verified by a 60 s EN and 60 s zh `-HiLiveScript` scene (2.4, 5.3) |
| 3 | Dimmed non-focusable composer during approval | Composer is **never dimmed or disabled** by an approval. Typing/voice stay fully available; results that need the Stage queue behind the approval (5.5) |
| 4 | Marker hit area 32 -> 44; HoverCard clipping | 16 pt marker, 44 x 44 hit via `contentShape` overlay (layout stays 16); card clamps inside the 24 pt gutter, flips above/below (6.2) |
| 5 | 28 pt edge vs iOS back swipe | No `NavigationStack` and no pushed pages anywhere; pages are siblings, details are Drawers; no double trigger possible (7.4) |
| 6 | Relevance gauge without score | Not built. Rows use the numeral index square; no space reserved. Gauge returns only when `CitationModel.score` exists (6.4) |
| 7 | lint-containers.sh | Retired at cleanup; replaced by `scripts/lint-ui.sh` (primitives allowed only inside `Sh*`; no native pickers; red only in `ShDot`/logo; emoji) plus extended `lint-copy.sh` (12.6) |
| 8 | lieflat PolyForm NC licence | Style/values only, no code copied; notice added to `THIRD-PARTY-NOTICES.md` by WP1; **owner decision flagged** if Hi ships commercially (13) |
| 9 | MorphIcon Procrustes scope | WP1 ships alignment for the 9 pairs in 2.9 (priority order given); every other change uses Icon swap 09; no progress-driven morph except `panel-left` (2.9, 12) |
| 10 | (Flows) Continuity: follow-up loses previous answer | Previous exchange stays one tap away through Trace > Peek Drawer, which holds the full answer and sources; the Stage keeps the current answer until the next input (no timer) (4.2, 5.3) |
| 11 | (Flows) Trace overwritten by the next event | Receipts within 8 s coalesce ("Kept 3 notes"); Peek lists them; Memory has all (4.3) |
| 12 | (Flows) Ask vs Keep unresolved | `IntentRules.predict` infers; override by long-press on the send button (ShDropdownMenu: Keep / Ask / Hand to agent); a wrongly Kept question is recoverable in 2 taps via Trace > Peek > "Ask this" (5.2) |
| 13 | (Flows) Approval edge cases | Priority arbiter, queue order, persistent trigger dot on every page, approvals never displaced by timers, never displace a recording (5.5, 8.3) |
| 14 | (Flows) Menu move cost | Sibling pages: Memory -> Tasks = swipe + tap (2 actions) (7.4) |
| 15 | (Flows) Date route | Menu > Calendar (Drawer, dots on days with notes) and Memory month/day accordion; text search separate (8.1) |
| 16 | (Flows) Approve in mic position | Approve is never on the primary round button. Low risk: Approve button in the Stage; high risk: hold-to-approve (5.5) |
| 17 | (Flows) Swipe zone vs scroll/selection/charts | Exact claim order and exclusion list (7.3) |
| 18 | (Flows) Permission timing | Mic and speech asked on first mic press only; denied copy and recovery; no system prompt on first launch (5.7, 13) |
| 19 | (Flows) Timer demotions | None. The only time-based hand-offs are 1.2 s after voice release and 0.6 s after Approve, both caused by a user act (5) |
| 20 | (Craft) Do not mirror typed text | Composer is the single text source. The Stage does not echo typing. Stage shows greeting dimmed/hidden while typing (5.1) |
| 21 | (Craft) Inline markers in SwiftUI Text | `HiFlowText` custom `Layout` of word views + marker views; prototype first (WP2 day 1 spike) with a documented fallback (6.2) |
| 22 | (Craft) Menu pan | UIKit pan recognizer on the window (v3 `PagerPanInstaller` pattern), `gestureRecognizerShouldBegin` angle/zone test, no SwiftUI DragGesture (7.3) |
| 23 | (Craft) Dynamic Type + dark muted | Scaled fonts with caps (2.3); dark `mutedForeground` already `#A1A1A1` (7.6:1 on `#0A0A0A`), light `#737373` (4.7:1 on white); re-verified by script (11.3) |
| 24 | (Craft) HoverCard on touch | Custom `ShHoverCard` overlay, tap/long-press, 288 wide (6.2) |
| 25 | (Craft) A15 performance | Hard rule: streaming and menu pan use opacity/offset only (blur <= 2 elements, small, not during pan); words stream as AttributedString runs per word view capped at 400 words (9.3) |
| 26 | (Craft) Charts mapping | Section 10 maps every occurrence to Swift Charts / Canvas, VoiceOver descriptors and "Show as table" |
| 27 | (Craft) Product conflict with "interactive note" | Resolved with the owner's own words: "less history, one primary" overrides scroll-back. Home is not a scrolling log; the full note-like log lives in Memory (4.1) |

---

## 1. Concept, master, principles

### 1.1 The master

**Naoto Fukasawa (深澤直人)**, primary. Doctrine: design that dissolves into the act (「行為に溶けるデザイン」), "without thought": the object corresponds to what the body already does, so it needs no instruction; the best design is not noticed, the task is. Source: designboom interview ("the design of an object corresponds to our unconscious movements... that is the idea behind 'without thought'"), Wallpaper interview ("people naturally behave unconsciously, which means they don't care about endless different options"), MUJI wall-mounted CD player (pull cord borrowed from a ventilation fan; no manual). See `01-master.md` section 2 for evidence labels.
**Kenya Hara (原研哉)**, secondary: emptiness as a vessel ("Because it is empty, there's a possibility for it to be filled"); stop when "this is enough". **Yugo Nakamura (中村勇吾)**, motion only: motion must show its driving cause.

### 1.2 Concept in one paragraph

Hi is one sentence on a quiet page. The page is a **Stage** holding exactly one live thing at one size, a **Trace** (one faint line) saying what just happened, and a **Composer**. Nothing finished stays on the Stage past the user's next act; finished things become the Trace and are filed in Memory. The menu is a left sidebar opened by swiping right. There are no cards, chips, suggestion rows, history lists, underlined actions, right-side strips or scroll-back on Home.

Stage occupants (exactly one at a time, priority high to low): **Recording** (live transcript) > **Approval** (Ask-of-you) > **Answer** (thinking / streaming / done) > **Notice** (failure, queue honesty, permission) > **Greeting** > none.

### 1.3 Principles (testable). IDs A1-A10 from concept A, upgraded; P# = `01-master.md`

| ID | Principle | From | Test (pass/fail) |
|---|---|---|---|
| A1 | **One primary.** At any instant exactly one element is at full foreground contrast and Stage size. Everything else is <= 17 pt or muted or both. A dimmed Stage (answer while typing, 40 %) counts as secondary. | P4, P7 | Screenshot test: count elements with size >= 28 pt and opacity 1.0 == 1 (or 0 when the Stage is empty). |
| A2 | **Two-level history.** Home shows the Present and at most ONE Trace line. A second never renders. | P5 | After the `six-months` fixture + 20 turns, first screen = Stage + 1 Trace. |
| A3 | **Finished things leave on the user's next act, not on a timer.** | P4, P5 | Time-lapse: no completed full-size item remains after the next input; nothing moves without a user cause. |
| A4 | **Right swipe, left menu.** Edge swipe (28 pt) anywhere; rightward drag on the idle Stage; trigger top-left. Nothing on the right edge. | P1, P3 | Fresh install, 5 testers open the menu <= 5 s with no hint; view-tree grep: no right-side pager. |
| A5 | **Footnote citations.** Markers inline; exactly one extra line under the answer (sources line); everything else on demand. | P9 | 3-source answer adds one 24 pt line, nothing else, until tapped. |
| A6 | **Weight, not decoration.** Hierarchy via size and muted-foreground only; no underline, no coloured text, no boxes around prose. Buttons exist only where an act is required (Approve, Deny, Retry, Pair, Open). | P7 | Desaturate and remove borders: hierarchy still reads. |
| A7 | **Quiet failure.** Offline, unpaired, mic denied: one muted sentence, one verb, user words kept, never "sent" when queued. | P12 | Airplane mode + revoke mic: input intact; one line each. |
| A8 | **Motion with a cause.** Every animation names its driver (finger, release, send, token arrival). Table 9.1 has a Cause column; empty cell = delete. | P11 | Table audit + grep: every animation goes through `Motion`. |
| A9 | **No instructions.** No "swipe to", "tap to", tips, coach marks. | P2 | grep `.xcstrings` for imperative help: allow-list = composer placeholder only. |
| A10 | **Brand once.** The smiley appears once, small, in the menu header; red only for logo, recording dot, unread dot. | P14 | Home screenshot contains no logo; `check-red.py` passes. |
| A11 | **Paper.** Idle Home is >= 60 % background pixels (excluding composer). | P6, Hara | Pixel-ratio check on `first-run` and `returning`. |
| A12 | **One thumb.** The primary round button keeps the same centre (384, 848 at rest) for mic, send and stop. | P1, P8 (C) | Snapshot test: centre identical across the three states at the same keyboard state. |
| A13 | **Never miss an approval, never block.** Approval has Stage priority, a persistent dot on every page and in the menu, never displaces a recording, never disables the composer. | P8, P12 | Scenes `approval-during-recording`, `approval-queue-3`; composer typing works with an approval pending. |

### 1.4 What v3 elements are REMOVED or CHANGED

| v3 element | v4 |
|---|---|
| Big "Hi" hero line, hero promotion of acks ("Kept." 34 pt), `promoteLast` | Removed. Ack = Trace line with a `check` morph and a haptic. |
| Scrolling thread with turns, day markers, digests, "Earlier" row, tiers youOld/hiOld | Removed from Home. Memory page holds the log. |
| Right-hand strip (`StripView`, `StripPager` right swipe, 3x28 handle, `StripButton`) | Removed. Left `ShSidebar` overlay, swipe right. |
| Underlined text actions (`TextAction`, `HoldWord`, `TapRevealLine`) | Removed. `ShButton` where an act is needed; long-press `ShDropdownMenu` for copy/share. |
| Inline `[n]` underlined, `[1] [2]` row, caption links, privacy caption | Removed. 16 pt Badge markers + one sources line + Drawer + "What was sent" table. |
| Waiting bar + in-thread approval + "Moved down while waiting" | Removed. One approval, on the Stage. |
| Intent line chips (`IntentLine`), `LangChip` | Removed. Inference + long-press override; language switch in the menu footer. |
| Dimming of the whole thread (30 %/20 %) | Removed. Focus is by occupancy, not dimming (answer 40 % while typing is the only dim). |
| `WaveformUnderline` zigzag (sign bug) | Replaced by the lieflat barcode level ticks. |
| `ShButtonVariant.brand`, `ShBadgeVariant.brand`, `panelRight` icon | Deleted (`ShDot` is the only red component). |
| Pushed tab pages (`TabPageHost`, right slide-in), `StripTabRow`, `SentenceRow`, `TrustList` | Replaced by sibling pages (`PageHost`) built from `ShItem`, `ShField`, `ShToggleGroup`. |
| `lint-containers.sh` | Retired (12.6). |
| Native `DatePicker`/`Picker`/`Toggle`/`Menu`/`.contextMenu`/`List`/`.sheet` in app UI | Replaced by `ShCalendar`/`ShToggleGroup`/`ShSwitchStyle`/`ShDropdownMenu`/`ShItem`/`ShDrawer`. Native exceptions: system permission prompts, `PhotosPicker`, share sheet, keyboard and text selection, `ScrollView` physics (13.4). |

---

## 2. Visual system

### 2.1 Color tokens (existing only)

All colors come from `Color.sh` in `Theme/Tokens.swift` (shadcn new-york-v4 neutral). No new hue is introduced.

| Token | Light | Dark | Use in v4 |
|---|---|---|---|
| `background` | #FFFFFF | #0A0A0A | page |
| `foreground` | #0A0A0A | #FAFAFA | Stage text, primary labels |
| `mutedForeground` | #737373 (4.7:1 on white) | #A1A1A1 (7.6:1 on #0A0A0A) | Trace, Meta, secondary labels |
| `muted` / `secondary` / `accent` | #F5F5F5 | #262626 | pressed state, ItemMedia, selected row |
| `border` / `input` | #E5E5E5 | white 10 % / 15 % | hairlines, composer |
| `ring` | #A1A1A1 | #737373 | focus ring 3 pt at 50 % |
| `primary` / `primaryForeground` | #171717 / #FAFAFA | #E5E5E5 / #171717 | default Button (Approve, send) |
| `popover`, `card` | #FFFFFF | #171717 | HoverCard, Drawer, Dropdown |
| `destructive` | #E7000B | #FF6467 | destructive Button/AlertDialog action only (Forget, Delete); never a banner |
| `brand` | #F52717 | #FF3B2B | **only** `ShDot` and the logo asset |
| `success` | #16A34A | #22C55E | not used on Home. Success check icons use `foreground` (monochrome). Toast success icon uses `foreground`. |
| `sidebar` family | `sidebar` #FAFAFA, `sidebarForeground` #0A0A0A, `sidebarAccent` #F5F5F5, `sidebarBorder` #E5E5E5, `sidebarRing` #A1A1A1 | #171717, #FAFAFA, #262626, white 10 %, #737373 | `ShSidebar`. **New token names only** (values are existing neutral steps). `sidebarPrimary` = `primary` (stock dark is blue: overridden). Added by WP0 to `ShColors`. |

Chart ladder (HiChartTokens, WP1; neutral steps, darkest = most important): light `[#0A0A0A, #404040, #525252, #737373, #A3A3A3, #D4D4D4, #E5E5E5]`; dark reversed `[#FAFAFA, #E5E5E5, #D4D4D4, #A3A3A3, #737373, #525252, #404040]`. 5-step: indices 0, 1, 3, 4, 6. Hairline = `border`. Never text (decorative marks only; labels use `mutedForeground`).

### 2.2 Spacing, radius, layout constants

Existing `ShSpace` (4/8/12/16/20/24/32) and `ShRadius` (sm 6, md 8, lg 10, xl 14, xl2 18). Layout constants (new, `HomeMetrics` in WP2 and `MenuMetrics` in WP3; values here are the contract):

| Constant | Value |
|---|---|
| Gutter (content) | 24 pt left/right (text x 24..404, width 380) |
| Chrome inset (composer, top bar) | 16 pt |
| Top bar | y 47..91, 44 high; trigger hit 44 x 44 at x 8..52, visual `ShButton(ghost, iconSm)` 32 centred |
| Trace row | y 99..143 (44 hit), text centred at y 121, x 24..404 |
| Stage zone | top y 152, bottom = composerTop - 32 (rest: 820 - 32 = 788); height 636 at rest; content bottom-anchored |
| Composer rest | x 16..412, y 820..876 (56 high); bottom edge 16 above the safe bottom (892); grows upward to 152 high (5 lines of 24 + 32 padding), then scrolls |
| Composer with keyboard (336) | keyboard top y 590; composer bottom y 582; Stage zone bottom = composerTop - 32 |
| Primary round button | `ShButton(default, iconLg)` 40 x 40, hit 44; centre (384, 848) at rest, bottom-aligned inside the composer so the centre is constant while the composer grows |
| Leading `plus` button | ghost iconLg 40, centre (44, 848) |
| Sidebar | width 288, full height, overlay |

### 2.3 Type scale (Geist; Geist Mono; no weight above 600)

Dynamic Type: sizes are `@ScaledMetric` relative to the style shown, with caps. Above the cap the size holds and content scrolls.

| Role | Size/leading | Weight | Tracking | Color | Style / cap | Used for |
|---|---|---|---|---|---|---|
| Stage | 32/40 | 500 | -0.02em | foreground | largeTitle, cap AX1 | greeting, approval sentence, notice, <= 120 chars of live transcript |
| Stage M | 28/38 | 500 | -0.015em | foreground | title, cap AX1 | 121..260 chars (transcript, answer) |
| Stage L | 24/34 | 400 | -0.01em | foreground | title2, cap AX1 | 261..520 chars; Ask answer when > 260 chars |
| Stage XL | 22/32 | 400 | 0 | foreground | title3, cap AX1 | > 520 chars (scrolls, top fade 24) |
| Composer | 17/24 | 400 | 0 | foreground (placeholder muted) | body, cap AX3 | input |
| Trace | 15/22 | 400 | 0 | mutedForeground | subheadline, cap AX3; **2 lines allowed from AX1** | the one history line |
| Meta | 13/18 | 400 | 0 | mutedForeground | footnote, cap AX3 | sources line, status, privacy, approval risk line |
| Marker | Geist Mono 11/11 | 600 | 0 | mutedForeground | fixed (does not scale; box scales with Marker hit) | citation numeral |
| Button | 14/20 | 500 | 0 | per variant | callout, cap AX3 | `ShButton` |
| Mono meta | Geist Mono 11/16 | 500 | +0.08em, caps | mutedForeground | caption2, cap AX3 | chart source lines, dates in sources |
| Menu item | 15/20 | 500 active, 400 inactive | 0 | sidebarForeground | body | `ShSidebarMenuButton` |
| Menu group label | 12/16 | 500 | 0 | mutedForeground | caption1 | `ShSidebarGroupLabel` |
| Page title | 20/28 | 600 | -0.01em | foreground | title3 | Memory / Tasks / ... page titles |
| Chart title | 16/22 | 600 | -0.02em | foreground | headline | lieflat title (conclusion) |
| Table head | Geist Mono 11/16 | 500 | +0.08em, caps | mutedForeground | caption2 | `ShTableHead` |

Rule: nothing between 17 and 24 pt exists except Composer 17 and the Stage ladder, so primary vs secondary is a 1.6x to 2.1x size jump plus a colour step (readable when blurred). Greeting <= 8 words, sentence case, no exclamation.

**Stage size selection** (pure, in `HiCore/Stage/StageScale.swift`, unit-tested): `weightedLength = latinChars + 1.6 * cjkChars`; thresholds 120 / 260 / 520 -> Stage / M / L / XL. For Ask answers the **start size is Stage M (28)** and the size only ever steps **down** (28 -> 24 at 260, 24 -> 22 at 520), each step a single re-wrap without animation (no blur); live transcript starts at 32 and steps down 32 -> 28 -> 24 -> 22 at 120/260/520. Never up. Greeting/approval/notice are static 32 (approval sentences > 120 chars use 28). No size change happens after the stream ends.

### 2.4 Live text overflow rules (must-fix 2)

Stage content is a bottom-anchored `ScrollView` pinned to the bottom edge while content grows (latest line visible), with a 24 pt top fade mask (`HiTopFade`, linear gradient mask over the top 24 pt of the Stage zone, only when content height > zone height). Free scroll back is allowed by dragging down in the Stage zone; after the user scrolls up, auto-pin stops until the next token burst ends. Verified by scenes `recording-long-60s` (EN 60 s, zh 60 s, CJK wrapping with `lineBreakStrategy: .hangulWordPriority` off, default CJK) on the 13 Pro Max.

### 2.5 shadcn component map: EVERY element -> Sh* + variant

Legend: **new** = `Sh*` does not exist yet; **fix** = exists, changes; **ok** = exists. All components live in `Packages/HiDesign/Sources/HiDesign/Components/` (one file per family). Home-specific compositions are plain views in `App/Sources/Home/` built only from `Sh*`.

| # | Element | Component + variant | Status |
|---|---|---|---|
| 1 | Page background | `ShScreen` (bg `background`) inside `ShSidebarProvider` + `ShSidebarInset` | new |
| 2 | Menu trigger | `ShSidebarTrigger` = `ShButton(ghost, iconSm)` + `MorphIcon panel-left <-> panel-left-close` | new |
| 3 | Unread/waiting dot | `ShDot(size: 8)` (brand) on trigger top-right, `Notification badge 03` | new |
| 4 | Stage text (greeting, words, answer, approval sentence, notice) | `HiStageText` (typography only: Geist, no container) | custom text (App/Home) |
| 5 | Meta line | `ShText(.muted)` = Typography `muted` (13/18) | new tiny helper |
| 6 | Trace | `ShButton(ghost, sm)` with muted label, left aligned, leading `MorphIcon` 16 | ok (variant) |
| 7 | Composer | `ShInputGroup` (radius xl 14, `border`, `shadow-xs`, focus ring) + `ShTextarea` + addons | new |
| 8 | Attach trigger | `ShButton(ghost, iconLg)`, `plus <-> x` morph | fix (iconLg) |
| 9 | Attach menu | `ShDropdownMenu` (Plus-menu morph 20) with `ShDropdownMenuItem(icon:)` | new |
| 10 | Mic / Send / Stop | `ShButton(default, iconLg, shape: .pill)` with `MorphIcon mic <-> arrow-up <-> square` | fix |
| 11 | Send override menu (long-press) | `ShDropdownMenu` (Keep / Ask / Hand to agent) | new |
| 12 | Recording dot | `ShDot` (recording pulse 14) | new |
| 13 | Voice level | `HiBarcodeLevel` (Canvas, lieflat L3) inside the composer; documented non-shadcn exception | new (WP1) |
| 14 | Citation marker | `ShBadge(outline, size: .marker)` 16 x 16, radius 4, Geist Mono 11/600 | fix |
| 15 | Marker preview | `ShHoverCard` (custom overlay, w-72 p-4 `popover` `border` `shadow-md`) containing `ShItem(size: .sm)` + footer `ShButton(ghost, sm)` "Open" | new |
| 16 | Sources line | `ShCollapsible` trigger = `ShButton(ghost, sm)` + `ShAvatarGroup` + `MorphIcon chevron-down <-> chevron-up` | new |
| 17 | Sources list | `ShItemGroup` > `ShItem(variant: .outline, size: .sm)` > `ShItemMedia(.icon / .image)`, `ShItemContent`, `ShItemTitle`, `ShItemDescription`, `ShItemActions` | new (replaces `ShRow`) |
| 18 | Redacted badge | `ShBadge(secondary)` + `shield-check` | fix |
| 19 | Source detail | `ShDrawer` (detents .6 / .95) + blockquote (Typography `blockquote`, `border-l-2 pl-4`) + `ShSeparator` + `ShButton(outline)` + `ShButton(ghost)` | new |
| 20 | Forget confirm | `ShAlertDialog` (Cancel / Action destructive) | new |
| 21 | What was sent | `ShDrawer` + `ShTable` (lieflat skin) + `ShBadge` counts | new |
| 22 | Approval Stage block | sentence (`HiStageText`) + Meta + `ShBadge(outline)` "T1" + `ShButton(default, lg)` Approve + `ShButton(ghost, lg)` Deny. High risk: `ShButton(default, lg)` "Hold to approve" with `ShProgress(.ring)` | new/rebuild |
| 23 | High-risk irreversible confirm | `ShAlertDialog` only for destructive data actions (not for approvals) | new |
| 24 | Notice with action (offline, unpaired, mic off, failed) | `HiStageText(muted)` + Meta + one `ShButton(outline, sm)` | rebuild |
| 25 | Thinking line | `HiStageText` + Shimmer 15 + Thinking states 28; `ShSpinner` is not used on Stage | new text effect |
| 26 | Answer actions (long-press) | `ShDropdownMenu` (Copy, Share, Ask again, Forget) | new |
| 27 | Trace Peek | `ShDrawer` (detents .6 / .95) with content per kind (13.x / 4.4) | new |
| 28 | Toast (Undo, pairing result, copied) | `Toaster` (Sonner) with `action` button | fix |
| 29 | Left menu | `ShSidebar(side: .left)` + `ShSidebarHeader / Content / Group / GroupLabel / Menu / MenuItem / MenuButton / MenuBadge / Footer / Separator` | new |
| 30 | Menu search entry | `ShSidebarMenuButton` -> opens `ShCommand` in `ShDrawer` | new |
| 31 | Language switch | `ShToggleGroup(outline, sm, single)` (EN / 中文) | new |
| 32 | Pairing status | `ShItem(size: .xs)` + `ShItemMedia(.icon)` | new |
| 33 | Memory day groups | `ShAccordion` + `ShItemGroup` + `ShItem(size: .xs)` | new |
| 34 | Search | `ShCommand` (`ShCommandInput`, `ShCommandList`, `ShCommandGroup`, `ShCommandItem`, `ShCommandEmpty`) | new |
| 35 | Calendar | `ShDrawer` + `ShCalendar` (day dots = lieflat L17 mini) | new |
| 36 | Tasks list | `ShTabs` (Active / Done) + `ShItemGroup` of `ShItem(.outline)` + `ShBadge` | fix/new |
| 37 | Task detail | `ShDrawer` + `ShCollapsible` steps + `HiTickGauge` + `ShButton` | new |
| 38 | Approvals page | `ShItemGroup` of `ShItem(.outline)` + `ShButton(default, sm)` / `ShButton(ghost, sm)`; resolved in `ShAccordion` | new |
| 39 | Agents | `ShItemGroup` + `ShAvatar` (bot icon) + `ShBadge(outline)` trust; detail `ShDrawer` + `ShToggleGroup(outline, single, 4)` T0-T3 + `ShTable` | new |
| 40 | Trust raise confirm | `ShAlertDialog` (T2); T3 = Face ID flow existing (`DeviceAuth`) + `ShDrawer` scope/expiry | new |
| 41 | Settings | `ShFieldGroup` / `ShField` (label, description, control) + `ShItemGroup(.outline)` + `ShSwitchStyle` + `ShToggleGroup` | new |
| 42 | Pairing | `ShDrawer` + `ShInputOTP` + `ShButton`; invalid = Error shake 12 | new |
| 43 | Insights | `HiChartCard` (four-piece) + `HiRungBars` / `HiHairlineLine` / `HiTickGauge` / `HiDotWaffle` | new |
| 44 | Tables | `ShTable` | new |
| 45 | Empty states | `ShEmpty` (`ShEmptyMedia(.icon)`, `ShEmptyTitle`, `ShEmptyDescription`, `ShEmptyContent`) | fix |
| 46 | Loading | `ShSkeleton` (+ Skeleton reveal 14), `ShSpinner` | ok/new |
| 47 | Alerts (Settings only, menu Tasks unpaired) | `ShAlert` (default variant, never red banner) | ok |
| 48 | Separators / day labels | `ShSeparator`, `ShSeparator(label:)` | fix |
| 49 | Kbd hints (iPad) | `ShKbd` | ok |
| 50 | Thumbnails (screenshot/photo) | `ShAspectRatio` (helper) + `rounded-md` image + `ShSkeleton` placeholder | new tiny |

### 2.6 New and fixed Sh* components: anatomy, tokens, API (frozen by WP0)

Registry values marked (r) come from the shadcn new-york-v4 registry as audited in R2 and must be re-verified by WP1 against `ui.shadcn.com`; touch deviations are documented in the Touch column (visual size stays registry, hit target >= 44).

| Component | Anatomy | Tokens | Touch / notes |
|---|---|---|---|
| `ShButton` (fix) | variants default/secondary/outline/ghost/destructive/link; sizes sm 32, default 36, lg 40, icon 36, iconSm 32, **iconLg 40**; `shape .rounded/.pill`; `loading` (ShSpinner replaces label) | text 14/20 500; radius md 8 (pill = h/2); outline = border + `shadow-xs`; ghost pressed `accent`; disabled .5; focus ring 3 pt `ring`/50 | hit >= 44 via `contentShape`; **remove `.brand`** |
| `ShBadge` (fix) | variants default/secondary/outline/destructive; sizes `.default` (h 22, px 8, text 12/500, radius **md 8** not capsule), `.marker` (16 x 16, radius 4, Geist Mono 11/600, outline, `muted`/60 bg when pressed) | border 1 pt `border` | marker hit 44 x 44 (6.2); remove `.brand` |
| `ShDot` (new) | circle 6/8/10, `brand` fill, optional pulse (recording 14: 1000 ms, min .5) and pop-in (03) | `brand` | the only red component; `accessibilityLabel` required |
| `ShItem` family (new) | `ShItemGroup > ShItem(variant default/outline/muted, size default/sm/xs) > ShItemMedia(variant default/icon/image) , ShItemContent > ShItemTitle + ShItemDescription , ShItemActions`; `ShItemHeader/Footer/Separator` | rounded-md 8; padding default 16/16, sm 12/16 gap 10, xs 8/12 gap 8 (r); media icon 32 x 32 radius 6 border `border` bg `muted`; media image 40 x 40 radius 6; title 14/20 500; description 13/18 muted clamp 2 | row min height 44 (xs/sm get 44 hit) |
| `ShSidebar` family (new) | `ShSidebarProvider(isOpen: Binding<Bool>, progress: Binding<CGFloat>)`, `ShSidebar(side: .left)` overlay panel 288 with scrim, `ShSidebarInset`, `Header/Content/Footer/Group/GroupLabel/GroupContent/Menu/MenuItem/MenuButton(isActive:)/MenuBadge/Separator/Trigger` | panel bg `sidebar`, border-r `sidebarBorder`, `shadow-lg`; header p 8 gap 8; MenuButton visual h 32 text 15 gap 8 icon 16 radius md, active bg `sidebarAccent` weight 500; GroupLabel h 32 text 12 muted; MenuBadge h 20 min-w 20 radius md text 12 tabular | MenuButton hit height 44; scrim `black` 50 % x progress |
| `ShSheet(side:)` (new) | overlay container (left/right/top) used by the sidebar; `ShSheetContent/Header/Footer` | overlay black/50, `shadow-lg`, border | drag-follow API: `progress` binding; bottom sheets use `ShDrawer` |
| `ShDrawer` (new) | wraps native `.sheet` + `presentationDetents([.fraction(0.6), .large])`; `ShDrawerHandle` (100 x 8, `muted`, radius full, mt 16, native indicator hidden), `ShDrawerHeader/Footer` | `popover`/`background`, top radius 10, border-t, header p 16 gap 6, footer p 16 gap 8 | keeps interactive dismiss; menu pan disabled while presented (7.3) |
| `ShHoverCard` (new) | custom overlay: `ShHoverCard(isPresented:, anchor:) { content }`; arrow none | w 288, p 16, radius md, border, `popover`, `shadow-md`; clamp x to 24..404; flip above/below; Tooltip 17 timing; origin at anchor | triggers: tap and long-press (>= 0.25 s); dismiss on outside tap / scroll / any drag |
| `ShTooltip` (new) | chart value tooltip | bg `foreground`, text `background` 12/16, px 12 py 6, radius md | long-press on chart mark |
| `ShDropdownMenu` (new) | `ShDropdownMenu { trigger } content: { ShDropdownMenuItem(icon:, title:, role:), ShDropdownMenuLabel, ShDropdownMenuSeparator }` | min-w 128, p 4, radius md, border, `popover`, `shadow-md`; item radius sm 6, px 8, text 14/20, icon 16 muted; destructive item `destructive` | touch scale: item height 40 (r: 32), hit 44; Menu dropdown 05 / Plus morph 20; also anchored at a point for long-press (`anchor: .point`) |
| `ShInputGroup` (new) | `ShInputGroup { addon(.start) ; ShTextarea ; addon(.end) }` | radius xl 14 (field radius md for non-composer), border `input`, `shadow-xs`, focus ring; min height 56; textarea 17/24, 1..5 lines | bridges the v3 `UITextView` (IME, CJK marked text) inside `ShTextarea` |
| `ShCollapsible` / `ShAccordion` (new) | trigger + content; Accordion single/multiple; chevron morph | trigger min 44; content blur 2 (Accordion 21, 250 ms) | `ShAccordionItem(id:)` |
| `ShToggleGroup` / `ShToggle` (new) | single/multiple, `outline` and `default` variants, sizes sm 32 / default 36 | joined, border, selected `accent` + weight 500 (Tabs sliding 16) | hit 44 per segment |
| `ShCommand` (new) | `ShCommandInput` (search icon, h 44), `ShCommandList`, `ShCommandGroup(heading)`, `ShCommandItem`, `ShCommandEmpty`, `ShCommandSeparator` | item px 8 py 10 radius sm; heading 12 muted | used inside `ShDrawer` (.95) |
| `ShCalendar` (new) | month grid, header (month, prev/next ghost iconSm), weekday row, day cells | cell 44 x 44 (visual 36), selected `primary`, today `accent`, outside month `mutedForeground` 50 %, dot 4 pt under number for days with notes (lieflat L17 mini, `foreground`) | week starts per `Calendar.firstWeekday`, locale `.hi` |
| `ShAlertDialog` (new) | `ShAlertDialog(isPresented:) { title, description, cancel, action(role) }` | max-w 320 (r: lg), p 24, radius lg 10, border, `shadow-lg`, overlay black/50 | Modal 06; no X |
| `ShField` family (new) | `ShFieldSet`, `ShFieldGroup`, `ShField(orientation)`, `ShFieldLabel`, `ShFieldDescription`, `ShFieldError`, `ShFieldSeparator` | label 14/20 500, description 13/18 muted, gap 8, group gap 20 | |
| `ShInputOTP` (new) | slots `ShInputOTPSlot`, 6 (length read from existing PairingSheet) | slot 40 x 48 (hit 44), first/last rounded md, border `input`, active ring | Error shake 12 on invalid |
| `ShTable` (new) | `ShTable > ShTableCaption, ShTableHeader > ShTableRow > ShTableHead, ShTableBody > ShTableRow > ShTableCell, ShTableFooter` | lieflat skin (2.8): no card, no zebra, no cell borders; head Geist Mono 11 caps +0.08em muted; rule 0.5 pt `border` under head and between rows; row min 44; numbers right aligned Geist Mono tabular; selected `muted`; caption = source line (Mono 11 caps muted) | max 3 columns at 428 wide; horizontal scroll never used |
| `ShProgress` (new) | linear (h 8, `primary`/20 track, `primary` fill, radius full) and `.ring` (3 pt stroke around a 40 pt button) and `HiTickGauge` skin | | hold-to-approve ring fills 0 -> 1 in 1.2 s |
| `ShSpinner` (new) | `loader-circle` rotating 1 s linear | 16 pt `mutedForeground` | Reduce Motion: static `loader-circle` |
| `ShAvatar` / `ShAvatarGroup` (fix/new) | 20/24/32 pt, radius full or md; group `-space-x-1.5`, `ring-2 ring-background`, max 3 + overflow count | `muted` fallback | used for source kinds |
| `ShEmpty` (fix) | `ShEmptyHeader > ShEmptyMedia(.default/.icon) + ShEmptyTitle + ShEmptyDescription`; `ShEmptyContent` | media 40 x 40 radius lg `muted` icon 24; title 18/28 500 -> 16/24 500 (touch scale, documented); padding 24; optional dashed border | |
| `ShSeparator` (fix) | + `label:` variant (centred small mono caps) | 1 pt `border` | |
| `Toaster` (fix) | + `action: (label, handler)`, + loading state, swipe-to-dismiss, max 1 visible | w 356 max, p 16, radius lg, `popover`, border, `shadow-lg` | Toast 22 |
| `ShRow` | deprecated; deleted at cleanup | | |
| `ShChart` / `HiChart*` (new, 2.8) | `HiChartCard(title:subtitle:source:){ chart }`, `HiRungBars`, `HiHairlineLine`, `HiTickGauge`, `HiDotWaffle`, `HiHeatCalendar`, `HiBarcodeLevel`, `HiChartTokens` | 2.8 | VoiceOver descriptor + "Show as table" |

Swift API surface frozen by WP0 (stubs compile with these exact signatures; WP1 replaces bodies):

```swift
// Buttons / badges / dot
ShButton(_ title: String? = nil, icon: LucideIcon? = nil, variant: ShButtonVariant = .default, size: ShButtonSize = .default, shape: ShButtonShape = .rounded, loading: Bool = false, action: @escaping () -> Void)
ShButtonSize: sm, default, lg, icon, iconSm, iconLg      ShButtonShape: rounded, pill
ShBadge(_ text: String? = nil, icon: LucideIcon? = nil, variant: ShBadgeVariant = .default, size: ShBadgeSize = .default)   // ShBadgeSize: default, marker
ShDot(size: CGFloat = 8, pulsing: Bool = false)

// Items
ShItemGroup { ShItem(variant: ShItemVariant = .default, size: ShItemSize = .default, action: (() -> Void)? = nil) { ShItemMedia(.icon(LucideIcon) | .image(Image) | .none); ShItemContent { ShItemTitle(String); ShItemDescription(String) }; ShItemActions { ... } } }

// Overlays
ShDrawer(isPresented: Binding<Bool>, detents: ShDrawerDetents = .mediumLarge) { content }   // View.shDrawer(isPresented:detents:content:)
ShHoverCard(isPresented: Binding<Bool>, anchor: CGRect) { content }                           // View.shHoverCard(isPresented:anchorID:content:)
View.shAlertDialog(isPresented:, title:, description:, cancel: String, action: ShAlertAction)
ShDropdownMenu(anchor: ShMenuAnchor = .trigger | .point(CGPoint)) { trigger } content: { items }   // View.shDropdownMenu(isPresented:anchor:content:)
Toaster.show(_ title: String, kind: ToastKind = .normal, action: (String, () -> Void)? = nil)

// Sidebar
ShSidebarProvider(isOpen: Binding<Bool>, progress: Binding<CGFloat>) { ShSidebarInset { page } ; ShSidebar { header; content; footer } }
ShSidebarTrigger()                                  // reads provider; morph by progress
ShSidebarMenuButton(icon: LucideIcon, title: String, isActive: Bool = false, action: () -> Void) ; ShSidebarMenuBadge(Int)

// Inputs
ShInputGroup(radius: ShRadius.Kind = .xl) { start: { ... } ; ShTextarea(text:, placeholder:, lines: 1...5, onSubmit:) ; end: { ... } }
ShToggleGroup(selection: Binding<T>, items: [(T, String, LucideIcon?)], variant: .outline, size: .sm)
ShCommand(query: Binding<String>) { groups }       ShCalendar(selection: Binding<Date?>, markedDays: Set<DateComponents>, onMonth: (Date)->Void)
ShField(_ label: String, description: String? = nil, orientation: .vertical | .horizontal) { control }
ShInputOTP(value: Binding<String>, length: Int = 6, isInvalid: Bool = false)
ShCollapsible(isOpen: Binding<Bool>) { trigger } content: { body }      ShAccordion(openIDs: Binding<Set<String>>) { ShAccordionItem(id:) {...} }

// Table / charts
ShTable(caption: String? = nil, columns: [ShTableColumn]) { rows }      ShTableColumn(title:, alignment: .leading|.trailing, mono: Bool)
HiChartCard(title:, subtitle: String?, source: String) { chart } ; HiRungBars(rows: [(label: String, value: Int)], unit: Int) ; HiHairlineLine(points: [(Date, Double)], highlightWeekday: Int?)  /* polish: catmull-rom, no per-point markers, solid dots only on the highlighted weekday (default: last point), y labels */
HiTickGauge(value: Double, ticks: Int = 10) ; HiDotWaffle(parts: [(String, Int)]) ; HiHeatCalendar(counts: [Date: Int]) ; HiBarcodeLevel(level: Double) // 0...1 live
```

### 2.7 Icon map (every icon -> Lucide name, via `MorphIcon`; morph pairs)

No emoji, no SF Symbols (lint). Static icons use `Icon(.name)`; any icon that changes with state goes through `MorphIcon`. Sizes 16 (menu, items), 20 (trigger), 24 (primary button glyph at 20). Stroke 2 default; `absoluteStrokeWidth` 1.5 for 16 pt.

| Where | Icon | Morph pair (spring) |
|---|---|---|
| Menu trigger | `panel-left` | `panel-left <-> panel-left-close`, driven by sidebar `progress` (`MorphIconFrame`) |
| Attach | `plus` | `plus <-> x` (snappy); during recording `x` = discard |
| Primary round button | `mic` | `mic <-> arrow-up` (text present), `arrow-up -> loader -> check -> arrow-up` (ask pending, done 800 ms), `mic <-> square` (recording), `arrow-up <-> square` (stop generating), `mic <-> mic-off` (denied) |
| Trace glyph | by kind: voice `audio-lines`, note `pen-line`, screenshot `scan-text`, photo `camera`, link `link`, paste `clipboard-paste`, Show & Tell `screen-share`, ask `quote`, task `circle-dashed` / `loader-circle` / `circle-check` / `circle-alert`, approval `shield-check`, offline `cloud-off` | trace swap uses Text swap 04 + `check` Success check 10 on keep (the glyph morphs `pen-line -> check` then back) |
| Sources line | stack of kind icons; `chevron-down` | `chevron-down <-> chevron-up` (smooth; needs Procrustes rotation) |
| Privacy | `shield-check` | `shield-check <-> shield-alert` (smooth) |
| Source kinds | `file-text` (note), `mic`, `image`, `link`, `camera`, `bot` | static |
| Source drawer actions | `external-link` (Open original), `trash-2` (Forget) | static |
| Copy | `copy` | `copy -> check` (1.5 s, snappy) |
| Menu items | Home `house`, Tasks `list-todo`, Approvals `check-check`, Memory `book-open-text`, Calendar `calendar-days`, Insights `chart-no-axes-column`, Agents `bot`, Settings `settings`, New note `square-pen`, Search `search`, Language `languages` | `search <-> x` in `ShCommandInput` when text present; row disclosure `chevron-right <-> chevron-down` (rotation) |
| Connectivity / pairing | `wifi` / `cloud-off` / `link` | `wifi <-> wifi-off` |
| Tasks | `circle-dashed` queued, `loader-circle` running, `circle-check` done, `circle-alert` failed, `hourglass` waiting | `circle-dashed -> loader-circle -> circle-check / circle-alert` (smooth) |
| Trust | `lock` / `lock-open` | `lock <-> lock-open` on change |
| Playback | `play` / `pause` | `play <-> pause` |
| Calendar nav | `chevron-left`, `chevron-right` | static |
| Empty states | `inbox`, `book-open-text`, `bot`, `list-todo` | static |
| Misc | `info`, `triangle-alert`, `circle-x`, `eye` / `eye-off`, `table-2` (Show as table), `chart-line` | `eye <-> eye-off`; `table-2 <-> chart-no-axes-column` |

Icons to add to `gen_icons.py` ICONS (Lucide names missing today, R2 3.4): `panel-left`, `panel-left-close`, `house`, `list-todo`, `check-check`, `inbox`, `languages`, `quote`, `book-open-text`, `external-link`, `circle-x`, `hourglass`, `cloud-off`, `shield-alert`, `calendar-days`, `chart-no-axes-column`, `chart-line`, `table-2`, `square-pen`, `mic-off`, `wifi-off`, `lock-open`, `loader-circle` (if absent), `arrow-down-to-line` (not needed), `message-square-text` (not needed). Drop `panelRight`.

**MorphIcon work ladder** (must-fix 9, priority order; each rung independently shippable): (1) Procrustes alignment + shortest-turn for `chevron-down <-> chevron-up`, `chevron-right <-> chevron-down`, `plus <-> x`; (2) `panel-left <-> panel-left-close` with a pre-aligned path pair and `MorphIconFrame(progress:)`; (3) cost-based pairing for `mic <-> square`, `mic <-> arrow-up`; (4) `copy -> check`, `shield-check <-> shield-alert`; (5) corner anchors + velocity carry + `absoluteStrokeWidth`. Anything not done by the WP1 deadline falls back to **Icon swap 09** (250 ms, scale .25 -> 1, blur 2, ease-in-out) for that pair only. Rungs 1 and 2 are required for WP1 acceptance.

### 2.8 Chart and table style (lieflat-charts tokens reproduced in SwiftUI)

Values from `mono-tokens.js` mapped by R2 1.3. Charts live only on Insights, Agents, Settings, Tasks and in the Peek/Source drawers, never on Home (A1).

| lieflat | Hi / SwiftUI |
|---|---|
| Card | no chrome by default (sits on `background`); grouped = `ShCard` radius xl 14. Four-piece anatomy mandatory: **title** (conclusion, Geist 16/22 600, -0.02em), **subtitle** (legend inline, parts separated by " · ", Meta 13 muted), **chart**, **source line** (Geist Mono 11/16 500 caps +0.08em `mutedForeground`, e.g. `ON THIS PHONE · UPDATED 21:04`) |
| Marks | grey ladder (2.1), darkest = most important; capsule ends (one end only for bars), width >= 6; Lupi hairline data 0.6 pt; Glance 2 pt; grid 0.5 pt `border`, horizontal only; no axis lines, no ticks |
| Labels | axis Geist 11/600 muted; values Geist Mono 11/700 `foreground` tabular; direct labels beat legends |
| Forms | default Lupi Basics: Rung Bars F1 (`Canvas`, one rung = N units), Hairline Line F2 (Swift Charts `LineMark` 0.6 pt, hollow `PointMark` weekends), Tick Gauge F11 (`Canvas`), Dot Waffle G4 (`Canvas`), Stacked Rungs F7, Heat Calendar L17 (Canvas / calendar cell dot), Barcode L3 (live level) |
| Tooltip | `ShTooltip` (INK/PAPER inverted = `foreground`/`background`), press-and-hold selects a mark (`chartXSelection`), haptic `.selection`, pinned 2 s then fades (close 50 ms) |
| Numbers | locale `NumberFormatter`, compact above 9,999 (12.4k), true minus, units in label |
| Empty / loading | grid skeleton at 40 % ink + one muted sentence in the subtitle slot; `ShSkeleton` of the chart's bounding shape with Skeleton reveal 14 |
| Reveal | first draw 500 ms smooth-out, bars stagger 40 ms, dots 12 ms, line via `trim` 500 ms; replay on tap; data change uses Donut 35 / Card resize 01 semantics; Reduce Motion: instant |
| Accessibility | each chart: `accessibilityLabel` = title + subtitle, `AXChartDescriptorRepresentable`, ghost `ShButton` "Show as table" (`table-2` morph) that swaps in `ShTable` |
| Table | `ShTable` (2.6): header Mono 11 caps; 0.5 pt rules; row 44; numbers right aligned Geist Mono; caption = source line; max 3 columns else `ShItem` rows |
| Licence | PolyForm Noncommercial: values and discipline only, no code or templates copied; credit line "Style reference: lieflat-charts (PolyForm Noncommercial 1.0.0)" in `THIRD-PARTY-NOTICES.md`; **owner decision before any commercial release** |

### 2.9 Dark mode

All colors dynamic via `Color.sh`. Sidebar tokens carry dark values (2.1). Scrim `black` 50 % in both modes (dark: 60 %). Chart ladder reverses (2.1). Shadows in dark use border only (shadcn). Brand red dark `#FF3B2B`. Every scene in sections 12.4-12.6 is shot light and dark. Contrast verified by `scripts/check-contrast.py` on screenshots (muted text on `background` >= 4.5:1 in both modes).

---

## 3. Home and every state (428 x 926)

### 3.1 Home skeleton (rest, no keyboard)

```
y     x:0         24                      404  428
0   +-----------------------------------------+
    | status bar / notch (system, inset 47)   |
47  | [panel-left]                            |  top bar 44 high; trigger hit x 8..52; ShDot (8) at x 40..48, y 54..62 when something waits
91  |                                         |
99  | (glyph) Trace: one line, 15/22 muted    |  Trace row y 99..143 (hit 44), glyph 16 + 8 gap, tail-truncate, 1 line (2 from AX1)
143 |                                         |
152 | .........................................|  Stage zone y 152 .. (composerTop - 32 = 788)  content BOTTOM-ANCHORED, grows up
    | .........................................|  empty paper (>= 60 % idle)
    |                                         |
740 |  Good evening.                          |  Stage 32/40, x 24, width 380; baseline of last line at y <= 788
788 |                                         |
820 | +-------------------------------------+ |  composer x 16..412, rest 56 high
    | | (+)  Say or write anything     (mic)| |  plus centre (44,848) | field x 72..336 | primary centre (384,848)
876 | +-------------------------------------+ |
892 | home indicator (system) 34              |
926 +-----------------------------------------+
```

Rules: nothing exists on the right edge. No logo (A10). No day markers, no counts, no chips. The Trace row exists only when there is something to trace (first run: absent; the Stage zone does not move).

### 3.2 Composer states and the primary button (A12)

| State | Leading (centre 44,848) | Field (x 72..336) | Primary (centre 384,848) |
|---|---|---|---|
| Rest | `plus` ghost | placeholder "Say or write anything" | `mic` default pill |
| Focused, empty | `plus` | caret | `mic` |
| Typing | `plus` | text 17/24 up to 5 lines (grows up, bottom fixed) | `arrow-up` (mic -> arrow-up morph) |
| Ask pending / streaming | `plus` (disabled .5) | text cleared; placeholder "Ask or add" | `square` (stop generating), `arrow-up <-> square` |
| Recording (hold) | `x` (plus -> x), pressed = discard | `HiBarcodeLevel` ticks 24 high, centred y 836..860, plus mono timer "0:07" right aligned in the field | `square` (mic -> square), pill stays 40; ring 56 pulse is NOT used |
| Recording (locked) | `x` discard (+ Undo toast) | same | `square` = keep |
| Approval pending | unchanged (never dimmed) | unchanged | unchanged (mic) |
| Unavailable mic (denied) | `plus` | placeholder | `mic-off` outline; tap -> Notice (5.7) |

Long-press (>= 0.4 s) on the primary button when text is present opens `ShDropdownMenu`: **Keep** (`pen-line`), **Ask** (`quote`), **Hand to agent** (`bot`, only when paired or queue-capable). Selecting sends with that intent. Default send uses `IntentRules.predict` (existing).

### 3.3 State wireframes (EN light; y values are top of the element)

**S1. First run** (fresh install, 3 elements, no Trace, no tour)
```
47   [panel-left]
..   (paper)
660  Hi.                              Stage 32/40 500
704  I keep what you tell me on       Meta 13/18 muted, x 24, width 380
722  this phone.
820  +-----------------------------------+
     | (+)  Say or write anything  (mic) |
876  +-----------------------------------+
```
Stage text reveal = Texts reveal 18 (500 ms, 12 pt, stagger 40, blur 3). No mic ring pulse, no rotating placeholder. Mic permission is requested only on the first mic press.

**S2. Returning, idle** (greeting only when `GreetingPolicy` allows; otherwise the Stage is empty paper)
```
47   [panel-left]
99   (audio-lines) Kept: voice, 0:42      Trace
..
748  Good evening.                        Stage (absent when GreetingPolicy = none)
820  [composer rest]
```

**S3. Just kept (typed note)**: Stage empty. The text flies out of the composer and lands as the Trace (Input clear dissolve 13: out 400 ms, 12 pt up, blur 2 on the composer text only; Trace Text swap 04). The Trace glyph morphs `pen-line -> check` (Success check 10, 500 ms) then back to `pen-line` after 1.5 s (cause: the send). Light haptic. Trace: `(pen-line) Kept: Remind me to call Aria ab…`.

**S4. Typing** (keyboard closed or open; composer is the single text source)
```
47   [panel-left]                         trigger 40 %
99   (quote) You asked: where is the c…   Trace 50 %
..   (greeting hidden; an answer on Stage dims to 40 % and keeps size)
820  +-----------------------------------+
     | (+)  where is the contract?  (^)  |   primary = arrow-up
876  +-----------------------------------+
```
First keystroke: greeting fades out (Text swap 04 reversed, 150 ms); an Ask answer on Stage dims to 40 % opacity (150 ms), size unchanged; Trace 50 %. Send restores everything per its cause.

**S5. Typing, keyboard open, 3 lines** (keyboard top y 590, composer bottom 582)
```
152  [Stage zone 152..~430, content dimmed 40 % or empty]
486  +-----------------------------------+   composer top = 582 - 96 (3 lines: 24x3 + 24 pad)
     | (+)  Remind me to call Aria        |
     |      about the contract and ask     |
     |      whether the deadline moved (^)|   primary centre (384, 562) = bottom - 20
582  +-----------------------------------+
590  [ keyboard 336 ]
```
Stage zone bottom = composerTop - 32 = 454. The Stage content scrolls inside if needed.

**S6. Recording (hold), live transcript** (A12: primary stays put; pager locked)
```
47   [panel-left] (40 %)
99   (hidden: Trace fades out)
152  (o) Listening · 0:07                 Meta 13, ShDot 8 brand pulsing at x 24..32; status text Text swap 04
..
596  I think the contract needs            Stage 32/40 (steps down per 2.3)
640  another look before Friday and I
680  should ask Aria whether the
720  deadline [moved|]                    last word = Shimmer 15 (pending), pace Streaming text 30
820  +-----------------------------------+
     | (x)  |.|||.||..|||.||.|||.|. 0:07 (■)|   level ticks, primary = square
876  +-----------------------------------+
```
No keyboard. The Stage zone bottom is composerTop - 32 = 788; transcript bottom-anchored; at 60 s it is scrolled to the end with the 24 pt top fade.

**S7. Release (voice)**: transcript holds 1.2 s (cause: release), then Input clear dissolve 13 moves it up into the Trace slot: `(audio-lines->check) Kept: voice, 0:42`. Stage returns to empty (or greeting never re-appears; GreetingPolicy is cold-open only). `check` morph, light haptic. During the 1.2 s the composer is already idle.

**S8. Asking: thinking** (after send as Ask; question moves to Trace immediately)
```
99   (quote) You asked: where is the contr…
..
748  Searching memory                     Stage 32/40 muted->foreground Shimmer 15; then "Reading 3 notes" then "Writing" (Thinking states 28: hold 2000, swap 150, gap 50, 8 pt, blur 2)
820  +-----------------------------------+
     | (+)  Ask or add               (■) |   primary = square (stop)
876  +-----------------------------------+
```
`Reading 3 notes` uses the retrieval count; no step is shown that did not happen. First token replaces the status via Text swap 04.

**S9. Streaming**: text is `HiFlowText` (6.2) at Stage M 28/38; words arrive by Streaming text 30 (gap 60 ms, fade 350, blur 1 on the 12 words in flight only); markers appear with the word they follow (scale .9 -> 1, 150 ms, no layout shift: marker width is reserved). Size steps down only (2.3).

**S10. Answer, sources collapsed** (A5, 3 sources add exactly 1 line of 24 pt)
```
99   (quote) You asked: where is the contract?     Trace (this is the previous exchange if any; see 4.2)
..
612  The contract is in your email note from
652  Monday[1], and Aria said the deadline
692  moved to Friday[2][3].                        Stage M 28/38, bottom-anchored
740  (o)(o)(o) 3 sources · on this phone      v    Sources line 13/18 muted, h 24, hit 44 (y 730..774)
788
820  [composer rest]
```
More in section 6 (expanded, marker preview, drawers).

**S11. Approval, low risk** (takes the Stage; composer untouched)
```
47   [panel-left](o)                      ShDot on trigger (waiting)
99   (quote) You asked: where is the c…   Trace = what was there before
..
548  Send the draft to Aria's agent?      Stage 32/40 (<= 3 lines)
632  T1 · reply expected today            Meta 13/18, then ShBadge(outline) "T1" inline before text
660
696  [ Approve ]   Deny                   Approve ShButton(default, lg) 120 x 40 (hit 44), Deny ShButton(ghost, lg); row y 696..740, gap 12; x 24
820  [composer rest, NOT dimmed]
```
Approve sits at y ~718 (far from the mic at y 848): a habitual mic tap cannot hit it.

**S12. Approval, high risk (hold)**
```
548  Delete 14 files in Drafts?           Stage 32/40
632  T1 · cannot be undone                Meta
696  [ Hold to approve ]   Deny           ShButton(default, lg) 188 x 40 with ShProgress(.ring) fill 0 -> 1 over 1.2 s; haptic ramp (existing HiHoldToConfirm); releasing early cancels; VoiceOver default action = Approve via confirm ShAlertDialog
```
Pager lock is set while pressed (A13).

**S13. Approval queue** (>= 2 pending): Stage shows the most urgent (highest risk, then oldest); Meta line reads `1 of 3 · T1`; Number subtle change 36 on the count. After a decision the next takes the Stage with Card resize 01 + Texts reveal 18. Order is deterministic: `risk desc, createdAt asc`.

**S14. Task draft (paired)**: Notice occupant: `Write to Aria about the contract` (Stage 32), Meta `For Mac mini · T1`, row `[ Send ]  Edit` (default + ghost lg). Send -> Trace `Sent to Mac mini` only after transport ack; before that the Trace says `Sending…` (`loader-circle`).

**S15. Task queued (unpaired)** (A7, P9: never "sent")
```
696  Write to Aria about the contract      Stage 32 (muted 60 %)
740  Queued. It goes when you pair.        Meta
756  [ Pair ]                               ShButton(outline, sm)
```
`Pair` fires route `.pairing` (opens the Pair Drawer, WP3). Trace becomes `(circle-dashed) Queued: Write to Aria…`. Menu Tasks badge +1.

**S16. Offline, Ask**: the question is saved; Stage: `Saved. I'll answer when you're back online.` (Stage M muted); Trace `(cloud-off) Offline. Will retry.` replaces the normal Trace (not stacked). No red. On reconnect the answer takes the Stage if the Stage is idle, otherwise it waits behind a Trace `Answer ready` (peek opens it).

**S17. Ask failed**: Stage `Couldn't reach DeepSeek.` (32) + Meta `Your question is saved.` + `ShButton(outline, sm)` "Retry". Trace -> `Question saved, not answered`.

**S18. Mic denied**: Stage `Microphone is off.` (32, muted); Meta `It is off for Hi.`; `ShButton(outline, sm)` "Open Settings" (system settings URL). The primary shows `mic-off`. Typing and every non-voice capture keep working. No instruction text (A9).

**S19. Peek Drawer from Trace** (4.4): `ShDrawer` at .6 detent over Home, Stage and composer visible behind scrim.

**S20. Left menu open**: section 7. **S21 pages**: sections 7-8.

### 3.4 Keyboard and rotation

Portrait only (as v3). With the keyboard open the Stage zone shrinks (2.2) and scrolls; the Trace row stays; trigger stays. iPad is out of scope (Cmd+B and Esc are supported for hardware keyboards because `ShSidebarProvider` exposes `toggle()`).

---

## 4. History policy

### 4.1 The rule

Vocabulary: **P** = Primary (on the Stage, full size, at most one). **S** = Secondary (the single Trace line, muted 15). **C** = Collapsed (not on Home; reached in Memory/Tasks/Approvals/Agents as one row per item). **H** = Hidden (never in product UI; Settings > Developer only). Home never scrolls to history (A2): the Stage scroll view scrolls only the current long answer. (Revised round 6, owner item 5: at rest A2 holds; scrolling up shows the history above the present, doc 33 "history".)

Product conflict (must-fix 27): the owner's standing "interactive note" direction is satisfied by Memory (the full, note-like, day-grouped log, reachable in 2 actions); the owner's v3 feedback ("history need not all show; primary/secondary; focus on the current task") governs Home. No scroll-back on Home. A demoted answer is reopened from the Trace (Peek) with its citations intact.

### 4.2 Continuity during a follow-up (must-fix 10)

An answer stays on the Stage until the next input is **sent** (typing only dims it). On send, the answer becomes the Trace (`You asked: <q36>`) and the Peek Drawer reopens it in full (answer + markers + sources + actions). Follow-ups ("and Friday?") therefore have the previous answer one tap away; nothing is lost.

### 4.3 Trace formatting and coalescing (`TraceFormatter`, HiCore, tested)

Trace text <= 48 graphemes + "…" (tail). Format `<Verb>: <body>`; Verb is one of Kept, You asked, Approved, Denied, Expired, Queued, Sent, Done, Failed, Offline. Receipts of the same type within 8 s coalesce: `Kept 3 notes`, `Kept: 6 screenshots`. A newer Trace replaces the older with Text swap 04 (old slides up 4 pt and blur-fades out, new fades in). The replaced item is never lost: it is in Memory/Tasks.

### 4.4 Peek Drawer content per kind (single Trace behaviour)

`ShDrawer` .6/.95. Header: `ShBadge(outline)` kind + mono date. Body per kind: note = text (Stage L typography), voice = transcript + `play <-> pause` + duration, screenshot/photo = `ShAspectRatio` image radius md + OCR snippet, link = title + host, Ask = question (Meta) + answer with markers + sources line + What was sent, task = status `ShBadge` + steps `ShCollapsible` + `HiTickGauge`, approval = decision + time. Footer: `ShButton(outline)` "Show in Memory", plus per kind: Ask -> `ShButton(ghost)` "Ask again"; Keep that looks like a question -> `ShButton(ghost)` "Ask this" (recovery for a wrongly Kept question, must-fix 12). A coalesced Trace opens a Peek list (`ShItemGroup`, xs rows).

### 4.5 History table: every item kind

Source of kinds: `ThreadMapper` in v3 (`SlipContent.swift`), `StreamEntry`, `03-v3-audit.md` section 2. "Rendering" is exact.

| # | Item kind | While active | After done | Exact rendering | Reached later |
|---|---|---|---|---|---|
| 1 | Typed note | S | C | no Stage occupant; Trace `Kept: <t28>…` + `pen-line -> check` | Memory (note row), Peek |
| 2 | Voice note, recording | P | S | Stage = live transcript (S6); after release Trace `Kept: voice, 0:42` | Memory (voice row + transcript + player) |
| 3 | Voice duration duplicate / "Kept your voice note. 0:03." | H | H | not rendered | n/a |
| 4 | Voice transcribing / failed | S while transcribing (`loader-circle`, `Transcribing…`) | Notice P if failed: `Couldn't transcribe.` + "Retry" | Meta | Memory (shows failed row with Retry) |
| 5 | Screenshot / photo (single) | S | C | Trace `Kept: screenshot` (`scan-text`) / `Kept: photo` (`camera`); Peek shows thumbnail | Memory (24 pt thumb row) |
| 6 | Screenshot burst | S | C | one coalesced Trace `Kept: 6 screenshots`; duplicate count H | Memory (one group row) |
| 7 | Show & Tell | P while recording (`Watching · 0:12`, ShDot) | S | Trace `Kept: show and tell, 1:20` | Memory |
| 8 | Share extension / paste / link / file | S | C | Trace `Kept: link, example.com` | Memory |
| 9 | Ack ("Kept.", "Evening.", `first.after`, `tip.tap`) | H as text | H | replaced by the Trace + `check` morph; no hero, no tips (A9) | n/a |
| 10 | Greeting | P at rest (cold open / > 30 min) | H (never traced) | Stage 32, <= 8 words | n/a |
| 11 | Ask question (yours) | S immediately after send | C | Trace `You asked: <q36>…` | Memory (Q + A pair), Peek |
| 12 | Ask thinking | P | P | S8 | n/a |
| 13 | Ask answer streaming / done | P | S on next input | S9/S10 | Memory, Peek |
| 14 | Ask failed / offline / no model / local | P (Notice) | S | S16/S17; local-offline results list up to 3 titles in Meta | Memory (question row with `circle-alert`) |
| 15 | Ask none (no sources found) | P | S | Stage `I couldn't find anything about that.` Meta `Searched 412 notes.` | Memory |
| 16 | Citation detail | on demand Drawer | closes | 6.4 | n/a |
| 17 | Privacy redaction line | folded into the sources line (`shield-check`) | n/a | 6.3 | Peek > What was sent |
| 18 | Approval waiting | P (Stage priority) | S | S11-S13 | Approvals page |
| 19 | Approval approved / denied | P 0.6 s with check (approve) / text swap (deny) | S | Trace `Approved: send draft` / `Denied: send draft` | Approvals page (resolved accordion) |
| 20 | Approval expired | S | C | Trace `Expired: send draft` | Approvals page |
| 21 | Task draft | P (Notice) | S | S14 | Tasks |
| 22 | Task queued (unpaired/offline/locked) | P once (S15) | S + menu badge | Trace `Queued: <t30>` | Tasks |
| 23 | Task sent / running | not on Stage (S only if just issued) | n/a | no Trace until done; menu Tasks badge counts; steps H on Home | Tasks (steps in Drawer) |
| 24 | Task done / result | S | C | Trace `Done: <t30>` + Success check 10; result text in Peek | Tasks > Done |
| 25 | Task failed | P (Notice) if user is present, else S | S | `Couldn't finish: <t24>.` + "Retry" + "Dismiss" (ghost) | Tasks |
| 26 | Task cancelled | H | H | not shown | Tasks (Done tab, muted) |
| 27 | Command receipt (transport ack) | S | C | Trace `Sent to Mac mini` (only after ack) | Tasks |
| 28 | Setting change (cloud answers, language) | Toast 3 s with Undo where reversible; language: text swaps live, no line | H | `Toaster` | Settings |
| 29 | Permission prompt (mic/notif/photos) | P (Notice) on first need | S if denied | S18 (mic); notification/photos similar one-liners | Settings |
| 30 | Permission denied recap | S | C | Trace `Microphone off` | n/a |
| 31 | Onboarding setup pair / step1-3 | P (Notice, first run only) | H | single sentence + one button, no wizard stack | Settings > Network |
| 32 | Session notices (voice undo, save failed) | inline `Undo` on the Trace row for 5 s ("Kept: voice, 0:42  Undo") / Notice P for save failed (`Couldn't save. Your text is kept.` + Retry) | S | | Memory |
| 33 | Delete undo row | Toast with Undo 6 s | H | | n/a |
| 34 | Day marker / `Yesterday` | H on Home | C | Memory uses `ShSeparator(label:)` and accordion days | Memory |
| 35 | Weekly digest | H on Home | C | Insights page | Insights |
| 36 | Pairing events (paired/unpaired) | Toast | H | | Settings > Network |
| 37 | Trust change | Toast | H | | Agents |
| 38 | Deleted source | n/a | n/a | inside a citation: row `This note was removed.` muted, no link (`ShEmpty` mini in Drawer) | n/a |
| 39 | Debug / diagnostics | H | H | | Settings > Developer |
| 40 | Language-change notice | H | H | | n/a |

Targets (tests): 20 turns -> Home = 1 Stage + 1 Trace; 3-source answer = +1 line; idle = trigger, greeting, composer (3 elements).

---

## 5. Current-task focus states

The Stage morphs in place, driven by the user's act (P11). Phases below give: what grows, what quiets, what the thumb sees, motion and its cause, how it returns.

### 5.1 Typing
- Grows: composer (1 -> 5 lines, Card resize 01, 300 ms smooth-out); text 17/24. **The Stage does not echo the text** (must-fix 20).
- Quiets: greeting leaves (Text swap 04 reversed, 150 ms); an answer dims to 40 %; Trace 50 %; trigger 40 % (still tappable).
- Thumb: `mic -> arrow-up` morph (snappy).
- Return: send -> Input clear dissolve 13 (text flies 12 pt up into the Trace); composer collapses; dim restored.
- IME: CJK marked text lives only in the `ShTextarea` (`UITextView` bridge from v3 `ComposerField`); no second text view exists, so no duplication or jitter.

### 5.2 Send, and Ask vs Keep (must-fix 12)
`IntentRules.predict(text, hasAgent:, looksLikeCommand:)` decides: question -> **Ask**, command verb with agent -> **Hand to agent**, else **Keep**. No chips. Override: long-press the primary (3.2) before sending. Recovery after the fact: Trace > Peek > "Ask this" (Keep -> also asks), or "Keep as note" on an Ask Trace. The ambiguity cost is therefore one long-press or two taps, not a dead end.

### 5.3 Recording + live transcript
- Cause: press-and-hold mic (existing `MicGesture`) or tap-to-lock. Pager lock = `session.mic.disablesPager` (unchanged).
- Grows: the transcript becomes the Stage (S6) via Streaming text 30; barcode level ticks replace the field; `ShDot` pulses (14: 1000 ms, min .5, the only idle-looping animation).
- Quiets: Trace fades out (150 ms); trigger 40 % but its dot stays visible; plus -> x.
- Thumb: `mic -> square`.
- Never displaced: an incoming approval waits (dot on trigger) and takes the Stage after the 1.2 s hand-off (5.5).
- Return: release -> 1.2 s hold -> Trace hand-off (S7). Discard (x or slide-cancel via existing MicGesture effect) -> Toast `Discarded` + Undo 6 s, no Trace.
- Language: `SpeechLanguage` (existing); the speech-language switch lives in Settings > General (deviation: not in the menu footer); no label on Home.
- Overflow: 2.3/2.4.

### 5.4 Asking + streaming
S8 -> S9 -> S10. Stop (`square`) cancels; the partial answer is kept and the Trace says `Stopped: <q30>`. If the user starts typing mid-stream the stream continues (it is the primary until sent); sending a new input ends it (partial kept as above).

### 5.5 Deciding an approval (A13)
Arbiter rules (`StageArbiter`, HiCore, pure, tested):

| Event | Stage outcome |
|---|---|
| approval arrives, Stage idle / greeting / done answer / notice | takes the Stage (current occupant -> Trace) with Card resize 01 + Texts reveal 18 |
| approval arrives during recording | waits; trigger `ShDot` shows; takes the Stage after the 1.2 s hand-off |
| approval arrives during thinking/streaming | waits for `askDone` (no interruption mid-stream), then takes the Stage; the answer goes to Trace `Answer ready` (Peek reads it) |
| 2+ pending | Stage = highest risk, then oldest; Meta `1 of N`; others only in Approvals page + trigger dot/menu badge |
| user sends Keep while approval pending | allowed; receipt goes to Trace; Stage unchanged |
| user sends Ask while approval pending | allowed; Trace shows `Asking…` (`loader-circle`); the answer waits behind the approval; Trace flips to `Answer ready`; Peek reads it; after the decision the answer takes the Stage |
| approve | low: Success check 10 beside the sentence 0.6 s -> Trace `Approved: …`; high: hold completes -> same |
| deny | Text swap 04 (150 ms) -> Trace `Denied: …`; no confirmation dialog |
| expire | Trace `Expired: …`, next approval (if any) takes the Stage |
The composer is never dimmed or blocked; voice and typing remain available.

### 5.6 Return to rest
Rest = Stage empty (or greeting at cold open) + Trace of the latest item. There is no auto-rest timer. Reserved optional Setting (not in v4.0): `Clear the page after idle` (off/5/10 min) that moves a finished answer to the Trace; never applies while an approval or unread result is pending. Greeting is never re-shown by a timer (A3).

### 5.7 Permissions and failure placement
First mic press shows the system prompts (speech + mic) with the existing pre-warm copy; no prompt at first launch; photo library access for screenshot capture is requested only when the user enables screenshot capture in Settings (on-device check 13.3 verifies zero prompts on a fresh install). Denied -> S18; recovery = `Open Settings` (system settings URL). Offline/unpaired -> S15/S16.

---

## 6. Ask answer and citations

### 6.1 Principle
The answer is typography, not a card. Evidence is a footnote: markers inline, one sources line, everything else on demand (A5). Data available today (`CitationModel`: id, title, kind, at, icon, deleted; `vault.get(id)`: userText/contentText, sourceApp, url, assets thumbnail; `AskRecord`: usedCount, redactedCount, blockedCount, model, citationIDs). Not available today and therefore **not designed in**: relevance score, per-sentence mapping (markers go where the model placed `[n]`; if a model returns none, markers appear at paragraph end), per-source redaction counts.

### 6.2 Markers and preview (`HiFlowText`, `ShBadge(.marker)`, `ShHoverCard`)
- **Layout**: `HiFlowText` is a custom `Layout` that flows word views and marker views and keeps "last word + marker" as one unbreakable unit. Streaming words are per-word views with Streaming text 30; finished answers over 400 words fall back to one `Text` per paragraph with markers appended at the paragraph end (documented fallback). **Prototype gate**: WP2's first deliverable is the `marker-spike` scene (3 paragraphs, 5 markers, EN + zh) reviewed before the rest of Home is built. If the Layout approach fails the gate, fall back to AttributedString superscript glyph runs (Geist Mono 11/600, `baselineOffset` 6) plus an `overlay` hit layer measured with `TextRenderer`; the visual (16 pt square border) is then replaced by the glyph run with a 0.5 pt underline-free border drawn via `TextRenderer`. Visual spec below applies to the primary approach.
- **Marker**: `ShBadge(outline, size: .marker)` 16 x 16, radius 4, 1 pt `border`, Geist Mono 11/600 `mutedForeground`, baseline raised 6 pt, 3 pt leading margin; **hit area 44 x 44** (`contentShape` overlay with negative padding, layout unchanged); pressed `muted`; numbers by order of first appearance; a repeated source reuses its number. Tap and long-press (>= 0.25 s) both open the preview.
- **Preview** `ShHoverCard`: opens from the marker (origin = marker centre; Tooltip 17: in 150 ms, scale .98, delay 80; travel 160 ms between adjacent markers; out 50 ms). Width 288, `popover`, `border`, `shadow-md`, radius md, p 16. Position: above the marker if there is room (>= card height + 8) else below; x clamped to 24..404 so the right gutter never clips. Content: one `ShItem(size: .sm)`: `ShItemMedia(.icon(kind))`, `ShItemTitle` (14/20 500, 1 line), `ShItemDescription` (13/18, 2 lines, matched excerpt), trailing Mono date `02 DEC`; footer `ShButton(ghost, sm)` "Open" + `external-link`. Dismiss: outside tap, scroll, drag, or another marker (card slides to it).
- **VoiceOver**: the answer is one element with the full text; markers are exposed via the Rotor "Sources" and `accessibilityCustomContent` ("Source 1: Contract email, 2 December"); Voice Control labels "Source 1".

### 6.3 Sources line (collapsed) and list (expanded)
```
y740  (o)(o)(o) 3 sources · on this phone          v      collapsed (13/18 muted, h 24, hit 44)

 expanded (Accordion 21, 250 ms, blur 2 inner, chevron morph)
      (o)(o)(o) 3 sources · on this phone          ^
      +----------------------------------------+
      | [doc]  [1] Contract email         02 DEC |   ShItem(.outline, .sm): media icon 32, title 14/500, marker square 16 left of title,
      |        "…signed copy is attached"        |   description 13 muted 2 lines (matched phrase in foreground), trailing Mono 11 date
      +----------------------------------------+
      | [mic]  [2] Voice, Aria call       30 NOV |   gap 8 between items (ShItemGroup)
      |        "deadline moves to Friday"        |
      +----------------------------------------+
      | [img]  [3] Screenshot             29 NOV |   screenshot/photo: ShItemMedia(.image) 40 x 40 thumbnail
      |        (thumb) Calendar view             |
      +----------------------------------------+
      (shield-check) 2 replaced · 1 blocked       What was sent    <- Meta row: ShBadge(secondary) shield + counts, ShButton(ghost, sm)
```
- Collapsed content: `ShAvatarGroup` of up to 3 kind icons (20 pt, `-space-x-1.5`, `ring-2 ring-background`), text `3 sources · on this phone`, `chevron-down`. The privacy part is the same line: `shield-check` 12 pt prefixes `on this phone`; when anything was blocked or could not be redacted the icon morphs to `shield-alert` and the text becomes `3 sources · 1 detail kept private`.
- Zero redactions and a local/offline answer: `on this phone` only.
- Expanded: item rows as above; Meta row beneath shows `ShBadge(secondary)` `2 replaced · 1 blocked` (counts from `AskRecord.redactedCount/blockedCount`; hidden when both 0) which opens What was sent (one tap), and the ghost button "What was sent" (same target).

### 6.4 Source Drawer
`ShDrawer` (.6 / .95). Content: `ShBadge(outline)` kind + Mono date + source app; blockquote (`border-l-2 pl-4`, 17/26) with the cited excerpt, matched phrase weight 600 (no highlight colour); `ShSeparator`; thumbnail `ShAspectRatio` radius md when an asset exists; footer `ShButton(outline)` "Open original" (opens the entry in Memory), `ShButton(ghost)` "Forget this note" -> `ShAlertDialog` (title `Forget this note?`, description `It will be removed from this phone. Answers that used it keep their text.`, Cancel / Forget destructive). **Deleted source**: marker still works; Drawer shows `ShEmpty` mini (`file-text`, `This note was removed.`), no actions. Excerpts use `userText` first (trusted), `contentText` as data (never rendered as instructions).

### 6.5 What was sent (privacy)
`ShDrawer` (.6). Title `What was sent` (Page title 20/600). Subtitle (Meta): `To DeepSeek · 3 of your notes`. `ShTable` (3 columns, lieflat skin):

| FIELD | SENT AS | STATUS |
|---|---|---|
| Name | `[PERSON_1]` | Replaced |
| Phone | `[PHONE_1]` | Replaced |
| Account | (not sent) | Blocked |

Rows come from `RedactionSession.modelView(of:detectors:)` recomputed per source (existing code path used by `showSent`); the table shows categories and placeholders only, **never original values** (the placeholder map never persists). Caption (source line): `SENT TO DEEPSEEK · 2 REPLACED · 1 BLOCKED · 21:04`. Above the table (optional, when >= 2 rows) `HiRungBars` of redactions by category (one rung = 1 item). For local/offline answers the Drawer reads `Nothing left this phone.` with `ShEmpty`.

### 6.6 Wireframes (full-screen; EN)

Collapsed: S10 (3.3). Marker preview:
```
 612  The contract is in your email note from
 652  Monday[1], and Aria said the dead-
         +--------------------------------------+   y 560..700  w 288, x clamped 24..404, origin = marker
         | [mic] Voice, Aria call        30 NOV |
         | "deadline moves to Friday…"          |
         |                           Open  [↗]  |
         +--------------------------------------+
 692  line moved to Friday[2][3].
```
Source Drawer (.6 detent, y 370..926):
```
 +--------------------------------------------+
 |              ======= (handle 100x8)         |
 |  [VOICE] 30 NOV · 21:04 · Hi voice          |
 |  | "deadline moves to **Friday**"            |  blockquote 17/26
 |  --------------------------------------------|
 |  [ Open original ]            Forget this note|
 +--------------------------------------------+
```
What was sent Drawer:
```
 |  What was sent                               |
 |  To DeepSeek · 3 of your notes               |
 |  FIELD       SENT AS          STATUS         |
 |  --------------------------------------------|
 |  Name        [PERSON_1]       Replaced       |
 |  Phone       [PHONE_1]        Replaced       |
 |  Account     (not sent)       Blocked        |
 |  SENT TO DEEPSEEK · 2 REPLACED · 1 BLOCKED   |
```

### 6.7 Answer actions
Long-press on the Stage answer (>= 0.4 s) opens `ShDropdownMenu` at the touch point: Copy (`copy -> check`), Share, Ask again, Forget. Not discoverable by design (A9); also present in Peek and Memory. Stage text is not selectable (so the menu pan and text selection never collide); Peek body text is selectable.

---

## 7. The left menu (swipe right)

> Superseded from ANet Hi 0.3.0: the sidebar, the swipe menu and the sibling pages were removed. The current navigation is
> described in `docs/design/navigation.md`.

Master: P1 (the thumb already swipes right), P3 (menu left, entered from the left, nothing on the right edge).

### 7.1 Model
`ShSidebarProvider` at the root. The sidebar is an **overlay** (shadcn Sheet side left, mobile width 288 = 18 rem): the page is never re-laid out. While open the page translates +16 pt (parallax, transform only) and a scrim `black` 50 % x progress covers it (dark 60 %). One shared `progress` (0...1) drives panel offset, scrim, parallax and the trigger morph `panel-left -> panel-left-close` (`MorphIconFrame(progress:)`).

### 7.2 Gesture spec (pure numbers live in `HiCore/Menu/MenuPanTargets.swift`, tested)

| Item | Value |
|---|---|
| Recognizer | UIKit `UIPanGestureRecognizer` installed on the key `UIWindow` (v3 `PagerPanInstaller` pattern, proven on device), `cancelsTouchesInView = true`. **Not** a SwiftUI `DragGesture`. |
| Start zones | (a) always: left edge strip x 0..28 on every page; (b) Home only: anywhere on the Stage zone and Trace row when the Stage is idle/greeting/answer/notice and none of the disable conditions holds. Pages other than Home: edge strip only (they contain scrollers and charts). |
| Intent test (`gestureRecognizerShouldBegin`) | begins when rightward travel dx >= 10 pt (slop) and dx > 1.5 x |dy| (angle < ~34 deg); otherwise vertical wins and the Stage scroll is never hijacked. Open panel: leftward drag uses the same test mirrored. |
| Follow | 1:1: `panelX = -288 + clamp(dx, 0, 288)`; progress = panelX-derived; scrim, parallax, trigger morph follow progress |
| Rubber band | past fully open: 0.3x resistance up to 12 pt then spring back; closing past 0: same; leftward drag when closed: 6 pt resistance only (teaches direction) |
| Commit | progress > 0.35 or release velocity > 400 pt/s opens; the same numbers close. Release uses `Motion.snappy` spring seeded with release velocity (no duration) |
| Haptics | `UISelectionFeedbackGenerator` tick once when progress crosses 0.35 in either direction; `.soft` impact on settle open; none on close |
| Close | drag left (anywhere on the panel or scrim), tap scrim, tap trigger, choose an item, Esc / Cmd+B (hardware keyboard) |
| Reduce Motion | drag still follows 1:1; settle is a 150 ms fade; no parallax, no morph (instant swap) |

### 7.3 Disable and claim order (must-fix 17, 22)

The pan **does not begin** when any of: composer focused or keyboard visible; text selection active (`UITextView.selectedRange.length > 0` or a selection menu showing); mic hold / recording / locked recording (`session.isPagerLocked`); hold-to-approve pressed; any `ShDrawer`, `ShAlertDialog`, `ShDropdownMenu`, `ShHoverCard`, Toast action being pressed; the touch begins inside a region tagged `.menuPanExclusion()` (horizontal scrollers, `ShCalendar` month swipe, `ShTable` if it ever scrolls) **unless** x <= 28. Claim order when several recognizers want the touch: (1) text input / selection handles; (2) `.menuPanExclusion()` children; (3) the menu pan (edge or Stage zone); (4) vertical scroll views (they never begin once (3) has begun, because (3) begins only on horizontal-dominant travel). The Stage text is not selectable, so Stage-wide rightward drag cannot fight selection; Peek body text is selectable but Peek is inside a Drawer (pan disabled).

### 7.4 No navigation stack: sibling pages (must-fix 5, 14)

`PageHost(session:, destination:)` swaps pages in place with Page side-by-side 08 (250 ms slide + 250 ms fade, 8 pt nudge, blur 3; outgoing exits toward the lower menu index, incoming from the higher). **There is no `NavigationStack`, no pushed page, no back button, no iOS edge-back gesture anywhere**, so the 28 pt edge cannot double-trigger. Every page has the same top bar (trigger left, title `Page title` 20/600 at x 60, optional trailing action). Detail content opens in bottom Drawers (entry Peek, task, agent, source, calendar, search, pair). Moving Memory -> Tasks = swipe + tap = 2 actions. Home is `destination = .home`; `Home` is the first menu item and "New note" focuses the composer on Home.

Sequence on item tap: panel closes (350 ms, smooth-out) and the page switch starts 150 ms into the close; scrim fades 150 ms; the trigger morph reverses with progress.

### 7.5 Anatomy (`ShSidebar`, 288 wide, y values for the panel)

```
x 0                         288
y 47  +----------------------------+
      | (smiley 24) Hi   [square-pen]|  ShSidebarHeader  y 55..111: logo 24 (brand red allowed), "Hi" 17/600, New note ShButton(ghost, iconSm) right (x 248..280)
 119  | [search] Search memory      |  ShSidebarMenuButton y 119..163 (opens ShCommand Drawer)
 175  | NOW                         |  GroupLabel 12/500 muted (h 32)
 207  | [house]       Home          |  y 207..251
 251  | [list-todo]   Tasks      2  |  MenuBadge (count, Number subtle 36)
 295  | [check-check] Approvals  1 ●|  only when count > 0 (hidden otherwise = emptiness); ShDot (waiting)
      | MEMORY                      |
      | [book-open-text] Memory     |  isActive = current page (never "last tab")
      | [calendar-days]  Calendar   |  opens ShDrawer(ShCalendar)
      | [chart-no-axes-column] Insights|
      | NETWORK                     |
      | [bot]          Agents    T1?|  (no badge; count only if pending trust prompt)
      |-----------------------------|  ShSidebarSeparator
      | [settings]     Settings     |  footer rows pinned to bottom, 44 each
      | (polish: no language toggle in the menu footer; Language lives in Settings > General, see deviations)
      | (wifi) Paired · Mac mini    |  ShItem(xs): wifi / wifi-off + text; unpaired shows "Not paired" + ShButton(outline, sm) "Pair"
      +----------------------------+
```
Items: visual height 32 (registry), **hit height 44**, icon 16, text 15, active `sidebarAccent` + weight 500, inactive weight 400 `mutedForeground`. First open runs Texts reveal 18 on items (stagger 40, 12 pt, blur 3) once per app launch; subsequent opens only slide. Zen rule: navigation only; no history lists, no previews, counts only (R2 4.4).

### 7.6 Destinations

| Item | Action |
|---|---|
| Home | `destination = .home` |
| Tasks / Approvals / Memory / Insights / Agents / Settings | page switch (7.4) |
| Calendar | switches to Memory (if not there) and opens the Calendar Drawer |
| Search memory | closes menu, opens the Search Drawer over the current page |
| New note (header) | `destination = .home`, composer focused |
| Language toggle | **Deviation (polish round 2)**: removed from the menu footer (zen: navigation only). The live switch is in Settings > General (menu, Settings, Language = 3 taps; accepted). Behaviour unchanged: `AppLanguage` live (Text swap 04, no restart); persists in `LanguageStore` |
| Pair (footer) | route `.pairing` -> Pair Drawer |
| Trigger | toggles; dot (`ShDot`) = pending approvals > 0 or unread result; mirrored in the menu rows |

### 7.7 Accessibility alternatives (VoiceOver / Voice Control / Switch Control / hardware)
- The trigger is a real button, labelled `Menu` (`Close menu` when open), 44 x 44, first in the VoiceOver order; Voice Control "Tap Menu"; Switch Control reaches it normally.
- Home root also exposes `accessibilityAction(named: "Open menu")` and `accessibilityScroll` is not hijacked.
- While open: focus moves into the panel (`UIAccessibility.post(.screenChanged)`); the scrim is `accessibilityHidden`; an `accessibilityAction(.escape)` closes. Closing returns focus to the trigger.
- Dynamic Type: rows scale, panel stays 288; at AX3 the footer language row stacks the toggle under the label.
- Reduce Motion / Reduce Transparency: 7.2 table; scrim solid 60 % under Reduce Transparency.
- Hardware keyboard: Cmd+B toggle, Esc close, arrow keys move between rows, Return activates.

---

## 8. Recall and Command flows

### 8.1 Recall: Memory, search, dates, Ask-instead

**Memory page** (`destination = .memory`). Top bar: trigger, title `Memory`, trailing `ShButton(ghost, iconSm)` `calendar-days` (opens Calendar Drawer).
```
y 91   [search] Search memory                    ShInputGroup (readonly; tap opens Search Drawer), x 16..412, h 44
y 147  412 notes, 38 this week                   HiChartCard title 16/22 600
       Voice · Text · Screens · Photos · Links   subtitle legend with " · "
       VOICE   |||||||||||   (rungs)             Rung Bars F1, one rung = 10 notes
       NOTE    ||||||||
       SHOT    |||||
       ON THIS PHONE · UPDATED 21:04            source line
y 330  Today                              v     ShAccordionItem (expanded): ShSeparator(label:) + rows
       (audio-lines) Voice, 0:42        21:04   ShItem(xs): media icon 24, title 1 line, trailing Mono time
       (pen-line)    Remind me to call… 20:41
       (scan-text)   [thumb 24] Screenshot 18:30
       Yesterday  · 6                    >      collapsed accordion with count
       Monday  · 4                       >
       NOVEMBER · 118                    >      month group (older than 14 days): expands to its day accordions
       OCTOBER  · 97                     >
```
- Scale (3+ months, ~600 entries): current 14 days are day accordions (today expanded); older days are grouped by month (Mono 11 caps header with count) that expand to day accordions; entries load lazily (`loadEarlier()` on the last visible month); the Rung Bars header is computed from `session.stats` (existing).
- Row tap -> `EntryPeekDrawer(session:, entryID:)` (WP2 frozen signature). Long-press -> `ShDropdownMenu` (Copy, Share, Forget).
- Empty -> `ShEmpty(book-open-text, "Nothing yet", "Notes appear here as you capture.")` with the chart skeleton at 40 % ink.

**Search Drawer** (`ShDrawer` .95 + `ShCommand`): input autofocused; groups by day (`ShCommandGroup(heading: "TODAY")` Mono caps); item = `ShCommandItem` with kind icon, title, trailing Mono time; select -> close Drawer, go to Memory, expand that day, open the Peek. **Ask instead**: the last row is always `(quote) Ask Hi: "<query>"`; selecting it closes the Drawer, goes Home and sends the query as Ask (route `.ask(String)`). Empty results: `ShCommandEmpty` "Nothing found." plus the Ask row. Search uses the existing `session.search` and `MemoryQuery`.

**Calendar Drawer** (`ShDrawer` .6 + `ShCalendar`): days with notes carry a 4 pt `foreground` dot (lieflat L17 mini; counts from `MemoryIndex`); today `accent`; selecting a day closes the Drawer and routes `.memory(day:)` (existing route) so the Memory page scrolls to the day, expanded. Month swipe is inside a `.menuPanExclusion()` region. Finding something from 3 months ago: menu > Calendar > month > day = swipe, tap, tap/swipe, tap; or search.

**Insights page** (`destination = .insights`): section 10 table rows I1-I6.

### 8.2 Command: tasks, agents, trust, unpaired honesty

**Tasks page**: `ShTabs` (Active | Done). Unpaired state first: `ShAlert` (default variant, `circle-dashed`, title `Not paired`, description `{n} tasks are queued on this phone. Nothing has been sent.`) with `ShButton(outline, sm)` "Pair". Rows: `ShItem(.outline)`: `ShItemMedia(.icon)` state morph (`circle-dashed -> loader-circle -> circle-check / circle-alert`), title, description `For Mac mini · 2 of 4 steps`, trailing `ShBadge`: queued (outline), running (secondary + `ShSpinner`), done (secondary), failed (destructive). Row tap -> **Task Drawer**: title, `HiTickGauge` progress (`4 of 6 steps`), steps `ShCollapsible` + `ShItem(xs)` with state icons and Mono times, result text, actions `ShButton(outline)` Retry (failed) / `ShButton(ghost)` Cancel (queued/running). Reorder of queued tasks (To-do reorder 37) is optional (P2).
**Approvals page** (`destination = .approvals`): top: pending approvals (same ordering as the Stage arbiter) as `ShItem(.outline)`: title sentence, description `T1 · Expires in 3 h` (Mono for the time), actions `ShButton(default, sm)` Approve + `ShButton(ghost, sm)` Deny; high risk: `Hold to approve` with the `ShProgress(.ring)`. Below: `ShAccordion` "Resolved" by day (Approved/Denied/Expired `ShBadge(secondary)`). Empty: `ShEmpty(check-check, "Nothing waiting.")`. This page is the system of record; Home shows only the head of the queue.
**Agents page**: `ShItemGroup`: `ShItem(.outline)` with `ShAvatar(bot)`, name, description `Last seen 2 min ago`, trailing `ShBadge(outline)` `T2` (shown only when trust is not T1, existing `TrustLevel.showsMeter`), `chevron-right`. **Agent Drawer**: header avatar + name; `ShTable` (2 columns, lieflat skin): `PAIRED SINCE`, `LAST SEEN`, `QUEUE`; **Trust** `ShField` with `ShToggleGroup(outline, single, 4)` T0 T1 T2 T3 (labels from existing `trust.s0..s3` strings under each segment in Meta); rules (existing `TrustChange`): lowering is free and instant (`lock-open -> lock` morph); T2 -> `ShAlertDialog` `Raise trust for {agent}?`; T3 -> `DeviceAuth` Face ID then a scope step (`ShToggleGroup(multiple)` of `send / calendar / files`) and expiry (`1 h / 8 h / 24 h`, <= 24 h, no permanent T3); Meta line: `Sending raw text, payments and deleting are never automatic.`; `ShButton(ghost)` `Take back` returns to T1 at once (existing). Unpaired: list shows `ShEmpty(bot, "No agents yet", "Agents you pair appear here.")` + `Pair`.
**Pair Drawer** (`ShDrawer` .6): `ShInputOTP` (length from the existing `PairingSheet` code) + `ShButton(default)` "Pair"; wrong code -> Error shake 12 (+6/-6/+4, revert hold 3000 then 280) + `ShFieldError` `That code didn't work.`; success -> Success check 10 + Toast `Paired · Mac mini`.
**Approvals never missed** (A13) — five independent channels: (1) Stage priority (5.5); (2) `ShDot` on the trigger, visible on Home and every page and during recording; (3) menu `Approvals` row with count + dot; (4) on pages other than Home a Toast `Approval waiting` with action `Review` (6 s, once per approval) that switches to Home/Approvals; (5) Approvals page. High-risk approvals require hold; low risk require a deliberate tap on a button placed away from the mic. Nothing auto-approves or auto-denies on a timer; `Expired` comes only from the server record.
**Unpaired honesty**: every surface that could imply delivery says Queued: Home S15, Tasks Alert, Agents Empty, menu footer `Not paired`, Trace `Queued: …`. `Sent` appears only after a transport ack (existing `CommandHub` rule; copy lint P9 extended to the V4 tables).

### 8.3 Settings page
`ShFieldGroup`s inside `ShItemGroup(.outline)`: **General** (Language `ShToggleGroup` EN | 中文 live; Speech language `ShToggleGroup` Auto | 中文 | English; Greeting `ShSwitchStyle`), **Capture** (every v3 capture toggle: screenshots, Show & Tell, share), **Privacy** (Redact before asking, Answer with DeepSeek `ShSwitchStyle`; Meta explains on-device redaction), **Network** (`ShItem` Paired status -> Pair Drawer or Agents), **Storage** (`HiChartCard`: Stacked Rungs F7 + Tick Gauge total, "Show as table"), **About** (version `ShTable` 2 columns mono values; Licences -> Drawer with `ShTable` of notices incl. lieflat style credit), **Developer** (DEBUG builds only; Ask latency `HiHairlineLine`). WP3 inventories every row of v3 `SettingsPage.swift` and `LanguageSurfaces.swift` into these groups; **no setting is dropped**.

---

## 9. Motion catalogue (transitions.dev) and haptics

Every animation goes through `Motion` (`Motion.animate`, `.motion`); Reduce Motion degrades per column. WP1 adds a `Motion.td` namespace with the web names (micro 80, quick 150, fast 250, medium 350, slow 400, verySlow 500, stagger 40; smoothOut, bounce, bounceStrong, easeInOut; distances 4/6/8/12/30; scales .96/.97/.98/.99; blur 2/3/8) and keeps the v3 names as aliases (note `Motion.fast` = web quick 150, `Motion.base` = web fast 250).

### 9.1 Catalogue (Cause column mandatory, A8)

| # | Transition | Cause | transitions.dev item | Duration / curve | Reduce Motion |
|---|---|---|---|---|---|
| 1 | Menu open / close | finger drag or tap | Panel reveal 07 (X axis) + Modal scrim 06; gesture-driven | open 400 / close 350 smooth-out; scrim 250 / 150; release spring `snappy` | settle = 150 ms fade, drag still follows |
| 2 | Menu items first open | menu opened (first time per launch) | Texts reveal 18 | 500, 12 pt, stagger 40, blur 3 | none |
| 3 | Page change from menu | item tap | Page side-by-side 08 | 250 + 250 fade, 8 pt, blur 3 | cross-fade 150 |
| 4 | Greeting / Stage text appear | state change | Texts reveal 18 | 500, 12 pt, stagger 40, blur 3 | opacity 150 |
| 5 | Greeting leaves on first key | keystroke | Text states swap 04 (reversed) | 150 ease-in-out, 4 pt, blur 2 | instant |
| 6 | Primary button glyph | tap / state | morphicons spring `snappy` (k420 c30); fallback Icon swap 09 | spring / 250 | instant swap |
| 7 | Attach (+) menu | tap | Plus-menu morph 20 | open 350 (.34,1.25,.64,1) / close 250 smooth-out; radius 22 -> 14 | fade 150 |
| 8 | Send long-press menu, answer actions, any dropdown | long-press | Menu dropdown 05 | open 250 / close 150, scale .97 / .99, origin at touch | fade |
| 9 | Recording dot | recording active | Skeleton pulse 14 values | 1000, min .5 loop only while recording | static dot |
| 10 | Live transcript words | speech result | Streaming text 30 | gap 60, fade 350, blur 1 (<= 12 words in flight) | no blur |
| 11 | Pending last word | speech pending | Shimmer text 15 | 2000 linear | static muted |
| 12 | Send hand-off to Trace | send / release | Input clear dissolve 13 | out 400, fly 12, blur 2 on the text only | opacity 150 |
| 13 | Trace swap | new trace | Text states swap 04 | 150, 4 pt, blur 2 | instant |
| 14 | Keep check on Trace glyph | send | Success check 10 (small) | 500 | static check |
| 15 | Thinking status | waiting | Thinking states 28 + Shimmer 15 | hold 2000, swap 150, gap 50, 8 pt, blur 2 | static first line |
| 16 | Answer streaming | token arrival | Streaming text 30 | gap 60, fade 350, blur 1 | whole answer fades in 150 |
| 17 | Size step-down | length threshold | none (instant re-wrap, no animation by design) | n/a | n/a |
| 18 | Marker appear | word arrival | scale .9 -> 1 + opacity | 150 | opacity only |
| 19 | Marker preview | tap / long-press | Tooltip 17 (HoverCard) | in 150 (.98, delay 80), travel 160, out 50 | opacity 100 |
| 20 | Sources expand | tap | Accordion 21 | 250, chevron morph 250, inner blur 2 | instant |
| 21 | Drawers (source, peek, search, calendar, task, agent, pair) | tap | Panel reveal 07 (Y) in native sheet | open 400 / close 350, blur 2 on inner content | fade 150 |
| 22 | Approval enters Stage | event | Card resize 01 + Texts reveal 18 | 300 | fade 150 |
| 23 | Approve confirmed | tap / hold complete | Success check 10 | 500 | static check |
| 24 | Deny | tap | Text states swap 04 | 150 | instant |
| 25 | Hold-to-approve ring | press | ShProgress ring, linear fill + haptic ramp | 1200 | ring fills, no haptic ramp animation change |
| 26 | Dialog / AlertDialog | action | Modal 06 | open 250 / close 150, scale .96 | fade |
| 27 | Toast | event | Toast 22 | open 350 / close 250, 16 pt, blur 2, scale .97 | fade |
| 28 | Count change (menu badges, "1 of 3") | data | Number subtle change 36 | 455, .14em | instant |
| 29 | Unread dot appears | event | Notification badge 03 | pop 500 | static |
| 30 | Chart / table enter | appear | lieflat choreography on transitions.dev timing (R2 2.5) | 500 smooth-out, stagger 40, line via trim 500; replay on tap | instant |
| 31 | Segmented / ToggleGroup, Tabs | tap | Tabs sliding 16 | 250 | instant |
| 32 | Switch | tap | Toggle 27 | 350 | instant |
| 33 | Skeleton to content | load | Skeleton reveal 14 | pulse 1000, reveal 400 blur 2 | static |
| 34 | Invalid pairing code | submit | Error shake 12 | 80/60/80/60, revert 3000 / 280 | border flash |
| 35 | Language switch | tap | Text states swap 04 | 150 | instant |
| 36 | Task state glyph | data | morphicons smooth | spring | Icon swap |
| 37 | Task / queued list reorder (optional P2) | drag | To-do reorder 37 | 220 / 180 / 260 | none |

### 9.2 Haptics (P13)

| Moment | Haptic |
|---|---|
| Menu crosses commit threshold (either way) | selection tick |
| Menu settles open | soft impact |
| Send / keep / ask | light impact (once) |
| Mic engage and release | light impact |
| Approve (low risk) | success notification |
| Hold-to-approve | ramp (existing `HiHoldToConfirm`), success on complete, none on cancel |
| Deny | none |
| Invalid code / error | error notification |
| Chart mark selected | selection |
No sound. Haptics respect the system setting and are skipped in Low Power Mode.

### 9.3 Performance rules (A15 chip, iPhone 13 Pro Max)
Blur is allowed on at most 2 small elements per frame and never on full-screen layers; **menu pan and streaming use opacity + offset only** (the blur in Streaming text applies to the <= 12 words in flight, and is dropped when the device reports `ProcessInfo.thermalState >= .fair` or Low Power Mode). Streaming works on `AttributedString`/word views capped at 400 words. Instruments target: 60 fps during menu drag and a 400-word stream. Reduce Motion pass is part of every WP's acceptance.

---

## 10. Charts and tables: every occurrence (lieflat-charts treatment)

Skin and tokens: 2.8. Marks use the neutral ladder; titles are conclusions; every chart has a source line, a VoiceOver descriptor and "Show as table" (`table-2` morph). None on Home except H1/H3 inside Drawers and the live level in the composer. All forms are drawn with Swift Charts (`LineMark`, `PointMark`, `RuleMark`, `BarMark`) or `Canvas` (deterministic, no random: fixtures are seeded) inside `HiChartCard`.

| ID | Where | Data | Form (lieflat id) -> component | Title (conclusion) | Source line |
|---|---|---|---|---|---|
| M1 | Memory header | notes by kind (text, voice, screenshot, photo, link, Show & Tell; <= 6) | Rung Bars F1 -> `HiRungBars` (1 rung = 10 notes) | `412 notes, 38 this week` | `ON THIS PHONE · UPDATED 21:04` |
| M2 | Calendar Drawer | days with notes | Calendar Heat L17 mini -> 4 pt dot in `ShCalendar` cells | n/a | n/a |
| I1 | Insights | captures per day, 30 days | Hairline Line F2 -> `HiHairlineLine` (0.6 pt, hollow dots weekends, Swift Charts) | `Busiest on Tuesdays` | `ON THIS PHONE · LAST 30 DAYS` |
| I2 | Insights | 7 day counts + top kinds + tasks done | Rung Bars + hero number (Glance G18, Number pop-in 02) -> `HiRungBars` + `HiStageText`-style number | `You kept 38 things this week` | `ON THIS PHONE` |
| I3 | Insights | capture mix (voice/screen/text/photo share) | Dot Waffle G4 (greys) -> `HiDotWaffle` | `Half of what you keep is voice` | `ON THIS PHONE` |
| I4 | Insights | redactions by category (name, phone, email, id, place) | Rung Bars F1 (1 rung = 1 item) -> `HiRungBars` | `3 kinds of detail were replaced` | `REDACTED ON THIS PHONE` |
| I5 | Insights / Tasks | done vs failed per week | Paired Rungs F7 -> `HiRungBars` (two series, ink + #A3A3A3) | `12 done, 1 failed this month` | `LAST 4 WEEKS` |
| T1 | Task Drawer | step progress | Tick Gauge F11 -> `HiTickGauge` (10 ticks) | `4 of 6 steps done` | `ELAPSED 02:14` |
| A1 | Agents page | agent, trust (4-tick gauge), last seen | `ShTable` 3 columns (AGENT, TRUST, SEEN) | `2 agents, 1 online` | `PAIRED DEVICES` |
| A2 | Agent Drawer | paired since, last seen, queue | `ShTable` 2 columns, Geist Mono values | n/a | `ON THIS PHONE` |
| S1 | Settings > Storage | audio / photos / screens / text bytes | Stacked Rungs F7 + Tick Gauge total -> `HiRungBars` + `HiTickGauge` | `1.2 GB on this phone` | `ON THIS PHONE` |
| S2 | Settings > About | version, build, model, server | `ShTable` 2 columns | n/a | n/a |
| S3 | Settings > Developer (DEBUG) | Ask latency, last 20 | Hairline Line F2 | `Median 2.1 s` | `LAST 20 ASKS` |
| S4 | model / index build progress (where it exists) | 0-100 % | Tick Gauge F11 | n/a | n/a |
| H1 | Home > What was sent Drawer | field, sent as, status | `ShTable` 3 columns | `3 things changed before sending` | `SENT TO DEEPSEEK · 2 REPLACED · 1 BLOCKED · 21:04` |
| H2 | What was sent Drawer (>= 2 rows) | redactions by category | Rung Bars | n/a | n/a |
| H3 | Home composer, recording | live amplitude | Barcode L3 -> `HiBarcodeLevel` (hairline ticks 0.6 pt, ink 0.9, 24 pt high; fixes the v3 zigzag sign bug) | n/a | n/a |
| H4 | Peek, voice playback | position | Tick Gauge F11 20 ticks (seekable by drag) | n/a | n/a |
| P1 | Settings > About > Licences | notice name, licence | `ShTable` 2 columns | n/a | n/a |

Interaction: press-and-hold selects a mark (`ShTooltip`, haptic selection, pinned 2 s). Charts are never wider than the screen; horizontal scrolling is never used (tables cap at 3 columns), so there is no pan conflict; the Calendar month swipe is the only horizontal gesture and is tagged `.menuPanExclusion()`. Relevance gauge (v3 audit item 18) is **not built** (no data).

---

## 11. Accessibility, language, copy

### 11.1 Accessibility
- **Order (VoiceOver)**: trigger, Trace, Stage, sources line, composer (primary last). Stage is one element; streaming is not announced word by word: `UIAccessibility.post(.announcement)` once at completion ("Answer ready, 3 sources") and on state changes ("Listening", "Approval: Send the draft to Aria's agent?" uses `.screenChanged`).
- **Markers**: Rotor "Sources" + custom content; Voice Control names "Source 1".
- **Targets**: all >= 44 x 44 (markers 44 via hit overlay; sources line 44; Trace 44; menu rows 44).
- **Dynamic Type**: 2.3 caps; Stage holds at AX1 size and scrolls; Trace 2 lines from AX1; composer and menu scale to AX3; at AX3+ Meta wraps, sources avatars hide, toggle rows stack.
- **Contrast**: muted 4.7:1 light, 7.6:1 dark; `check-contrast.py` run over every screenshot; Increase Contrast darkens `border` (existing token logic).
- **Reduce Motion / Transparency / Bold Text / Differentiate Without Color**: per 9.1; dots always accompany a count or label; no information by colour alone; marker numerals are text.
- **Charts**: descriptor + table toggle (2.8).
- **Hold-to-approve** has a VoiceOver default action that shows the confirm `ShAlertDialog`.
- **Switch Control**: all actions are buttons; the long-press menus have equivalent visible paths (Peek > Ask this; Memory row actions).

### 11.2 Language (keep v3 `AppLanguage`)
English default (`LanguageStore.current = .en`), live switch in Settings > General (the menu footer no longer carries it); `LanguageModel.shared` drives re-render; `.hiLanguage()` on the root; **never** `.id(language)`, never write `AppleLanguages`; dates `.formatted(... .locale(.hi))`; no `Locale.current`. New strings go through `V4.home(key)`, `V4.menu(key)`, `V4.pages(key)` (same pattern as `V3.thread`) with `HiSentence` (key + args) so a switch re-renders live. CJK: Geist has no CJK glyphs, fallback = system PingFang SC at the same size/weight; Stage thresholds weight CJK x1.6 (2.3); zh strings are written to the same line budget (greeting <= 14 characters, hero lint 28).

### 11.3 Contrast and copy rules
No emoji (lint 12.6), no exclamation marks, no imperative help text (allow-list: composer placeholder, `Open Settings`, `Pair`, `Retry`), no "sent" for queued things (P9 lint), sentence case, middle dot " · " as separator (U+00B7).

### 11.4 Copy deck (English / 简体中文). `{x}` = argument. Tables: H = `V4Home`, M = `V4Menu`, P = `V4Pages`.

| T | Key | English | 简体中文 |
|---|---|---|---|
| H | first.hi | Hi. | 你好。 |
| H | first.sub | I keep what you tell me on this phone. | 你告诉我的内容只保存在这部手机上。 |
| H | composer.placeholder | Say or write anything | 说点什么，或写下来 |
| H | composer.placeholder.ask | Ask or add | 提问或记录 |
| H | listening | Listening | 正在听 |
| H | watching | Watching | 正在看 |
| H | trace.kept.note | Kept: {t} | 已记下：{t} |
| H | trace.kept.voice | Kept: voice, {d} | 已记下：语音，{d} |
| H | trace.kept.screenshot | Kept: screenshot | 已记下：截图 |
| H | trace.kept.photo | Kept: photo | 已记下：照片 |
| H | trace.kept.shots | Kept: {n} screenshots | 已记下：{n} 张截图 |
| H | trace.kept.link | Kept: link, {h} | 已记下：链接，{h} |
| H | trace.kept.tell | Kept: show and tell, {d} | 已记下：边看边讲，{d} |
| H | trace.kept.n | Kept {n} notes | 已记下 {n} 条 |
| H | trace.asked | You asked: {q} | 你问：{q} |
| H | trace.asking | Asking… | 正在问… |
| H | trace.stopped | Stopped: {q} | 已停止：{q} |
| H | trace.ready | Answer ready | 答案已就绪 |
| H | trace.saved | Question saved, not answered | 问题已保存，尚未回答 |
| H | trace.approved | Approved: {t} | 已批准：{t} |
| H | trace.denied | Denied: {t} | 已拒绝：{t} |
| H | trace.expired | Expired: {t} | 已过期：{t} |
| H | trace.queued | Queued: {t} | 已排队：{t} |
| H | trace.sending | Sending… | 发送中… |
| H | trace.sent | Sent to {a} | 已发给 {a} |
| H | trace.done | Done: {t} | 已完成：{t} |
| H | trace.failed | Failed: {t} | 失败：{t} |
| H | trace.offline | Offline. Will retry. | 已离线，稍后重试。 |
| H | trace.mic | Microphone off | 麦克风已关闭 |
| H | trace.a11y | Last item: {t}. Opens details. | 上一项：{t}。点按查看详情。 |
| H | thinking.1 | Searching memory | 正在搜索记忆 |
| H | thinking.2 | Reading {n} notes | 正在阅读 {n} 条笔记 |
| H | thinking.3 | Writing | 正在撰写 |
| H | sources | {n} sources · on this phone | {n} 个来源 · 保存在本机 |
| H | sources.private | {n} sources · {k} detail kept private | {n} 个来源 · {k} 项已隐去 |
| H | cite.a11y | Source {n}: {t}, {d} | 来源 {n}：{t}，{d} |
| H | cite.open | Open | 打开 |
| H | cite.original | Open original | 打开原文 |
| H | cite.forget | Forget this note | 忘掉这条笔记 |
| H | cite.forget.q | Forget this note? | 忘掉这条笔记？ |
| H | cite.forget.d | It will be removed from this phone. Answers that used it keep their text. | 它会从这部手机中移除。用过它的回答会保留原文。 |
| H | cite.removed | This note was removed. | 这条笔记已被移除。 |
| H | sent.title | What was sent | 发送了什么 |
| H | sent.sub | To DeepSeek · {n} of your notes | 发给 DeepSeek · 你的 {n} 条笔记 |
| H | sent.field / sent.as / sent.status | Field / Sent as / Status | 字段 / 发送为 / 状态 |
| H | sent.replaced / sent.blocked / sent.none | Replaced / Blocked / (not sent) | 已替换 / 已拦截 /（未发送） |
| H | sent.badge | {r} replaced · {b} blocked | 替换 {r} · 拦截 {b} |
| H | sent.caption | SENT TO DEEPSEEK · {r} REPLACED · {b} BLOCKED · {t} | 已发送至 DEEPSEEK · 替换 {r} · 拦截 {b} · {t} |
| H | sent.local | Nothing left this phone. | 没有任何内容离开这部手机。 |
| H | approve / deny / approve.hold | Approve / Deny / Hold to approve | 批准 / 拒绝 / 按住批准 |
| H | approval.of | {i} of {n} | 第 {i} 项，共 {n} 项 |
| H | task.send / task.edit | Send / Edit | 发送 / 编辑 |
| H | unpaired.queued | Queued. It goes when you pair. | 已排队，连接后发出。 |
| H | pair | Pair | 连接 |
| H | offline.ask | Saved. I'll answer when you're back online. | 已保存，联网后回答。 |
| H | ask.fail / ask.fail.sub | Couldn't reach DeepSeek. / Your question is saved. | 无法连接 DeepSeek。 / 你的问题已保存。 |
| H | retry | Retry | 重试 |
| H | ask.none / ask.none.sub | I couldn't find anything about that. / Searched {n} notes. | 关于这个，我没有找到任何内容。 / 已搜索 {n} 条笔记。 |
| H | mic.off / mic.off.sub | Microphone is off. / It is off for Hi. | 麦克风已关闭。 / 对 Hi 已关闭。 |
| H | openSettings | Open Settings | 打开设置 |
| H | transcribing / transcribe.fail | Transcribing… / Couldn't transcribe. | 正在转写… / 无法转写。 |
| H | save.fail | Couldn't save. Your text is kept. | 无法保存，你的文字仍保留。 |
| H | peek.show / peek.askThis / peek.keepNote / peek.askAgain | Show in Memory / Ask this / Keep as note / Ask again | 在记忆中查看 / 问这条 / 存为笔记 / 再问一次 |
| H | send.keep / send.ask / send.hand | Keep / Ask / Hand to agent | 记下 / 提问 / 交给代理 |
| H | action.copy / share / forget | Copy / Share / Forget | 复制 / 分享 / 忘掉 |
| H | toast.discarded / copied / undo | Discarded / Copied / Undo | 已丢弃 / 已复制 / 撤销 |
| H | toast.approval / review | Approval waiting / Review | 有待批准的事项 / 查看 |
| H | a11y.primary.mic / send / stop | Record / Send / Stop | 录音 / 发送 / 停止 |
| M | trigger / trigger.close | Menu / Close menu | 菜单 / 关闭菜单 |
| M | home / tasks / approvals | Home / Tasks / Approvals | 首页 / 任务 / 审批 |
| M | memory / calendar / insights | Memory / Calendar / Insights | 记忆 / 日历 / 洞察 |
| M | agents / settings | Agents / Settings | 代理 / 设置 |
| M | search / new | Search memory / New note | 搜索记忆 / 新笔记 |
| M | group.now / group.memory / group.network | Now / Memory / Network | 当下 / 记忆 / 网络 |
| M | lang.en / lang.zh | EN / 中文 | EN / 中文 |
| M | paired / unpaired | Paired · {a} / Not paired | 已连接 · {a} / 尚未连接 |
| P | memory.summary | {n} notes, {w} this week | {n} 条笔记，本周 {w} 条 |
| P | memory.source | ON THIS PHONE · UPDATED {t} | 仅在本机 · 更新于 {t} |
| P | memory.empty.t / memory.empty.d | Nothing yet / Notes appear here as you capture. | 还没有内容 / 记录的内容会出现在这里。 |
| P | day.today / day.yesterday | Today / Yesterday | 今天 / 昨天 |
| P | search.ask | Ask Hi: {q} | 问 Hi：{q} |
| P | search.empty | Nothing found. | 没有找到。 |
| P | tasks.active / tasks.done | Active / Done | 进行中 / 已完成 |
| P | tasks.unpaired.t / .d | Not paired / {n} tasks are queued on this phone. Nothing has been sent. | 尚未连接 / {n} 个任务已在本机排队。尚未发出任何内容。 |
| P | task.queued / running / done / failed | Queued / Running / Done / Failed | 已排队 / 进行中 / 已完成 / 失败 |
| P | task.steps / task.progress | Steps / {i} of {n} steps | 步骤 / 第 {i} 步，共 {n} 步 |
| P | task.cancel | Cancel | 取消 |
| P | approvals.none / approvals.resolved / approvals.expires | Nothing waiting. / Resolved / Expires in {d} | 没有待处理事项。 / 已处理 / {d} 后过期 |
| P | agents.empty.t / .d | No agents yet / Agents you pair appear here. | 还没有代理 / 连接的代理会出现在这里。 |
| P | agent.since / agent.seen / agent.queue | Paired since / Last seen / Queue | 连接于 / 最近在线 / 队列 |
| P | trust.title / trust.raise.q / trust.takeback / trust.never | Trust / Raise trust for {a}? / Take back / Sending raw text, payments and deleting are never automatic. | 信任 / 提升对 {a} 的信任？ / 收回 / 发送原文、付款和删除永远不会自动执行。 |
| P | trust.scope / trust.expiry | Scope / Expires | 范围 / 有效期 |
| P | pair.title / pair.desc | Pair with your network / Enter the code from your agent. | 连接你的网络 / 输入代理上显示的代码。 |
| P | pair.invalid / pair.ok | That code didn't work. / Paired · {a} | 这个代码无效。 / 已连接 · {a} |
| P | settings.* | General, Capture, Privacy, Network, Storage, About, Developer; Language, Speech language, Auto, Greeting, Redact before asking, Answer with DeepSeek | 通用、记录、隐私、网络、存储、关于、开发者；语言、语音语言、自动、问候、提问前先遮盖隐私、用 DeepSeek 回答 |
| P | insights.week / insights.busiest | You kept {n} things this week / Busiest on {d} | 本周你记下了 {n} 件事 / {d} 最活跃 |
| P | chart.table / chart.chart | Show as table / Show as chart | 以表格显示 / 以图表显示 |

Greeting strings (`hero.*`, `GreetingPolicy`) are carried over unchanged from `V3Thread.xcstrings` into `V4Home.xcstrings` by the WP0 generator (keys identical) so `V3.render` keeps working until cleanup.

---

## 12. Implementation plan

### 12.1 Reuse of the v3 engine (no semantic change)

Keep: `Packages/HiKit/**` (Vault, NoteStore, StreamEntry/Projection, HiBrain/Ask, PrivacyEngine/RedactionSession, CommandHub, AppLanguage, SpeechLanguage, GreetingPolicy, MicGesture, IntentRules, TrustLevel/DeviceAuth, MemoryIndex/MemoryQuery); `App/Sources/Session/{NoteSession,MicGesture,SessionTypes,V3Strings}.swift` (additive edits only, WP0); `App/Sources/Speech/**`; `VoiceRecorder`, `ShowAndTell`, `ScreenshotIngestor`, `Intents`, `Extensions`; Debug infrastructure (`DebugScenes`, `LiveScript`, `StreamFixtures`); `scripts/shots.sh`, `lint-copy.sh`. Reuse by copy (into `App/Sources/Home/`): `InlinePlayer` (voice playback), the parts of `TurnActions` (copy/share/pin/delete wiring), `ThreadMapper` mapping from `StreamEntry` kinds (read `SlipContent.swift`, copy the needed pieces; do not edit `Thread/**`). `ThreadTiers`, `HeroStep`, `StripTargets` stay compiling until cleanup.
Reinterpreted: `ThreadModel` -> `StageModel` (present + trace, no rows); `StripPager`'s window-level pan -> `MenuPanInstaller` (sign flipped, zones added); `MicButton` look -> `ShButton`; the `ComposerField` `UITextView` bridge -> inside `ShTextarea`.
New engine-side pure logic (HiCore, tested): `StageScale`, `StageArbiter`, `TraceFormatter`, `MenuPanTargets`, `MenuDestination`.

### 12.2 WP0: contract step on `main` (serial, ~0.5 day, one agent)

Goal: freeze every cross-WP signature, make `-HiV4 1` compile and run with stubs, change nothing visible in v3 (`-HiV4 0` = v3 unchanged).

WP0 creates or edits (and then **owns forever**; later WPs may not edit these):
- `docs/design/ux-v4/20-contract.md`: this spec's 2.6 API block, 12.3 ownership matrix, 12.5 launch args, launch/run commands, "how to add a scene".
- HiCore: `Menu/MenuDestination.swift` (final: `enum MenuDestination: CaseIterable { home, tasks, approvals, memory, insights, agents, settings }` + `index`, `isPage`), `Stage/StageOccupant.swift` (final: the occupant and Trace value types used by both Home and tests), `V4Flag.swift` (`V4Flag.isOn`: `-HiV4` arg in DEBUG, default ON in DEBUG, OFF in Release until cleanup).
- HiCore stubs with final signatures but trivial bodies: `Stage/{StageScale,StageArbiter,TraceFormatter}.swift` (WP2 replaces bodies), `Menu/MenuPanTargets.swift` (WP3 replaces bodies).
- HiDesign: `Theme/Tokens.swift` sidebar tokens; new files for every new `Sh*` type in 2.6 with the frozen signatures and **minimal working bodies** (plain SwiftUI, correct shadcn tokens where cheap) in `Components/{ShSidebar,ShSheet,ShDrawer,ShHoverCard,ShDropdownMenu,ShAlertDialog,ShItem,ShInputGroup,ShToggleGroup,ShCommand,ShCalendar,ShField,ShInputOTP,ShCollapsible,ShTable,ShProgress,ShSpinner,ShDot}.swift` and `Charts/{HiChartTokens,HiChartCard,HiRungBars,HiHairlineLine,HiTickGauge,HiDotWaffle,HiHeatCalendar,HiBarcodeLevel}.swift`, `Motion/MotionTD.swift` (`Motion.td` namespace). Existing `ShButton/ShBadge/ShEmpty/ShAvatar/ShSeparator/Toaster` get their new initializers as **additive** overloads (`.brand` untouched in WP0; WP1 removes it).
- App: `Session/NoteSession.swift` (+ `let stage = StageState()`, `let menu = MenuState()`), `Session/SessionTypes.swift` (+ `ShellRoute` cases `.openMenu, .closeMenu, .go(MenuDestination), .peek(String), .calendar, .search(String?), .ask(String)`; existing cases kept), `Session/NoteSession+V4.swift` (`decide(_ approvalID:, allow:) async`, `pendingApprovalsSorted`, `unreadOrWaiting: Bool`), `Session/V4Strings.swift` (`V4.home/menu/pages`, `V4.render`), `Shell/HiRootView.swift` (V4 branch; handles new `ShellRoute` cases with default no-ops), `Debug/DebugScenes.swift` (new args 12.5, calls `V4HomeScenes.register()`, `V4MenuScenes.register()`, `V4PageScenes.register()`, `V4GalleryScenes.register()`), empty `register()` shells for those four, `StreamFixtures.swift` (+ fall-through to `V4Fixtures.named`), `Debug/V4Fixtures.swift` (dispatcher: `HomeFixtures.named(n) ?? PageFixtures.named(n)`), resource tables `App/Resources/{V4Home,V4Menu,V4Pages}.xcstrings` via `scripts/gen_v4_catalogs.py` (generated from 11.4).
- Frozen stub **types** owned by their WP later (WP0 only creates the file with the signature): `Home/HomeStage.swift` (`struct HomeStage: View { init(session: NoteSession) }`), `Home/StageState.swift` (`@Observable final class StageState`), `Home/Peek/EntryPeekDrawer.swift` (`struct EntryPeekDrawer: View { init(session: NoteSession, entryID: String) }`), `Menu/MenuState.swift` (`@Observable final class MenuState { var destination: MenuDestination; var isOpen: Bool; var progress: CGFloat }`), `Menu/V4Root.swift` (`struct V4Root: View { init(model: AppModel, session: NoteSession? = nil) }` = `ShSidebarProvider` + `HomeStage` stub), `Pages/PageHost.swift` (`struct PageHost: View { init(session: NoteSession, destination: MenuDestination) }`).
- Scripts: `scripts/shots.sh` (artifact dir `artifacts/ux-v4/<wp>/`), `scripts/lint-copy.sh` (V4 tables, emoji in **every** `.xcstrings` including HiDesign, P9 for `unpaired.queued` / `tasks.unpaired.d` / `task.queued` / `trace.queued`, greeting <= 8 words), `scripts/lint-ui.sh` (skeleton: prints "not yet enforced"; WP1 enforces).
Route consumers (frozen): `V4Root` (WP3) consumes `.openMenu .closeMenu .go .calendar .search .pairing .memory(day:)`; `HomeStage` (WP2) consumes `.peek .ask .note(jumpTo:)`; each calls `session.routeHandled()` after handling. Unhandled routes are ignored (WP0 default).

Acceptance WP0: `scripts/mac.sh test` green; `build-sim` green; `-HiV4 0` screenshots identical to v3 `final/typical`; `-HiV4 1` shows the stub shell with the sidebar stub opening by trigger; lint-copy green; `20-contract.md` merged. **No visible design is built in WP0.**

### 12.3 Work packages: parallel worktrees with DISJOINT ownership

Worktrees (from `main` after WP0): `git worktree add ../anet-ios-wp1 -b ux-v4/wp1-design-system`, `../anet-ios-wp2 -b ux-v4/wp2-home`, `../anet-ios-wp3 -b ux-v4/wp3-menu-pages`. Each uses its own simulator: `ANETHI_REMOTE_DIR=work/anethi-wpN ANETHI_SIM="ANetHi WPN" ANETHI_SIM_TYPE="iPhone 13 Pro Max"`.

| | WP1 Design system | WP2 Home (Stage, composer, Ask, citations, approvals) | WP3 Menu, pages, Recall/Command |
|---|---|---|---|
| Owns (exact) | `Packages/HiDesign/Sources/HiDesign/{Components,Charts,Motion,Icons,Theme(except Tokens.swift sidebar block),Resources}/**`; `Packages/HiDesign/Tests/**`; `scripts/gen_icons.py`; `scripts/lint-ui.sh`; `THIRD-PARTY-NOTICES.md`; `App/Sources/Debug/V4GalleryScenes.swift` | `App/Sources/Home/**` (all except the stub files owned by WP0 until WP2 replaces bodies: StageState, HomeStage, EntryPeekDrawer are WP2's after WP0); `App/Sources/Composer/{ComposerState,AttachActions,IntentPredictor}.swift` (additive); `Packages/HiKit/Sources/HiCore/Stage/{StageScale,StageArbiter,TraceFormatter}.swift`; `Packages/HiKit/Tests/HiCoreTests/Stage/**`; `App/Resources/V4Home.xcstrings`; `App/Sources/Debug/{V4HomeScenes,HomeFixtures}.swift` | `App/Sources/Menu/**` (incl. `V4Root`, `MenuState`, `MenuPanInstaller`); `App/Sources/Pages/**`; `Packages/HiKit/Sources/HiCore/Menu/MenuPanTargets.swift`; `Packages/HiKit/Tests/HiCoreTests/Menu/**`; `App/Resources/{V4Menu,V4Pages}.xcstrings`; `App/Sources/Debug/{V4MenuScenes,V4PageScenes,PageFixtures}.swift` |
| Reads, never edits | everything else | HiDesign (frozen signatures), `Thread/**`, `Session/**` | HiDesign, `Home/**` stubs, `Strip/**` (reference for rows), `Command/**` |
| Builds | all 2.6 components with real fidelity; `Motion.td`; MorphIcon rungs 1-2 (+3-5 if time); Lucide additions; charts; `ShButton .brand` removal; `ShBadge` fix; gallery scenes; lint-ui | Stage + Trace + composer + recording + Ask + citations + approvals + notices + Peek + Source/What-was-sent Drawers + answer actions + send override + HiCore logic + fixtures | Sidebar content + `MenuPanInstaller` + sibling `PageHost` + Memory, Insights, Tasks, Approvals, Agents, Settings, Pair, Search, Calendar, Task/Agent drawers + Toast review + fixtures |
| Never touches | App code beyond gallery | HiDesign, Menu/Pages | HiDesign, Home |

Conflict-free by construction: (1) the three WPs write disjoint directories; (2) shared signatures are frozen in WP0; (3) a WP that needs a change in another WP's area files a request in `docs/design/ux-v4/requests.md` (append-only; each WP appends to its own section) and works against the stub; (4) `NoteSession`, `SessionTypes`, `DebugScenes.swift`, `HiRootView`, `project.yml`, `Tokens.swift` are WP0-owned and frozen (additive requests go to the WP0 owner, merged to `main` and rebased by the others).

### 12.4 Per-WP acceptance, with screenshot scene lists

Common to all: `scripts/mac.sh test` (HiKit + HiDesign tests) green; `lint-copy.sh`, `lint-ui.sh` green; builds on the iPhone 13 Pro Max simulator; screenshots via `scripts/shots.sh <wp> <scene> <en|zh-Hans> <light|dark> [extra args]` into `artifacts/ux-v4/<wp>/`; each scene shot **en light + en dark**; scenes marked * also **zh-Hans light**; scenes marked @ also Dynamic Type `-HiDynamicType ax1` (en light) and `-HiReduceMotion 1` run reviewed for the functional result. Review rubric per screenshot: A1 (one primary), A2 (Stage + <= 1 Trace), A6 (no underline/colour/boxes on prose), no red except allowed dots/logo (`check-red.py`), contrast (`check-contrast.py`), no emoji, measurements within 2 pt of this spec (y-values in section 3).

**WP1 (Design system)** — tests: `MorphAlignmentTests` (chevron/plus-x/panel-left pairs rotate, not collapse), `ChartTokensTests` (ladder order, dark reverse, contrast >= 3:1 for marks vs background), `MotionTokensTests`, `ShTableLayoutTests`, `ShDropdownPlacementTests` (clamp), `ShHoverCardPlacementTests` (24..404 clamp, flip). Gallery scenes (all en light + dark; `gallery-sidebar*`): `gallery-buttons` (all variants/sizes incl. iconLg pill, loading), `gallery-badges-items` (marker, outline, ShItem xs/sm/default, media icon/image), `gallery-sidebar*` (open 0, 0.5, 1 via `-HiPause menu-open:0.5`), `gallery-overlays` (dropdown, hovercard, alertdialog, drawer), `gallery-inputs` (inputgroup 1/3/5 lines, field, toggle group, otp incl. invalid), `gallery-collapsible` (accordion open/closed), `gallery-calendar`, `gallery-command`, `gallery-charts` (rung, hairline, tick, waffle, heat, barcode with seeded data), `gallery-table`, `gallery-icons-morph` (pairs at 0, 0.5, 1 via `-HiPause morph:0.5`), `gallery-toast`, `gallery-empty`. Required: `.brand` removed; no app regressions (v3 still builds: it never used `.brand`); `THIRD-PARTY-NOTICES.md` updated (Lucide ISC, morphicons MIT, transitions.dev params-only, lieflat style-reference/PolyForm NC, Geist OFL).

**WP2 (Home)** — tests: `StageScaleTests` (thresholds 120/260/520, CJK weighting, monotone step-down), `StageArbiterTests` (every row of 5.5, priority, queue order, "never displaces recording"), `TraceFormatterTests` (<= 48 + ellipsis, coalescing within 8 s, each verb, zh). Scenes: `marker-spike` (gate, first deliverable), `first-run`*, `returning`, `kept-trace`* (after typed keep, Trace glyph check), `typing`, `typing-keyboard-3lines`, `recording-live`*, `recording-long-60s`* (EN and zh scripts), `recording-release-handoff` (`-HiPause handoff:0.5`), `asking-thinking`@, `ask-streaming` (`-HiPause stream:0.5`), `ask-done`*@, `ask-long` (26 lines, top fade), `ask-sources-open`, `ask-marker-preview` (`-HiDrawer marker:2`), `source-drawer`, `source-drawer-deleted`, `what-was-sent`*, `ask-offline`, `ask-failed`, `ask-none`, `approval-low`*@, `approval-high`, `approval-hold-50` (`-HiPause hold-approve:0.5`), `approval-queue-3`, `approval-during-recording`, `approval-while-asking`, `task-draft`, `task-queued-unpaired`*, `mic-denied`, `trace-peek` (`-HiDrawer peek:last`), `trace-peek-coalesced`, `answer-actions-menu`, `send-override-menu`, `attach-menu`. Functional checks (screen recording or scene assertions): primary-button centre identical in mic/send/stop (A12); composer typing works with an approval pending; no Stage echo of typed text; CJK IME marked text (manual, `-HiScene typing`); VoiceOver label dump; Reduce Motion run.

**WP3 (Menu & pages)** — tests: `MenuPanTargetsTests` (port every v3 `StripTargetsTests` case with the sign mirrored + zone/angle/commit/rubber-band cases), `MenuDestinationTests`. Scenes: `menu-open`*, `menu-peek-35` (`-HiPause menu-open:0.35`), `menu-approvals-badge`, `menu-unpaired`, `page-memory`*, `page-memory-six-months` (600-entry fixture; month groups), `memory-row-menu`, `calendar-drawer`*, `search-drawer`* (with results), `search-ask-instead`, `search-empty`, `page-insights`*@, `page-tasks`*, `page-tasks-unpaired`*, `task-drawer`, `page-approvals`@, `page-approvals-empty`, `page-agents`*, `agent-drawer-trust`, `trust-confirm-t2`, `trust-t3-scope`, `page-settings`*, `settings-about-licences`, `pair-drawer`, `pair-error-shake` (`-HiPause shake:0.3`), `language-switch` (two shots en then zh via `-HiLangSwitch en,zh`), `toast-approval-review`. Functional checks: swipe-from-edge and Stage-wide rightward drag open the menu (simulated pan in a scene test harness `MenuPanHarness`); disabled while composer focused / recording / Drawer open; menu does not open when a drag starts on `.menuPanExclusion()` regions away from the edge; no `NavigationStack` in the tree (grep).

### 12.5 DEBUG launch-arg and fixture plan (extends v3's `-HiScene/-HiFixture/-HiLang`)

Existing, kept: `-HiScene`, `-HiFixture`, `-HiLang en|zh-Hans`, `-HiAppearance light|dark`, `-HiDynamicType xs..xxxl|ax1..ax5`, `-HiReduceMotion 0|1`, `-HiClock`, `-HiGreeting`, `-HiPaired 0|1`, `-HiLiveScript`, `-HiPause name:fraction`. Aliases kept until cleanup: `-HiStripOpen` -> `-HiMenu open`, `-HiTab x` -> `-HiPage x`. Without `-HiLang`, scene launches force English.
New (WP0 parses; scenes consume): `-HiV4 0|1`; `-HiMenu open|closed`; `-HiPage home|tasks|approvals|memory|insights|agents|settings`; `-HiDrawer peek:<id|last>|source:<n>|sent|marker:<n>|search:<q>|calendar|task:<id>|agent:<id>|pair`; `-HiLangSwitch en,zh`; pause names `menu-open`, `handoff`, `stream`, `hold-approve`, `morph`, `shake`.
Fixtures (`-HiFixture`, owner in parentheses; all deterministic, seeded): WP2 `HomeFixtures`: `empty` (first run), `returning` (greeting + last voice kept), `ask-3-sources`, `ask-long`, `ask-none`, `ask-offline`, `ask-failed`, `ask-deleted-source`, `ask-with-redactions` (2 replaced, 1 blocked), `approval-low`, `approval-high`, `approval-queue-3`, `task-draft`, `task-queued-unpaired`, `mic-denied`, `typical-day`, `dense-day`, `burst-screenshots`. WP3 `PageFixtures`: `six-months` (600 entries, 90 days), `tasks-mixed` (queued/running/done/failed), `tasks-unpaired`, `agents-3` (T1, T2, T3 with expiry), `approvals-history`, `insights-full`, `storage-1_2gb`. `LiveScript` additions (WP2): `long-60s-en`, `long-60s-zh`, `short-en`.
Debug-only code stays under `#if DEBUG`.

### 12.6 Lints and tests (what replaces `lint-containers.sh`)
- `scripts/lint-ui.sh` (WP1 owns): in `App/Sources/{Home,Menu,Pages}/**` forbid `RoundedRectangle(`, `Capsule(`, `Circle()` with fill, `.background(Color` raw hex, `Color(red:`/`Color(hex`, `NavigationStack`, `NavigationView`, native `Picker(`, `DatePicker(`, `Toggle(` (use `ShSwitchStyle`), `.contextMenu`, `Menu {`, `List {`, `.sheet(`, `.alert(`, `.confirmationDialog(`, `Text("` literals with letters (copy must come from catalogs), SF Symbol `Image(systemName:`, `Color.sh.brand` outside `ShDot`/logo, underline modifiers (`.underline(`). Containers are allowed **inside `Sh*`** only. Documented native exceptions are whitelisted by file: `PhotosPicker` wrapper, share sheet wrapper, permission coordinator.
- `scripts/lint-copy.sh` (WP0): V4 tables en+zh complete; same placeholder count en/zh; no `!` in en; no emoji (Emoji_Presentation and the v3 ranges) in **all** `.xcstrings` and in `*.swift` string literals; P9; greeting <= 8 words / <= 14 zh chars; no imperative help in `home.*` outside the allow-list.
- Visual: `check-red.py` (red only where allowed: logo, recording dot, unread dot), `check-contrast.py` (muted text >= 4.5:1).
- HiKit tests: all existing stay green (`StripTargetsTests` and `ThreadTiersTests` untouched until cleanup).

### 12.7 Merge order
WP0 -> **WP1** -> **WP2** -> **WP3** -> WP4 cleanup. WP1 first because it replaces the stubs both others compile against; after it merges, WP2 and WP3 rebase onto `main`, re-run their scene lists (visual regression against stubs expected) and fix fallout inside their own directories. WP2 before WP3 because `V4Root` (WP3) wires `HomeStage` and the final integration scenes (`menu-open` over real Home, `approval` toast review) need WP2's real Home. Integration scenes run after WP3 on `main`: `integration-menu-over-answer`, `integration-approval-from-tasks`, `integration-language-switch-home`, `integration-recording-menu-locked`.

### 12.8 WP4: final cleanup (serial, one agent, after WP3)
Delete obsolete v3 presentation code (only after `rg` shows no references outside the deleted set; then build + tests + all scenes again):
- `App/Sources/Thread/**` (ConversationPage, HistoryWindow, SessionLine, SlipContent, ThreadItem, ThreadModel, ThreadState, TurnActions, TurnParts, TurnViews; `InlinePlayer` already copied into Home); `App/Sources/Strip/**`; `App/Sources/Shell/{StripPager,ShellState}.swift` and the v3 branch in `HiRootView`; `App/Sources/Composer/{ComposerZone,ListeningMode}.swift`; `App/Sources/Command/TrustPickerView.swift` if unreferenced; `App/Sources/Debug/{V3ComposerScenes,V3StripScenes,V3ThreadFixtures,V3ThreadScenes}.swift`.
- `Packages/HiDesign/Sources/HiDesign/Conversation/**` (all), `Components/ShRow.swift`, `LucideIcon.panelRight`, deprecated aliases in `Motion`, any v2 `Note/` views no longer referenced.
- HiCore: `StripTargets.swift`, `ThreadTiers.swift`, `HeroStep.swift` and their tests **only if** no non-test reference remains (else keep).
- Resources: `V3Thread/V3Composer/V3Strip.xcstrings` after confirming every referenced key exists in a V4 table (the generator already migrated greeting keys); `V3Strings.swift` removed; rename helpers if wanted.
- Scripts: `lint-containers.sh`; `-HiV3`/`V4Flag` flag removed (V4 is the only root); v3 launch-arg aliases removed.
- Docs: add a "superseded by v4" banner to `docs/design/ux-v3/00-spec.md`; screenshots under `artifacts/ux-v3` kept.
- Final acceptance: full scene set of 12.4 re-shot on `main` (en light + dark; zh*; ax1@; reduce-motion), all tests and lints green, greps empty: `TextAction|StripPager|StripView|panelRight|ShButtonVariant.brand|ShBadgeVariant.brand|NavigationStack|Image\(systemName`, emoji lint, `check-red.py`; `scripts/mac.sh check-device` run for the on-device checklist (13.3).

---

## 13. Risks and on-device checks

### 13.1 Risks

| Risk | Mitigation / owner |
|---|---|
| Trace-only history reads as data loss | Trace is always tappable (Peek); first-time test: find yesterday's note <= 10 s; Memory in menu (13.3) |
| `HiFlowText` Layout cannot host markers well (perf or wrapping, CJK) | `marker-spike` gate first; fallback AttributedString superscript + hit overlay; > 400 words paragraph fallback (6.2) — WP2 |
| Stage-wide rightward drag fights Stage scroll / long answer | angle test, 10 pt slop, edge zone always works; scene `ask-long` + manual test — WP3 |
| Window-level pan misfires with Drawers/keyboard | disable matrix 7.3 + harness tests — WP3 |
| Blur/streaming cost on A15 | 9.3 hard rule; Instruments 60 fps — WP2/WP3 |
| MorphIcon fidelity slips | ladder 2.7 with Icon swap fallback — WP1 |
| Composer `ShInputGroup` loses IME/CJK behaviour | keep v3 `UITextView` bridge inside `ShTextarea`; manual CJK marked-text test — WP1 + WP2 |
| Approval hidden under a queue | five channels (8.2); tests for arbiter; scene `approval-while-asking` — WP2 |
| Dark muted contrast on 13 pt text | tokens verified (2.1); `check-contrast.py` over dark scenes |
| Brand red leakage | `ShDot` only; `check-red.py` |
| lieflat licence (PolyForm NC) | style only + notice; **owner decision before commercial release** |
| `Hand to agent` available only when paired | menu entry shows only when `hasAgent`; queue-capable otherwise (existing hub behaviour) |
| zh strings overflow the 8-word budget analogue | zh budget 14 chars; lint; scene `*` zh shots |
| Native exceptions creeping back | `lint-ui.sh` whitelist by file |
| Priority arbiter surprises (answer behind approval) | Trace `Answer ready` + Peek; test rows in 5.5 |
| Haptics overuse | 9.2 list only |

### 13.2 Owner decisions still open (none block the build)
(a) lieflat licence for a commercial release; (b) whether to build the optional "clear the page when idle" setting (5.6) after v4.0; (c) whether Settings > Developer is DEBUG-only (default) or hidden behind a gesture in Release.

### 13.3 On-device checklist (iPhone 13 Pro Max, owner's device; light + dark; EN + zh-Hans)
1. Fresh install: first run shows exactly trigger, "Hi.", composer; no system prompt appears; mic prompt appears only on the first mic press; no photo-library prompt.
2. Menu: open with the left-edge swipe within 5 s unaided (5 testers); Stage-wide rightward drag when idle; no hint text; verify rubber band, haptic tick at threshold; does not open while typing / recording / in a Drawer / over the calendar month swipe.
3. 20-turn history: Home shows Stage + 1 Trace; Trace tap opens the right Peek; "yesterday's note in <= 10 s" test.
4. Recording: 60 s EN and 60 s zh dictation stays inside the Stage with fade; red appears only as the dot; primary button centre does not move; approval arriving mid-recording waits (dot) and appears after hand-off.
5. Ask with 3 sources: exactly +1 line; marker tap within 150 ms; card never clipped at the right gutter; marker 44 pt target by thumb; expand, open a source Drawer, forget a note, reopen the answer (deleted state), What was sent shows REPLACED/BLOCKED.
6. Approvals: low (Approve far from mic), high (hold 1.2 s with haptic ramp), queue of 3, approval while asking, Approvals page; Toast `Review` on another page; trigger dot on every page.
7. Offline (airplane): Ask saved, Trace `Offline. Will retry.`; unpaired task says Queued everywhere and never "sent".
8. Typing with an approval pending works; Ask vs Keep long-press override; wrongly Kept question recovered via Trace > Peek > Ask this.
9. Dynamic Type default / AX1 / AX3; Reduce Motion; Reduce Transparency; Bold Text; VoiceOver pass (Trace, Stage, markers rotor, menu focus handoff); Voice Control "Tap Menu".
10. Performance: 60 fps during menu drag and a 400-word stream (Instruments); thermal fair state drops blur.
11. zh-Hans live switch from the menu: no layout break at 32 pt CJK wrapping, Trace truncation, copy deck complete.
12. Charts: Insights reveal 500 ms, tooltip on long-press, "Show as table", VoiceOver descriptor.

### 13.4 Documented native-by-necessity exceptions (finite)
System permission prompts; `PhotosPicker`; screen-capture picker (`SCContentSharingPicker`) for Show & Tell; share sheet; keyboard and text selection; `ScrollView` physics; Live Activity/Dynamic Island/widgets/extensions (own UI); the native sheet *container* under `ShDrawer` (detents, interactive dismissal) with all content in `Sh*`.
