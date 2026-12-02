> **Superseded by UX v4** (`docs/design/ux-v4/00-spec.md`). Kept for history; the v3 Strip/Thread/Shell code has been removed.

# ANet Hi UX v3 — Final spec: "Hi, in big type"

Date: 2026-12-02. Status: implementation-ready. Supersedes the UX v2 spec (`docs/design/ux-v2/00-spec.md`) for everything on the home page, strip, tabs, composer, language and speech. Engine, tokens, icons, fonts and motion tokens are reused.

Base concept: **Concept A "Conversation-first (Pi-faithful)"** (owner 86 x2, flows 78, craft 80), plus the grafts from B and C that do not contradict it, with every judge must-fix resolved (Appendix A lists each one and where it is answered).

Target device: iPhone 13 Pro Max, 428 x 926 pt, notch (top safe area 47 pt, no Dynamic Island), home indicator (bottom safe area 34 pt). Minimum OS iOS 26. Swift 6.

Evidence note: the pi.ai study (01) is INFERRED only (pi.ai returned 403). Every Pi-derived choice below is a design decision, not a claim about Pi. The owner is asked for 6 Pi screenshots (first screen, mid-thread, listening, speaking, side menu, voice picker); sections 3, 5, 6 may be adjusted after that (Risk R11).

---

## 1. Concept and principles

### 1.1 Concept

Hi is one continuous conversation on one quiet page. Hi's latest substantive sentence is in very large type; you answer in a smaller, quieter voice; every capture, answer, task and approval is something Hi says back, in a sentence, with at most a thin typographic attachment under it. There are no cards, no rails, no header bar, no tab bar. Swipe left anywhere and a narrow strip (160 pt) slides in with three text tabs and one gear. Grandness comes from scale, whitespace, rhythm and slow motion, never from colour or decoration. The default language is English, always.

### 1.2 Principles (each is testable)

| # | Principle | Test |
|---|---|---|
| P1 | **Hi is the big voice.** The latest substantive Hi turn is >= 32 pt (en 34, zh 32) and its container is >= 40% of the thread viewport height (hero `minHeight = 0.4 x viewport`, text bottom aligned). Substantive = greeting, Ask answer, task/approval statement, summary, error. One-word acknowledgements ("Kept.") are NOT substantive and never take the hero slot. | Screenshot `typical`; measure hero font size and container height. |
| P2 | **Two voices, told apart by scale, ink and indent, not by boxes or mono.** Hi 34/24/19 pt in ink; you 22/18 pt in lighter ink, indented 40 pt. | Cover the labels in a screenshot; a stranger still tells who speaks. |
| P3 | **No chrome at rest.** Tappable elements at rest on a typical home: composer field, mic, plus, strip button (4). Plus the waiting line only while something waits. No bar, no tab bar, no chips, no filter rows. | Count tappables in `typical` and `first-run` (<= 4; waiting line is the only conditional 5th). |
| P4 | **Containers are a closed whitelist** (1.4). Everything else is text, spacing, ink and hairlines. | Grep test (1.4). |
| P5 | **Saving first, then a sentence.** The record is persisted before the visible acknowledgement; your turn appears <= 100 ms after Send; Hi's acknowledgement within 300 ms. | Kill the app 100 ms after the acknowledgement; the item exists. |
| P6 | **History calms down by one rule.** Size steps by age (only when a turn arrives, never while scrolling) and ink is a static function of age. There is NO scroll-distance dependent size or opacity. | Scroll 200 px with Instruments: no row changes font or opacity. Same sentence at age 0 vs age 3: size differs >= 40%, ink >= 35%. |
| P7 | **One horizontal gesture, owned by the page.** Swipe left opens the strip; swipe right closes it or, on a tab page, returns straight to the note (1 swipe). No row swipes anywhere. | 200 scripted diagonal drags on text: none fires two actions. |
| P8 | **Nothing waiting is ever hidden.** Anything that needs the owner is behind one tap from any scroll position: a pinned, non-scrolling waiting line above the composer. Turns that need an action never age. | Two approvals pending, scroll to month-old history: waiting line still on screen, one tap opens the approval in place. |
| P9 | **Truthful by construction.** Unpaired: tasks read "Kept for later. Nothing has been sent." and never "sent", "on its way", "delivered". | Unpaired build: grep rendered task strings; the only occurrence of `sent` is the key `task.queued.sub`; automated UI test. |
| P10 | **Restraint is the luxury.** Side margins 24 pt, 32 pt between turns. Colours: ink and paper only. Brand red only on the smile logo, the recording/LIVE dot and the unread dot. No emoji. Lucide icons only. | Colour audit script over screenshots (red pixels only in those three places). |
| P11 | **Language is English until the owner says otherwise.** Default `en` regardless of system language; switch to 简体中文 is live (no restart). Speech language is independent of UI language. | Device set to Chinese: first launch is English; speech default may still be zh-CN. |
| P12 | **Hi speaks rarely.** One greeting per cold open (or after > 30 min in background); none within 30 min of the previous one; never repeated text; silent for 90 s; greeting is never stored as a memory. | Unit test on `GreetingPolicy`. |

### 1.3 What v2 elements are REMOVED

All of these disappear from the home page. "Delete" files at the final cleanup step (13.6), after Widgets/Share no longer import them.

1. The 44 pt left time rail and the margin rule (`HiMarginRow`, `HiMarginNote`, rail time column, `showsTime`, unread dot in the rail).
2. Boxed slips and mono label bars (`HiSlip`, `HiLiveSlipView` as page content, `VOICE`, `ASK`, `STEP 1/3`, `HiStamp` as the primary status language).
3. Card chrome in Command/Onboarding slips (`CKPanel`, `CKRow` as boxes). Content logic stays; presentation becomes turns.
4. STACK clusters, summary rows, hidden runs, day folding and dashed day breaks in the main thread (`HiCluster`, `HiDayBreak`, `DayBreak.folded`). Replaced by a plain day marker (3.5) and weekly digest lines (4.4).
5. The header (`HiNoteHeader`: logo + calendar + search + filter row) and all header chips; `CalendarDropdown`; `FilterChips`; the composer chip row; the stock "More" confirmation dialog.
6. The pinned boxed tray (`HiPendingTray`, "Waiting N" tray). Replaced by the waiting line (7.1).
7. Row swipes (`HiSwipeRow`: delete/pin). Delete, Pin, Copy, Share, Info live in tap-reveal actions and the long-press menu.
8. Mic slide-left-to-cancel and slide-up-to-lock. Replaced by tap = locked, hold = talk, visible `Discard` / `Done` words and a 5 s Undo on a saved voice note.
9. The 28-bar `HiLevelMeter` on the page (kept only as `HiLevelMeter(live: false)` for widgets), replaced by a 2 pt level line.
10. `.refreshable` pull-to-refresh to load earlier history (replaced by an automatic sentinel).
11. Per-row capture time; mono kind labels. Time appears only after a tap on a turn, on the day marker and inside Memory.
12. `HiUndoRow` as a boxed row (becomes a Hi line with an `Undo` word).
13. The "3 pt edge handle" idea from the concept text: **not built**. The visible fallback is a 44 pt strip button (5.1).

Kept from v2 (do not touch): everything in 13.4.

### 1.4 Container whitelist (closed)

Only these may draw a background, border, fill or clip shape on the page:

1. **Framed thumb**: 1 pt border at `Color.sh.border`, radius 12 (`ShRadius.xl` is 14; use 12 literal in `FramedThumb`), around screenshot/photo/keyframe images only.
2. **Mic button**: 52 pt ink-filled circle (the only filled shape on the page at rest).
3. **High-risk waiting bar**: a full-width 52 pt ink-filled bar with paper-coloured text, only while a high-risk approval waits (7.1).
4. **Attach menu** is NOT a container: rows on paper separated by hairlines; the paper itself is `Color.sh.background` with a 1 pt top hairline.

Grep test (CI script `scripts/lint-containers.sh`, owned by WP0): in `HiDesign/Conversation/**` and `App/Sources/{Thread,Composer,Strip}/**`, `.background(`, `RoundedRectangle`, `.clipShape(`, `.overlay(RoundedRectangle`, `Capsule(`, `Circle()` may appear only in `FramedThumb.swift`, `MicButton.swift`, `WaitingLine.swift`. System sheets, context menus and the native date picker are exempt.

---

## 2. Visual system

### 2.1 Fonts

- **Geist** (Regular 400, Medium 500, SemiBold 600) and **Geist Mono** (Regular, Medium) are bundled as static files (no variable font). Therefore **no intermediate weights** (the concept B "dark weight 450" is NOT used; dark mode compensates with ink opacity, 2.5).
- Chinese glyphs: Geist has no CJK. Use a font cascade to `PingFang SC` Regular (400) for zh text and zh runs inside English text (`UIFontDescriptor.cascadeList = [PingFangSC-Regular]`). Do not synthesise bold for zh; Medium roles use PingFangSC-Medium.
- No second display typeface. Display sizes use Geist Medium with negative tracking.
- Font constructors: `Font.custom("Geist-Regular", size:, relativeTo:)` as in v2 `NoteTypography.swift`; new roles live in `Conversation/Core/ConversationTypography.swift` (WP0).

### 2.2 Type scale (contract: `ConversationTypography.swift`)

Sizes are Latin / zh-Hans (zh is set separately). "Track" is points of tracking (`.tracking`); zh tracking is 0 everywhere. `rel` = `relativeTo` text style. "Cap" = max `DynamicTypeSize` (`.dynamicTypeSize(...cap)`).

| Role | Font | Size en / zh (pt) | Leading en / zh | Weight | Track en | Ink | rel | Cap | Notes |
|---|---|---|---|---|---|---|---|---|---|
| `display` | Geist | 44 / 40 | 48 / 58 | Medium | -1.1 | ink 1.0 | `.largeTitle` | AX1 | First-run hero and empty page only. <= 3 lines. |
| `hero` | Geist | 34 / 32 | 40 / 46 | Regular | -0.7 | ink 1.0 | `.largeTitle` | AX1 | Latest substantive Hi turn. Length steps below. |
| `heroM` | Geist | 28 / 27 | 34 / 40 | Regular | -0.5 | ink 1.0 | `.title` | AX3 | Hero when text is long (rule 2.3). Also the latest Ask answer. |
| `heroS` | Geist | 22 / 21 | 29 / 32 | Regular | -0.3 | ink 1.0 | `.title3` | AX3 | Hero when text is very long. |
| `hi` | Geist | 24 / 23 | 31 / 35 | Regular | -0.4 | ink 0.72 | `.title2` | AX3 | Hi turns of age 1-2, and acknowledgements ("Kept."). |
| `hiOld` | Geist | 19 / 18 | 26 / 28 | Regular | -0.2 | ink 0.52 | `.body` | AX3 | Hi turns of age >= 3; digests (15/21 variant: `digest`). |
| `you` | Geist | 22 / 21 | 30 / 33 | Regular | -0.2 | ink 0.62 | `.title3` | AX3 | Your turns of age 0-1. Indent 40 pt. |
| `youOld` | Geist | 18 / 17 | 25 / 28 | Regular | 0 | ink 0.46 | `.callout` | AX3 | Your turns of age >= 2. |
| `live` | Geist | 30 / 28 | 38 / 42 | Regular | -0.5 | tones 1.0 / 0.6 / 0.35 | `.title` | AX2 | Your words while recording. One `AttributedString`. |
| `composer` | Geist | 22 / 21 | 28 / 31 | Regular | -0.2 | ink 1.0, placeholder `mutedForeground` | `.title3` | AX3 | |
| `action` | Geist | 20 / 19 | 26 / 28 | Medium | -0.1 | ink 1.0, underline 1.5 pt offset 4 | `.title3` | AX3 | Text action ("Allow", "Undo"). Hit height >= 44 via padding. Secondary action: ink 0.55 (no underline weight change). |
| `caption` | Geist | 13 / 13 | 18 / 19 | Regular | +0.1 | `Color.sh.mutedForeground` | `.footnote` | AX2 | Privacy line, "3 memories", scope. Not mono. Min 13 pt (no 11 pt anywhere). |
| `cite` | Geist | 13 / 13 | 18 / 19 | Medium | +0.1 | ink 1.0, underline 1 pt offset 3 | `.footnote` | AX2 | `[1]` after a sentence; tap area padded to 44 x 44 pt. |
| `day` | Geist Mono | 13 / 13 | 16 / 18 | Regular | +0.8, no caps | `mutedForeground` | `.footnote` | AX2 | `Tue 2 Dec`. Mono only for tiny technical text. |
| `mono` | Geist Mono | 12 / 12 | 16 | Regular | +0.2 | `mutedForeground` | `.caption` | AX2 | `0:42`, `T1`, hosts, ids. |
| `digest` | Geist | 15 / 15 | 21 / 24 | Regular | 0 | ink 0.46 | `.subheadline` | AX3 | Weekly digest line (4.4). |

Role count: 16 named roles, but the 4 "hero" sizes are one role with a length parameter (2.3) and `hi/hiOld`, `you/youOld` are the same role at two ages. Engineers implement 9 role families: `display`, `hero(step)`, `hi(age)`, `you(age)`, `live`, `composer`, `action`, `caption(+cite)`, `mono(+day)`.

Rules:
- Mixed zh/Latin runs: tracking 0 inside the zh paragraph; no per-run kerning in v3.0 (R6 checks `KV Cache 命中率` at 34 pt). Leading for zh >= 1.4 x size (table values already satisfy it).
- Minimum text size on the page is 13 pt.
- Maximum measure: 380 pt column (hero en ~ 22-26 chars/line at 34 pt; zh ~ 11 chars/line at 32 pt).
- Bold Text accessibility setting: all Regular roles step to Medium; Medium stays Medium (no SemiBold step on the page).

### 2.3 Hero length rule (deterministic, no measuring)

The hero size is a pure function of the string, so it is stable across renders and animation:

| Step | Role | en: characters | zh: characters |
|---|---|---|---|
| 1 | `hero` 34 / 32 | <= 60 | <= 28 |
| 2 | `heroM` 28 / 27 | 61-110 | 29-52 |
| 3 | `heroS` 22 / 21 | > 110 | > 52 |

- Copy lint: every curated Hi hero string (greetings, state lines) must be step 1 (<= 60 en chars, <= 9 words). Dynamic lines (approvals with agent-provided text) may fall to steps 2-3; they never wrap beyond 5 lines at step 3 (clamp with "More").
- Ask answers use `heroM` while latest (28 pt, up to 10 lines, then `More`); they age through `hi` and `hiOld` like any other turn.
- Ordering invariant at all Dynamic Type sizes: `hero >= hi >= you` (2.6); implementation clamps `hero = max(hero, hi x 1.12)`.

### 2.4 Aging model (the single rule, resolves R2)

- **Age** of a Hi turn = number of newer *substantive* Hi turns (acknowledgements and system lines do not count). Age of a You turn = number of newer You turns.
- **Tier table:**

| Age | Hi | You |
|---|---|---|
| 0 | `hero*` (only if the turn is from the last 12 h; otherwise `hi`) | `you` |
| 1 | `hi` | `you` |
| 2 | `hi` | `youOld` |
| >= 3 | `hiOld` | `youOld` |

- Acknowledgements ("Kept.", "Kept the photo.") are always `hi` (24 pt, ink 0.72), regardless of age, and drop to `hiOld` at age >= 3 relative to the newest substantive turn.
- **Pending turns never age**: task drafts awaiting Send, approvals, clarifications, permission priming (unresolved) stay at `hi` or above with ink 1.0 until resolved (P8). On resolution they rewrite into a one-sentence outcome and age normally.
- **When tiers are applied**: only when the turn list changes (a turn arrives or is removed). `ThreadModel` (memoised view model, never recomputed in `body`) emits `[ThreadItem]` with a `tier`. Rows currently off-screen change tier with animations disabled (`Transaction.disablesAnimations`). Rows on screen change with the "age shift" (8, M4).
- **Ink by age is static.** No `scrollTransition`, no distance-based opacity. Images: thumbs shrink 180 -> 120 pt at `hiOld` (on arrival only).
- Day change, scrolled history and digests use the old tiers (calm, small) and never show the hero.

### 2.5 Colour tokens (existing HiDesign tokens only)

All from `Color.sh` (`Packages/HiDesign/Sources/HiDesign/Theme/Tokens.swift`); ink steps are `Color.sh.foreground.opacity(x)`.

| Use | Token |
|---|---|
| Paper | `Color.sh.background` (set explicitly on the page root and on tab pages) |
| Ink 1.0 / 0.72 / 0.62 / 0.52 / 0.46 | `Color.sh.foreground` with opacity |
| Muted text (captions, day, mono, placeholder) | `Color.sh.mutedForeground` (solid, NOT 55% ink; guarantees >= 4.5:1: #737373 on white = 4.7:1) |
| Hairlines | `Color.sh.border` 1 pt (`1 / displayScale` px) |
| Thumb border | `Color.sh.border` (dark: 18% white via token) |
| Success tick (settings change) | `Color.sh.success` only on `AnimatedCheck` (kept from v2, <= 16 pt) |
| Destructive | not used on the page; "Delete" and "Deny" are ink text actions |
| Brand red | `Color.sh.brand` only: logo, recording dot, unread/waiting dot |

Tail tone of live text (0.35 ink) is transient (volatile words) and exempt from contrast rules; under Increase Contrast it becomes 0.55.

### 2.6 Spacing and measure

| Item | Value |
|---|---|
| Side margins | 24 pt (20 pt at AX2+) |
| Text column | x = 24..404, 380 pt |
| You indent | +40 pt left (column x = 64..404, 340 pt) |
| Between turns of different speakers | 32 pt |
| Within a turn (text -> attachment line / caption) | 12 pt (caption), 16 pt (thumb) |
| Before day marker / after | 56 / 28 pt |
| Before digest group / between digests | 40 / 16 pt |
| Top safe area | 47 pt; top row 44 pt (y 47..91) |
| Thread viewport | y = 91 .. (composer top - stacked pinned lines) |
| Top fade mask | 48 pt, `Color.sh.background` to clear (uses token, works in dark) |
| Bottom fade mask | 24 pt above the pinned stack |
| Minimum hit target | 44 x 44 pt everywhere (`HiNote.minHit`) |

### 2.7 Hairlines

1 pt `Color.sh.border`: composer rule (x 24..404), attach menu row separators, strip left border, tab page row separators. Nothing else has a rule (no day rules, no dashed lines).

### 2.8 Dark mode

- Paper `Color.sh.background` dark (#0A0A0A). Ink = `Color.sh.foreground` dark (#FAFAFA) **capped at 94%** at hero sizes to avoid halation: `inkMax = 0.94`; tiers multiply (0.94, 0.68, 0.58, 0.49, 0.43). Increase Contrast removes the cap and floors tiers at 0.66.
- Images are not dimmed. Thumb frame stays 1 pt at `Color.sh.border` dark.
- Fade masks use the background token, so they are correct in both modes.
- Hero weight stays Regular (no 450); on-device check R12.

### 2.9 The logo's place

- Smile logo (`Icon(.smile)` / existing asset), brand red, 20 pt, at x = 24, y = 59 (top row, vertically centred in 47..91).
- Visible when the thread is within 120 pt of the top or the thread is empty/first-run; it fades out (150 ms) once the user scrolls up beyond that and when the keyboard is up or listening. It returns on scroll back to latest.
- Not interactive (VoiceOver label "Hi", `accessibilityHidden` = false, not a button). Tap does nothing (resolves the old "tap = scroll to latest" collision). The way back to now is the `Back to now` word (3.4).
- It is also the only place the red appears at rest, besides the unread/waiting dot on the strip button.

### 2.10 Icons

Lucide only via `Icon` / `MorphIcon`. Required glyphs and status in `HiDesign/Icons/LucideIcons.swift`:

| Use | Lucide | Present? |
|---|---|---|
| Strip button | `panel-right` | **ADD in WP0** (ISC-licensed Lucide path data, same pipeline as the others; register in the name table) |
| Gear | `settings` | yes |
| Mic / stop | `mic` / `square` | yes |
| Plus | `plus` | yes |
| Send | `arrow-up` | yes |
| Lock (tap-lock marker) | `lock` | yes |
| Back | `chevron-left` | yes |
| Disclosure | `chevron-right` | yes |
| Check (selected trust level / setting) | `check` | yes |
| Attach rows | `image`, `scan` (screenshot), `monitor-play` (Show & Tell), `camera`, `clipboard-paste`, `link` | yes |
| Play/Pause | `play`, `pause` | yes |
| Search | `search` | yes |
| Calendar | `calendar` | yes |
| Wifi off | `wifi-off` | yes |

No SF Symbols in app UI. Icons on the page: only mic/stop/arrow-up/plus/panel-right, 18 pt icons in the attach rows, and `settings` in the strip.

---

## 3. Home screen and every state

### 3.1 Geometry (428 x 926 pt)

```
y=0    +------------------------------------------------+ 428
       |  status bar / notch                        47  |
y=47   |  [smile 20]                          [panel-r] |  top row 44. logo x=24. button 44x44 hit x=372..416
y=91   |                                                |  <- top fade mask 48
       |   THREAD VIEWPORT                              |  x=24..404 (380). bottom-anchored
       |   (defaultScrollAnchor(.bottom))               |
       |                                                |
y=692  |  [fade mask 24]                                |
y=692  |  Waiting line (only if waiting)          44    |  y=692..736 pinned, never scrolls
y=736  |  Intent line (only while text)           36    |  y=736..772
y=772  |  Composer zone                           120   |  y=772..892
       |    field  x=24..340  y=780..828  rule y=828    |
       |    mic 52 circle x=352..404 y=772..824         |
       |    plus 44 hit x=24..68  y=836..880            |
y=892  |  home indicator                          34    |
y=926  +------------------------------------------------+
```

- At rest (no waiting, no text) the thread viewport runs y = 91..772 (681 pt). Pinned lines stack upward from y=772 and shrink the viewport.
- The composer zone is a `safeAreaInset(.bottom)` of the page; the keyboard pushes it up (system curve); the thread keeps its latest turn visible (`scrollPosition` anchor `.bottom`).
- Strip button: `panel-right` 20 pt, ink 0.38, centred in a 44 x 44 hit area at x = 372..416, y = 47..91. 6 pt red dot at its top-right (x=406,y=57) when something is unread or waiting. Always present for VoiceOver/Switch Control/Voice Control ("Show menu"); visually fades to 0 while listening and while the keyboard is up (still hit-testable by VO).
- The thread is one `ScrollView` with `LazyVStack`; row IDs = `StreamEntry.id` (stable). Content inset top 32 pt below the top row.

### 3.2 Typical home (returning, evening, 5 turns)

```
+------------------------------------------------+ 428
|  [smile]                              [panel-r]|  y47
|  ..fade..                                      |  y91
|   Tue 2 Dec                                    |  day 13 mono, mutedFg
|                                                |
|          Remind me to send Mia the quote       |  you 22/30, ink .62, x=64
|                                                |
|   Kept for later. Nothing has been sent.       |  hi 24/31, ink .72  (pending: ink 1.0)
|   Agent: Research.                Pair now     |  caption + action
|                                                |
|          [thumb 180x120]  Pricing page         |  you, framed thumb x=64
|                                                |
|   Kept the screenshot.                         |  hi (ack) 24/31
|                                                |
|                                                |  32
|   Evening.                                     |  hero 34/40, ink 1.0
|                                                |  (hero container min 272 pt = 0.4 x 681)
|  ---------------------------------------------|
|  Say or write anything                  ( mic )|  composer 22 placeholder; mic 52 (ink fill)
|  ---------------------------------------------|  rule y=828
|  [+]                                           |  plus 44 hit
+------------------------------------------------+
```

Hi hero ("Evening.") is ephemeral (never stored). It stays in the thread for the session (as age-0 substantive turn) and ages normally as other substantive turns arrive; it is discarded at next cold open.

### 3.3 First run (never has an entry)

```
+------------------------------------------------+
|  [smile]                              [panel-r]|
|                                                |
|                                                |
|                                                |
|   Hi.                                          |  display 44/48 Medium, ink 1.0, x=24
|   I keep what                                  |
|   you tell me.                                 |  (3 lines max)
|                                                |
|   Everything stays on this phone.              |  caption 13, fades in at 1.4 s (M1)
|   中文                                         |  action 20 at 1.8 s, first run only: switches UI to zh live
|                                                |
|  ---------------------------------------------|
|  Say or write anything                  ( mic )|
|  ---------------------------------------------|
|  [+]                                           |
+------------------------------------------------+
```

- Text block bottom-aligned at y ~ 640. No chips, no tutorial, no tips.
- `中文` is the only language affordance on first run; after the first entry it is gone (language is in Settings).
- After the first entry Hi says (hi 24 pt, once): "Got it. Say anything else, or leave it here."
- Zero system prompts at first run: mic permission is requested only on first mic use after priming (3.12). Photos/screenshots use `PHPicker` (no prompt). Speech: first use of `SpeechAnalyzer` may or may not prompt (E10); priming sentence exists for it either way (3.12).

### 3.4 Scrolled state and "Back to now"

- Scrolling up: logo and strip button dim per 2.9 / 3.1. Older turns appear in calm tiers; older day markers appear inline (3.5).
- When the viewport top is more than 1.5 screens above the latest turn, a text action `Back to now` (action 20) appears bottom-right, pinned just above the pinned stack (right edge x=404, y = stack top - 52, 44 pt high) with a 150 ms fade. Tap -> scroll to latest (`Motion.smooth`). This is the single way back from any jump.
- Auto-load of earlier history: sentinel `Color.clear.onAppear` at the top of the loaded window calls `loadEarlier` (`NoteStore` window <= 400 rows / 90 days). Overscroll at the top does **nothing else** (no search reveal; resolves the B collision).

### 3.5 Day marker

`Tue 2 Dec` in `day` role at x=24; `Today` / `Yesterday` for those two days (localised); 56 pt above, 28 pt below; no rules, no counts, not sticky. After 14 days back, day markers are replaced by digests (4.4). Tapping a day marker opens Memory at that day (5.4/6.3). Date text via `Date.FormatStyle` with `.locale(.hi)`.

### 3.6 State catalogue (home)

| State | What the page shows |
|---|---|
| First run | 3.3 |
| Returning, nothing pending | Last turns + ephemeral greeting hero (2.3, copy 12.3) |
| Quiet greeting on / greeted < 30 min ago | No greeting; last turn stays in its tier; page ends at the composer |
| Waiting (low) | Greeting replaced by "One thing needs a yes from you." + `Review`; waiting line pinned (7.1) |
| Waiting (high) | Waiting bar (ink) pinned and auto-expanded once per cold open; no greeting (7.1) |
| Unpaired with queued tasks | Greeting "Two tasks are kept for later." + caption "Nothing has been sent." + `Pair now` |
| Offline | Greeting normal; caption line under composer rule only on first failed action ("No connection. I'm still keeping everything.") |
| Typing | Intent line appears (5.2); older turns fade to 30% (150 ms) |
| Listening | 5.3 |
| Strip open | 6.2 |
| Search / Memory | 6.3 |
| Empty after delete-all | Same as first run without the `中文` action; line "Nothing here yet." in display |
| Error saving | 4.17 |
| Reduce Transparency | Masks become solid paper rectangles (same size) |
| Large text (AX) | 8.1 |

---

## 4. Conversation rendering rules (every entry kind)

General grammar: a **turn** = text block (+ optional attachment line <= 1 line caption + thumb/waveform only when it earns it). No containers except 1.4. "Big" = hero/ask tiers while latest; "shrinks" = tier table 2.4; "collapses" = clamp with a text word (`More`).

Turn interaction semantics (**one meaning per element**):

| Element | Tap | Long press |
|---|---|---|
| Plain text (you / Hi) | Toggles the action line under it: `time . Copy . Pin . Delete` (caption + 3 text words, 13/20 pt, 44 pt hit); auto-hides after 6 s or on scroll | Native context menu: Copy, Select text, Pin/Unpin, Share, Info, Delete |
| Hero / ask text | Same as plain text | Same |
| Framed thumb / keyframe | Opens the viewer (E2, existing `NoteCovers`) | Same menu |
| `Play` word / waveform | Plays/pauses the audio | Same menu |
| Citation `[n]` | Opens the source sheet | none |
| Text action word | Performs it | none |
| Day marker | Opens Memory at that day | none |
| Waiting line | Expands approval in place (7.1) | none |

There is **no** "tap to enlarge". "Select text" opens a native sheet (medium detent) with selectable text of that turn (resolves the pager/selection conflict, R3); in-page native selection is disabled. Info opens the existing info sheet. Delete shows the Hi line "Deleted." + `Undo` for 5 s (restores via `NoteStore` 7-day recently deleted logic; unchanged).

First-use hint (once, after the third saved item): Hi line in `hi` size, "Tap anything I show to copy or delete it." (key `tip.tap`).

### 4.1 Rendering table

| Kind | You (smaller) | Hi says | Attachment / small | Collapses |
|---|---|---|---|---|
| **Typed text** | verbatim, `you` | `Kept.` (ack, `hi`). No ack for further lines within 60 s (Hi stays quiet in flow) | caption time after tap | > 8 lines: 6 lines + `More` |
| **Voice (done)** | final transcript, `you`, with waveform underline | `Kept your voice note. 0:42.` (+ later `Titled it "..."`) | waveform line + `Play` word + `0:42` mono | transcript > 6 lines: 4 + `More` |
| **Screenshot** | framed thumb 180 x 180 max | `Kept the screenshot.`; if OCR text: `It says "Invoice 4412, due Friday."` in `hi` | caption: source app / time (if older than today) | Burst: 3+ within 60 s -> `Kept 4 screenshots. 1 was a duplicate.` + 2 x 2 grid of 84 pt thumbs (each opens viewer; caption is inert) |
| **Show & Tell** | caption `Show & Tell . 1:12` + up to 3 keyframes in a row (3 x 96 + 2 x 12) | `Watched 1:12 and listened. Here's what I caught.` + <= 3 sentences in `hi` | `Transcript` word | transcript hidden until tapped |
| **Photo** | framed thumb 180 | `Kept the photo.` (+ optional observation) | caption | like screenshot |
| **Link / share** | host + title, one line, `you` | `Saved the link from stratechery.com.` (+ 1 summary sentence when enabled) | `mono` host | summary > 3 lines: `More` |
| **Paste** | first 3 lines, `you` | `Kept what you pasted. 1,240 characters.` | caption count | always 3 lines + `More` |
| **Ask** | question, `you` | answer streams at `heroM` (latest) with `[n]` cites | scope caption, privacy line, `What was sent` | > 10 lines: `More`; sources listed in sheet only |
| **Task draft** | instruction, `you` | paired: `I can hand this to Research. Send it?`; unpaired: `Kept for later. Nothing has been sent.` | caption `Agent: Research. Trust: Ask each time.`; actions | none |
| **Task queued/running/done/failed** | none | see 4.9 | steps caption | steps fold into `Steps` |
| **Approval low / high / expired** | none | see 4.10 | scope caption | none |
| **Setting change** | the command, `you` | `Cloud answers are off.` + `Undo` 8 s | none | none |
| **Permission priming** | none | `To hear you, I need the microphone.` + `Allow` `Not now` | `Audio stays on this phone.` | resolved: `Microphone is on.` |
| **Setup / pairing** | none | `Hi isn't paired yet.` + `Pair now` | caption | resolves |
| **Error / offline** | none | what is saved + one action | code in mono only after tap | folds into waiting line if it needs action |
| **Day change** | none | day marker | none | > 14 days: digests |

### 4.2 User text

`you` role, 40 pt indent, left aligned (not right aligned: reads as an aside to Hi's column). Long text > 8 lines collapses with `More` (inline expand, 250 ms `Motion.smoothOut`). Hi's `Kept.` ack appears 120 ms after the lift (M2), persisted first. Plain text within 60 s of the previous capture gets no ack (silent save); the turn itself is the confirmation (no check mark, no extra chrome).

### 4.3 Ask answers

- Order: your question (`you`), scope caption if time-scoped (`From 24 to 30 Nov.`, tappable: opens range chooser = `Memory` with that range), Hi's answer streaming in `heroM` with word reveal M1 (reveal chunks as streamed text arrives), citations `[1] [2]` inline (`cite`), then the **privacy line** (`caption`, one or two lines): "Used 2 memories. Sent to DeepSeek with 2 details hidden." (local: "Used 2 memories. Answered on this phone."), then two text words on one line: `What was sent` (expands in place, `hiOld`-size, the redacted outbound text; ink 0.52) and `More from these memories` (opens Memory filtered to the cited items).
- Tap `Hidden:` expansion: tapping the privacy line expands to "Hidden: a phone number, an email." (categories only, never values).
- The privacy line is **never collapsed or hidden** on any cloud answer.
- Citation sheet: native `.sheet` detent `.medium`; source memory as `hero`-step text, `Show in thread` action (jumps via `window(around:)`, then `Back to now` appears).
- Failure/offline/cloud-off/no-answer: 4.17.

### 4.4 History: older days and digests (the 6-month answer)

- Today and the previous 14 days are real turns (calm tiers, day markers).
- Older than 14 days the thread shows **one weekly digest line** per week (`digest` 15/21, ink 0.46), deterministic text from titles (no cloud): "Week of 14 Sep. KV cache notes, the quote thread, 3 screenshots on pricing." Max 2 lines. Tap a digest: unfolds that week in place into its day markers and turns at `hiOld`/`youOld`; tap again or `Collapse` word re-folds. Data: SQL aggregate (`Projection` option `weeklyDigests`) in WP1.
- The window stays <= 400 rows / 90 days; unfolding calls `window(around:)`. The hero never gets heavier with age: at 6 months the home looks as clean as on day 1.

### 4.5 Voice

States (one turn, in place):
1. **Live** (while recording): whole page enters listening mode (5.3). Nothing is added to the thread until stop.
2. **Saving** (stop pressed): the live text eases into the `you` slot (320 ms) with the waveform line drawing (420 ms). Record is persisted before the ease starts.
3. **Transcribing** (only when live transcript failed or was off): your turn shows the waveform + `Writing it up...` (caption, `mutedForeground`); when the file transcription returns, text fades in (M3).
4. **Done**: `you` transcript with a 1.5 pt waveform underline across the text width (static peaks from `HiWaveform` data) and `Play` word + `0:42` mono at the end of the underline; Hi ack `Kept your voice note. 0:42.` Optional `Titled it "..."` appended in place (crossfade 180 ms).
5. **Failed**: you turn = waveform + `I couldn't read this one.` (caption) + `Try again` action (existing `retryVoice`). The audio is always kept.
6. **Fixed terms** (post-correction, 11.5): caption under the transcript `Fixed 2 terms.` + `Undo`.
Playback: tap `Play` word; playhead sweeps the underline; word tone-follow (words tone ink 0.62 -> 1.0 by `audioTimeRange`) is **v3.1**, not in v3.0.

### 4.6 Screenshot, photo, Show & Tell, link, paste

As table 4.1. Thumb frames per 1.4 (1). Screenshot flow: **auto-ingest** (existing `ScreenshotIngestor`, when the owner enabled it) produces the same turn with no taps; manual: `+` > `Screenshot` > picker (2 taps + pick, no permission prompt). Burst merge: >= 3 screenshots within 60 s become one turn; the caption "Kept 4 screenshots." is inert; each of the 2 x 2 thumbs (84 pt, 12 pt gap) opens the viewer (E2) at that image.
Show & Tell: recording is started from `+` > `Show & Tell`; system broadcast picker flow unchanged (`ShowAndTell.swift`); on finish the turn appears; a Live Activity runs meanwhile (existing).
Link: preview line is plain text (host in `mono` caption, title in `you`); tap opens the link (SFSafariViewController, existing behaviour). Paste: first 3 lines, `Kept what you pasted. N characters.`

### 4.7 Task draft, queued, running, done, failed

Paired:
- Draft: Hi (pending, never ages) `I can hand this to Research. Send it?` + `Send` `Edit`; caption `Agent: Research. Trust: Ask each time.`
- Sending: `Sending...` (hi) with crossfade; becomes `Working on it.` once the hub confirms.
- Running: `Working on it. Step 2 of 4: reading the papers.` updates **in place** (crossfade 180 ms); while it is the latest substantive turn it is hero-tier; caption steps fold into `Steps`.
- Done: `Done: Quote follow-up.` + 1 paragraph result in `hi` + `Open result` action (existing result viewer).
- Failed: `Research couldn't finish: no access to Drafts.` + `Try again` `Dismiss`.
Unpaired (never pretends):
- Draft or queued: **`Kept for later. Nothing has been sent.`** (hi, ink 1.0, pending), caption `Agent: Research. It goes out once Hi is paired.`, action `Pair now`. No `Send` word exists in this state.
- After pairing: Hi line `Hi is paired. Send the 3 kept tasks?` + `Send all` `Review`. `Send all` goes through CommandHub as today.
Copy rule: the strings in the unpaired path never contain "sent" except `task.queued.sub` ("Nothing has been sent."); UI test enforces (P9).

### 4.8 Setting change

Slash/natural command (existing `OnboardingCommands`) or Settings tap writes a SETTING event (existing `SettingsLedger`). In the thread: your command (if typed), then Hi `Cloud answers are off.` + `Undo` for 8 s (unchanged ledger undo). After 8 s the line stays without Undo. Settings page also shows the value (the thread is not the only record).

### 4.9 Approval low / high / expired

- **Low risk**: Hi turn `Research wants to open 3 links.` (hi, ink 1.0, pending) + actions `Allow` (primary) `Not now` (secondary); `Allow always` is in the long-press menu only. Resolves into `Allowed once.` / `Not allowed.` (hiOld).
- **High risk**: Hi turn at `heroM`: `Research wants to delete 14 files in Drafts.` + `hi` line `This can't be undone.` + three caption fact lines: `What: 14 files`, `Where: Drafts / Quotes`, `Undo: not possible`. Primary word **`Hold to allow`** (action 20): the hairline under the word fills left to right over 600 ms while held (M10); releasing early retracts in 150 ms; haptic rigid on start, `.success` on completion. Secondary `Deny` (ink 0.55) = one tap, no hold. VoiceOver alternative: double-tap opens a confirm alert (9.2). The 56 pt ring from concept A is dropped.
- **Expired**: `That approval timed out. Research stopped.` (hiOld) — only written by the engine when the agent's own timeout fires; approvals never expire silently.
- Trust: T0-T3 in 7.3.

### 4.10 Permission priming, setup, first-run follow-ups

- Priming turns are Hi sentences with two words, never a system prompt cold: `To hear you, I need the microphone.` `Allow` -> system prompt; `Not now` -> `No problem. I'll ask again when you try voice.` Notifications: `To tell you when something needs a yes, I need notifications.` Screenshots auto-keep: `To keep screenshots for you, I need to see new ones.`
- After success: a one-line rewrite `Microphone is on.` (hiOld).
- Setup guide items (pairing, faster entries) appear as Hi turns once each, at most one per cold open, and never while recording or while something waits. Dismissed with `Not now` = not shown again for 7 days.

### 4.11 Day changes

Midnight rollover while the app is open: a day marker line is inserted with the next turn (no live insertion). Date display follows `.locale(.hi)`.

### 4.12 Errors and offline (never a red banner)

| Case | Hi line | Actions |
|---|---|---|
| Ask offline | `No connection. Your question is saved.` + up to 3 local result sentences from Memory in `hi` | `Try now` |
| Cloud answers off | `Ask uses the cloud. Turn that on?` | `Turn on` `Not now` (Turn on = SETTING event with Undo) |
| Ask service error | `Couldn't reach DeepSeek. Your question is saved; I'll answer when I'm back.` | `Try now` |
| No answer | `I couldn't find that in your memory.` + caption `Searched 4,102 memories.` | `Ask without memory` `Search Memory` |
| Voice live transcript fails | caption `Recording. I'll write it up when you stop.` (in listening mode) | none |
| Mic denied | `I can't hear you. Allow the microphone in Settings.` | `Open Settings` |
| Save failed | `I couldn't save that. Your text is still here.` (draft stays in composer) | `Try again` |
| Network back after queued Ask | `Back online. Here's your answer.` + answer | none |
Error codes appear only as `mono` caption after tapping the turn.

---

## 5. Composer and capture interactions

### 5.1 Resting composer

- Field: a borderless single line, `composer` 22 pt, placeholder "Say or write anything" (`mutedForeground`); rotating hints after day 3, one per cold open: "Ask about last week", "Paste a link", "Tell me what to do". 1 pt rule under it x=24..404, y=828.
- **Mic**: 52 pt ink-filled circle at x=352..404, y=772..824, Lucide `mic` 22 pt in paper colour. The one filled shape on the page. Hit area 60 x 60.
- **Plus**: 44 x 44 hit at x=24..68, y=836..880, Lucide `plus` 22 pt ink 0.55.
- No send button at rest. When the field is non-empty the mic morphs to `arrow-up` (`MorphIcon`, 220 ms).
- Typing: keyboard rises; the field grows up to 6 lines then scrolls; turns above fade to 30% (150 ms) while the field is focused.

### 5.2 Intent line (one send path, resolves the Return ambiguity)

When the field is non-empty a 36 pt line appears directly above the composer (y=736..772, 150 ms blurFade 4 pt): three words in `action` 20 pt: `Keep`  `Ask`  `Hand over`. The **selected** word is ink 1.0 with underline; the others are `mutedForeground` without underline. The arrow/Return sends the selected intent. Tapping another word only selects it (does not send).
- Default selection (prediction): text ends with `?` or `？`, or starts with a question word (en: what/when/why/how/who/where/which/did/do/does/is/are/can/could/should; zh: 什么/怎么/为什么/谁/哪/有没有/吗/呢 at end) -> `Ask`; `NoteFormat.looksLikeCommand` -> `Hand over` (only if an agent exists, else `Keep`); otherwise `Keep`. Typing `?` flips the selection to `Ask` unless the owner manually chose another word for this draft.
- Return key follows the existing `hiEnterSaves` (default true): Return sends the selected intent. If `hiEnterSaves` is false Return inserts a newline and the arrow sends.
- A manual choice sticks until the field is emptied.
- Slash: typing `/` shows up to 5 vertical rows in `you` size above the intent line (deterministic settings/permission commands from `OnboardingCommands`); no chips.
- VoiceOver: the intent line is a segmented radio group labelled "Send as".

### 5.3 Hold-to-talk, tap-to-lock, listening mode

Gestures on the mic (state machine = `MicGesture`, extracted in WP0, unit-tested):

| Input | Result |
|---|---|
| Tap | Start recording, **locked**. Mic becomes `square` (stop). |
| Press and hold >= 280 ms | Hold-to-talk. Release = save (stops). |
| Tap `square` / `Done` word | Stop and save. |
| `Discard` word (locked mode) | Stop, delete the audio, no turn. |
| Release a hold | Always saves; Hi line `Kept your voice note.` shows `Undo` for 5 s (Undo deletes it, existing delete logic). |
| Phone call / route loss | Save partial, annotate "Interrupted at 2:10" (existing logic). |
No horizontal or vertical drag semantics exist on the mic. The pager is `scrollDisabled` from touch-down on the mic until the recording ends. The system back-gesture does not apply (no `NavigationStack`).

**Listening mode** (entered on touch-down, 280 ms `ease-out`, M5):
```
+------------------------------------------------+
|  [smile dim 0]                                 |  logo and strip button fade out
|   (thread snapshot at 20% opacity, frozen)     |  hit-testing off; thread model paused
|                                                |
|   * Listening.                          中  EN |  caption 13; red 6 pt PulseDot; chip right
|                                                |
|   Okay so the KV Cache hit rate                |  live 30/38: committed ink 1.0
|   went up after we moved the                   |  firm ink 0.6
|   agent to the new qu                          |  tail ink 0.35
|                                                |  bottom anchored, grows upward only
|   ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~                |  2 pt level line, 2..10 pt amplitude
|   0:18                         Discard   Done  |  mono 12 | actions 20 (locked mode)
|                                           ( [] )|  stop 52 pt (mic morphed to square)
+------------------------------------------------+
```
- Live text is a single `AttributedString` rebuilt at <= 8 Hz (120 ms coalescing). The thread is **not** re-laid out during recording: render it as a frozen snapshot at 20% (`.opacity(0.2)`, `.allowsHitTesting(false)`, ThreadModel updates paused).
- Level line: custom `Path` in an isolated `TimelineView(.animation(minimumInterval: 1/20))`, 10 fps when `ProcessInfo.thermalState >= .fair` (R14). It is outside the observed stream state.
- The **language chip** `中  EN`: two glyph groups in `caption`; active one ink 1.0, other `mutedForeground`; tap switches speech language for this recording (the analyzer is swapped over the same audio, 11.4) and the choice becomes the default for next time. Hit area 44 x 44. It is the only control besides Discard/Done/stop.
- If live transcription fails: line `Recording. I'll write it up when you stop.` (caption); level line continues; the file is still written.
- Hold-to-talk shows no `Discard`/`Done` (finger is on the mic); `Discard` appears only in locked mode.
- Mic circle grows 52 -> 76 pt while held (`Motion.snappy`).

### 5.4 Attach (`+`)

Tap `+`: a vertical list rises above the composer (rows 56 pt, `you` 22 pt text, 18 pt Lucide icon at left, hairlines between rows, paper background with 1 pt top hairline; no blur material, no radius). Rows: `Photo`, `Screenshot`, `Show & Tell`, `Camera`, `Paste`, `Link` (6 rows = 336 pt; thread dims to 30%). Dismiss: tap outside, swipe down on the list, or tap `+` again (`+` rotates to `x` via `MorphIcon`).
- `Photo`: `PHPicker` (no permission). `Screenshot`: `PHPicker` filtered to screenshots. `Camera`: system camera (permission priming first). `Paste`: reads the pasteboard (system paste banner is acceptable); empty -> Hi `Nothing to paste.` `Link`: opens a one-line field in the composer prefilled from the pasteboard if it holds a URL.
- Share sheet, widgets, back-tap, Control Center and App Intents entries are unchanged (engine).

### 5.5 Send motion

Send (arrow or Return) with the selected intent: the record is persisted first. The composer text lifts: 380 ms spring (`Motion.lift`, response 0.38, damping 0.86) up ~56 pt into the `you` slot (same size, no scale), while the field clears over 160 ms ease-in; Hi's acknowledgement begins 120 ms later. Haptic `.soft`. Reduce Motion: crossfade 150 ms, no travel.

### 5.6 Paste, share, Show & Tell entries

- Pasting into the field is native. A pasted > 600 characters body is kept as a **Paste** entry (existing `paste` logic) when `Keep` is chosen.
- Share extension and Show & Tell entries feed the same turns (4.6). Hi stays silent on entry via widgets/back-tap/share (no greeting).

### 5.7 Keyboard

`scrollDismissesKeyboard(.interactively)` on the thread. Opening the strip or a tab resigns first responder. The composer stays on the note page, never in the pager content that moves.

---

## 6. The swipe-left strip ("back of the note")

### 6.1 Structure and gesture

- Root container `HiRootView` hosts a horizontal `ScrollView(.horizontal)` with two pages: **note page** (428 pt wide) and **strip** (160 pt wide), content width 588 pt. `scrollIndicators(.hidden)`, `scrollBounceBehavior(.basedOnSize)`, custom `ScrollTargetBehavior` `StripTargets` with exactly two stops (offset 0 = closed, 160 = open).
- **Commit rule** (on release): open if translation >= 64 pt **or** predicted end >= 112 pt (velocity > ~500 pt/s); otherwise snap back. Close mirrored. Rubber band past fully open: resistance 0.35, cap 36 pt.
- **Begin rule**: horizontal first if `|dx| > 8 pt` and `|dx| > 1.4 |dy|` (handled by the native paging arbitration; the numbers are the acceptance target of the prototype gate 13.7).
- **Visible alternative**: the 44 pt `panel-right` button (3.1) and VoiceOver custom action "Show menu" + Voice Control name "Show menu". Single tap on the button animates open with `Motion.smooth`.
- Haptic: `.light` impact when the 64 pt threshold is crossed; `.soft` when settled open; none on cancel.
- **Fallback decision gate (13.7)**: if the nested vertical `ScrollView` + horizontal pager fails the prototype checks, switch to `UIPanGestureRecognizerRepresentable` (a `UIGestureRecognizerRepresentable`, iOS 18+) with the same numbers; the rest of the spec is unchanged.
- State preserved while open: scroll position, composer draft and selection. The note page is non-interactive while the strip is open: it shows the left 268 pt of the note (x 0..268 visible; moved by 160), dimmed to ink 0.40 (`.opacity(0.4)`), tap anywhere on it closes.

### 6.2 Strip layout (160 pt, full height, paper)

```
 x=0                  160
 +--------------------+   y=47
 | Hi         [gear]  |   "Hi" hiOld 19; gear = Lucide settings 22 in 44 hit, x=108..152
 |                    |
 |                    |
 | Memory             |   tab: hi 24 pt, row 64 pt high, x=20
 |                    |
 | Tasks      .       |   caption "2" + red 6 pt dot if an approval waits
 |                    |
 | Agents             |
 |                    |
 |                    |
 |                    |
 | 6 kept today       |   caption 13, mutedForeground, y = 926-34-60
 | 4,102 in memory    |   tap = Memory
 +--------------------+
   hairline left border 1 pt
```
- Tabs: text only, `hi` 24/31, selected-or-last-visited ink 1.0, others ink 0.62, no icons, no underline. **Exactly three tabs**: Memory, Tasks, Agents. **One icon**: the gear (Settings). The gear is the only icon in the strip and the only entry to Settings (Settings is not a tab).
- Counts: Tasks shows a caption count when anything waits ("2") and the red dot (unread/waiting rule P10).
- At AX sizes the strip becomes 96% of screen width, tabs `hiOld` min (8.1).

### 6.3 Tabs open one flat page (no NavigationStack, no second-level strip)

Tapping a tab or the gear: the **tab page** (full width 428) slides in from the right over the whole screen (`Motion.smoothOut(Motion.medium)`, 350 ms), covering note and strip. Implementation: an overlay stack in `HiRootView` (`TabPageHost`), not a `NavigationStack`.
- **Back = one step to the note.** Swipe right anywhere on the tab page (>= 64 pt) or tap the top-left `chevron-left` + `Hi` text (44 pt high, x=24, y=47..91) returns directly to the note, strip closed. Tap the page background does nothing.
- Consistent layout for every tab page:
```
 y=47   [<] Hi                                   <- back, action 20
 y=120  Memory                                   <- hero 34 (tab title); AX: heroM
 y=190  content                                  <- column x=24..404
```
- Only one horizontal gesture exists on a tab page (swipe-right to go back); inner content has no horizontal scrollers; sub-pages (agent detail, month detail) use an in-page **replace** (crossfade) with a `chevron-left` + parent name at the same back position; swipe-right goes back one level there only (this is the single place with two levels, Agents > one agent, Memory > one month).
- Tabs remember nothing but scroll position within the session.

### 6.4 Tab: Memory (the single Find destination)

Same big-type language, not a conventional search screen.
```
 [<] Hi
 Memory                                  hero 34
 -----------------------------------------------
 Search or ask                      [x]  composer 22, rule below (1 pt)
 -----------------------------------------------
 (no query)  months index:
 December 2026                    214    hi 24  / count mono 12 right-aligned, 56 pt rows
 November 2026                    389
 October 2026                     301
 ...                                         (list of months with counts from IndexData)
 Pick a date                              action 20 (native date sheet)
```
- **Query results** (live FTS, <= 60): each is a sentence at `hi` 24 pt with the date as a `day` caption above: `Tue 25 Nov`. Tap a result: return to the note at that turn (`window(around:)`), 1.2 s ink underline highlight (no yellow), `Back to now` available. VO announces count.
- **Date range typed** ("last week", "on 12 Nov", "上周"): parsed by `NoteFormat.parseRange` (bilingual input regardless of UI language). Result header caption: `From 24 to 30 Nov.`
- **Month index**: tap a month -> in-page month view listing days with counts (`Tue 25 Nov . 11 things`, `hi` 24); tap a day -> note scrolled to that day marker. This is the "months back" path: Memory > month > day = 3 taps from the note after opening the strip (strip, Memory, month, day = 4 actions including the swipe).
- **`Pick a date`**: native sheet with graphical `DatePicker`, ink tint (`.tint(Color.sh.foreground)`), day dots from `IndexData` day counts; choosing a day returns to the note at that day.
- **Type filter** (Voice, Screenshots, Links, Tasks, Asks, Pinned): not a cycling control. Typed as words in the query (`voice`, `screenshots`, ... recognised by `NoteFormat` filters) and shown as a caption `Showing voice.` + `Clear` word under the field. No chips.
- If the query ends with `?` (or `？`): first result row is the action `Ask Hi instead` (switches to the note page with the question pre-sent as Ask).
- Footer under results: `Not what you meant? Ask Hi.`
- Empty result: `Nothing found for "quote".` + `Ask Hi instead`.

### 6.5 Tab: Tasks

Sentence-style sections, `hi` 24 pt rows with a caption line each. Order: **Waiting for you** (approvals + clarifications), **Running**, **Kept for later** (queued, unpaired, with `Pair now` button-word at the top), **Done** (last 7 days).
- Unpaired: top line `Hi isn't paired yet.` and under it `3 kept for later. Nothing has been sent.` + `Pair now`. After pairing: the same slot shows `Send all`.
- Waiting rows open the real approval block in place (same component as the in-thread/waiting-line block).
- Rows show trust as caption (`Research . Ask each time`).

### 6.6 Tab: Agents

List of agents on the network: name `hi` 24, caption trust sentence + status ("Online", "Last seen 3 h ago"). Tap -> agent page (in-page replace): trust list (7.3), `Recent: allowed 6, denied 1.`, recent runs (5), pairing state; unpaired: `Hi isn't paired yet.` `Pair now`.

### 6.7 Settings (gear)

Sentence-style rows, 56 pt, `you` 22 pt label left, value right in `mutedForeground` (`hi` 19), one hairline between rows. Each toggle shows a text value that cycles on tap (220 ms crossfade). No iOS switches (no capsule container). Each change writes a SETTING ledger event (4.8), so it is reversible via Undo in the thread and visible in the row.

Rows in order: **Language** (English / 简体中文), **Speech language** (Auto . 中文 / 中文 / English), **Live captions** (On / Off), **Cloud answers** (On / Off), **Smart fix** (Off / On; 11.5), **Quiet greeting** (Off / On), **Model** (opens a sub-page: DeepSeek default, existing), **Privacy** (sub-page, existing detail), **Permissions** (opens iOS Settings deep link + status sentences), **Faster entries** (existing), **Recently deleted** (sub-page, existing 7-day), **Backup** (TBD placeholder: `Not set up.`), **About**.
- Language and Speech language are first and second.
- Tapping a Language row value: cycles `English` <-> `简体中文` and applies live (12.1); the row text itself crossfades and a Hi line is written in the new language: `Switched to English.` / `已切换为简体中文。` with `Undo`.

### 6.8 Gesture conflict resolution

| Conflict | Resolution |
|---|---|
| Row swipes | Removed (P7). Delete/Pin/Copy live in tap-reveal and long-press. |
| Vertical scroll vs horizontal pager | Native pager arbitration; begin rule 6.1; prototype gate 13.7 with fallback. |
| Text selection | In-page native selection disabled; `Select text` opens a sheet. Pager never contends with selection handles. |
| Mic hold | Pager `scrollDisabled` while the mic is down / recording; mic has no drag semantics. |
| Keyboard | Opening the strip resigns focus; `scrollDismissesKeyboard(.interactively)` on the thread. |
| System edge gestures | No `NavigationStack`; swipe from the left edge while open simply closes the strip. Control Center (top right) unaffected. |
| Horizontal content | None on the page: no chip scrollers, no carousels, Show & Tell keyframes are a static 3-up. |
| Sheets (date picker, citation, select-text, info) | Standard vertical dismiss; pager disabled while a sheet is presented. |
| Tab pages | One gesture (swipe right = back to note); inner levels back one step. |
| Back after a jump from Memory | `Back to now` word (3.4). |

---

## 7. Recall and Command flows

### 7.1 Recall flows (actions counted from the note)

| Goal | Path | Actions |
|---|---|---|
| Ask a question | Type, `Ask` auto-selected by `?`, Return | 3 (focus, type, send) |
| Find something from 3 months ago | Swipe/tap strip, Memory, type words, tap result | 4 (+ typing) |
| Find by month | Strip, Memory, month, day | 4 |
| Jump to a date | Strip, Memory, `Pick a date`, choose | 4 |
| Re-read an old memory | Tap its turn in the thread or a result | 1-2 |
| Come back | `Back to now` | 1 |
| Ask about a memory | In Memory result list tap a result then type `?`... or `Ask Hi instead` | 2 |

There is exactly one find destination (Memory). The month scrubber, pull-up gate, filter cycle and the "jump sheet" outside Memory are removed. Ask is the primary recall; Memory is the only browser.

### 7.2 Command: pending approvals are never missed

Four layers:
1. **Waiting line** (pinned, non-scrolling): 44 pt line above the composer whenever anything waits: `1 waiting . Review` (low) or `2 waiting . Review` (caption 13 + `action` word). Position y=692..736. Never scrolls. Tap `Review` expands the **real approval block** in place above the composer (same view and same record as in the thread/Tasks): max 45% of screen height, thread dims to 30%, close by `Later` word or swipe down. Resolution happens there with the same words as in the thread; the thread turn rewrites to the outcome (single source: the approval record).
2. **High risk** replaces the line with the **waiting bar** (whitelist 3): full width 52 pt ink fill, paper-coloured text `Research wants to delete 14 files.` (`hi` 24, truncated 1 line) + `Review` (`action`, paper colour). On a cold open it **auto-expands once** (this IS Hi's first sentence; no generic greeting). It cannot be dismissed by scrolling or `Later`; only Allow/Deny resolve it (or the engine timeout).
3. **Strip**: red dot on the strip button; Tasks count; Tasks > Waiting for you.
4. **System**: Live Activity / push for approvals (existing `LiveActivityBridge`, copy localised by `.hi`).
Aging never applies to a pending approval/draft/clarification (2.4). If its turn is not within the last 3 turns, the approval is also **re-inserted at the bottom as the latest turn** (the old position shows `Moved down while waiting.` in `hiOld`).

### 7.3 Trust T0-T3

Lives on the agent page and as a caption in task drafts (`Trust: Ask each time`). UI: four sentences, one per row (56 pt, `hi` 24): selected row ink 1.0 with a `check` 18 pt at the right; others ink 0.55:
- T0 `Ask me every time.` (default)
- T1 `Read freely. Ask before writing.`
- T2 `Do routine things. Ask for risky ones.`
- T3 `Do anything, and tell me after.`
Rules: raising a level (T0->T1 etc.) requires **hold** (`Hold to confirm`, same hairline fill as the approval word, 600 ms); T3 additionally shows `Research will act without asking. High-risk actions still ask.` Lowering is instant (one tap). Caption below: `Recent: allowed 6, denied 1.`
**Reconciliation required before copy is locked** (13.5, WP3): map the labels to the real `CommandHub` trust enum (names/rawValues); the strings are keyed by index 0-3 so renaming does not change copy. T3 high-risk behaviour: the engine's high-risk rule must still prompt; if the engine currently allows T3 to skip high-risk prompts, the engine is changed in WP3, not the copy.

### 7.4 Unpaired honesty

Before pairing, `CommandHub` uses `UnpairedANetClient`; tasks are QUEUED; the UI strings are in 4.7. The Tasks tab, the thread and the greeting all use the same copy. `Pair now` opens the existing pairing flow (sheet). After pairing, `Send all` is offered; nothing is sent automatically.

---

## 8. Motion catalogue

All animations use `Motion` tokens; every one has a Reduce Motion fallback (`UIAccessibility.isReduceMotionEnabled` / `@Environment(\.accessibilityReduceMotion)`): opacity only, <= 150 ms (`Motion.fast`), no translation/blur/scale. **Only newly arriving items animate; scrolled history never replays reveals** (hard performance rule).

| # | Name | What | Duration / curve (token) | Reduce Motion |
|---|---|---|---|---|
| M1 | **Word reveal** | Hi's new turn appears word by word: per word opacity 0->1, 4 pt upward travel; optional 3 pt blur only for turns <= 40 words. Implemented as **one `Text` with a custom `TextRenderer`** (`WordRevealRenderer`, `Animatable` progress 0...1 drawing `Text.Layout` runs). **One view per word is forbidden.** | Word 220 ms `Motion.smoothOut(0.22)`; stagger `Motion.stagger` (40 ms); **total cap 900 ms** (stagger compresses for long text); tap the turn to skip to end; streamed text reveals per arriving chunk | Whole turn crossfade 150 ms |
| M2 | **Send lift** | Your text lifts into the thread | 380 ms `Motion.lift` (spring 0.38/0.86, new token) ; composer clears 160 ms `Motion.smoothOut`; Hi ack +120 ms | Crossfade 150 ms |
| M3 | **Capture landing** | Thumb/voice/link settles: scale 0.96->1, blur 6->0, opacity 0->1; waveform underline draws L->R 420 ms | 350 ms `Motion.smoothOut(Motion.medium)`; Hi ack +120 ms | Opacity 150 ms |
| M4 | **Age shift** | When a substantive turn arrives, the previous hero steps down (34 -> 24) and its ink drops. The Text is keyed `.id(tier)` with `.transition(.opacity)`; row height changes under `Motion.smooth`; **no `scaleEffect` + font-swap trick**. If the on-device prototype shows a visible jump, fallback: instant swap hidden under the incoming turn's blurFade. | 280 ms `Motion.smooth` | Instant swap |
| M5 | **Listening bloom** | Enter listening: thread dims to 20%, mic 52 -> 76 pt, live zone opens, red `PulseDot` 1.6 s loop | 280 ms `Motion.smoothOut`; mic `Motion.snappy` | Dim 150 ms, dot static |
| M6 | **Live word settle** | Words crossfade tone tail -> firm -> committed; text never shrinks or reflows backwards | 140 ms linear per tone change, throttled 8 Hz | No tone crossfade (snap) |
| M7 | **Strip peel** | Note page follows the finger 1:1 to 160 pt, dims to 0.40; text parallax: none (removed, expensive) | Interactive; release `Motion.smooth` with velocity hand-off | 160 ms slide, no spring |
| M8 | **Tab page push / back** | Page slides from right (350 ms); back = reverse, interactive on swipe | `Motion.smoothOut(Motion.medium)` | 150 ms crossfade |
| M9 | **Waiting line arrival** | Rises 8 pt + fade; red dot pops 0.6->1 | 250 ms `Motion.smoothOut(Motion.base)`; dot `Motion.bouncy` | Opacity 150 ms |
| M10 | **Hold to allow / confirm** | Hairline under the word fills L->R while held; early release retracts | 600 ms linear (an input state, not decoration); retract 150 ms; haptics below | Same fill |
| M11 | **Approval resolve** | Actions fade, sentence rewrites: out blur-fade 160 ms, in M1 compressed 220 ms | 160 + 220 ms | Crossfade 150 ms |
| M12 | **Intent line** | Appears/disappears with typing | 150 ms `Motion.blurFade(dy: 4)` | Opacity 100 ms |
| M13 | **Attach menu** | Rows rise 12 pt and fade, stagger 40 ms; `+` morphs to `x` | 250 ms `Motion.smoothOut`; `popIn` | Opacity 150 ms |
| M14 | **Language switch** | Visible strings crossfade in place (no relayout animation) | 250 ms `Motion.smoothOut(Motion.base)` | Instant |
| M15 | **Back to now / text actions** | Fade in 150 ms; scroll to latest `Motion.smooth` | `Motion.fast`, `Motion.smooth` | Instant scroll |
| M16 | **Strip button dot** | Pops in | 180 ms `Motion.bouncy` | Opacity |

New token in WP0: `Motion.lift = Animation.spring(response: 0.38, dampingFraction: 0.86)`.

Haptics: `.soft` impact (send, settle, capture landing), `.light` impact (strip arming), rigid ticks every 0.2 s during hold-to-allow with a `.success` notification at completion, `.warning` notification on error shake only (existing `ShakeEffect`), no haptic on cancel or on scroll.

---

## 9. Accessibility

### 9.1 Dynamic Type

- Every role uses `relativeTo` (2.2) and `.dynamicTypeSize(...cap)`. `display` and `hero` cap at `.accessibility1` (largeTitle = 44 pt at AX1). `heroM/heroS/hi/hiOld/you/youOld/composer/action/digest` cap at `.accessibility3`. `caption/cite/day/mono/live` cap at `.accessibility2`.
- **Ordering clamp**: at every size, `hero >= hi x 1.12 >= you`; the clamp is implemented in `ConversationTypography.size(for:category)`.
- **At AX sizes (>= `.accessibility1`)**: margins 20 pt; **aging flattened** (every turn at `hi` size, ink-only age differences) so 3x text does not make shrinking illegible; hero keeps its role; long words use `.minimumScaleFactor(0.85)`; hyphenation off; Chinese unaffected.
- **At AX >= accessibility2**: composer zone restacks via `ViewThatFits`: field row above, mic 64 pt below (full-width row), plus in the same row as the mic; intent line becomes a vertical 3-row radio list; attach rows 64 pt; strip button 52 pt hit; strip becomes 96% width and tab text drops to `hiOld`; listening-mode `Discard`/`Done` stack vertically.
- **AX5 check list** (test strings): "Anthropomorphization-resistant", "KV Cache 命中率提升了 37%", "https://example.com/very/long/url". No clipped text; all actions reachable by scrolling; hero never exceeds the screen height (clamp at 5 lines with `More`).

### 9.2 VoiceOver

- **Initial focus**: the hero (latest substantive Hi turn). Reading order via `accessibilitySortPriority`: waiting line (1000 when present), hero (900), composer field (800), mic (790), plus (780), strip button (700), then older turns bottom to top. Rotor: `Turns`, `Days`, `Waiting`.
- **Each turn is one element**: label = speaker + text + attachment summary ("Hi: Kept your voice note, forty-two seconds."). Children (Play, thumbs, citations, actions) are reachable by swiping into the turn. Day marker = heading trait.
- **Custom actions** on turns: Copy, Pin, Share, Delete, Info, Select text. On the page: `Show menu` (opens strip), `Back to now`. On the waiting line: `Review waiting`.
- **Hold-to-allow alternative**: the word exposes the `.allowDirectInteraction`-free default action "Allow" that presents a confirm alert "Allow Research to delete 14 files? Allow / Cancel" (so no hold is required). Trust raising uses the same alert.
- **Live transcript**: announcement with `UIAccessibility.post(.announcement)` only at confirmed-phrase boundaries (final results), debounced 2 s; never volatile text. First focusable element in listening mode is `Stop recording`.
- **Intent line**: `accessibilityElement(children: .contain)`, traits `.isButton` with selected state, label "Send as, Keep, selected".
- Reduce Motion, Reduce Transparency (masks solid), Bold Text (weights step), Increase Contrast (ink floors 0.66, tail tone 0.55, hairlines `border` HC variant already in token), Prefer Cross-Fade Transitions respected. Voice Control: names "Show menu", "Microphone", "Plus", "Back to now", "Review".
- Switch Control: all gestures have buttons (strip button, back chevron, Done/Discard words, hold alternative).

### 9.3 Contrast

Ink 1.0 / 0.72 on paper >= 7:1; ink 0.62 (`you` 22 pt) >= 4.6:1 equivalent; ink 0.52 (`hiOld`, 19 pt = 25 px, "large text") >= 3.9:1; ink 0.46 (`youOld`, 18 pt) >= 3.3:1 (large text threshold 3:1); `mutedForeground` caption/day/mono 4.7:1 (light) and 6.9:1 (dark). All roles < 18 pt use `mutedForeground` or ink >= 0.72. An automated contrast check script (WP1) computes each role against paper in light and dark.

---

## 10. Language

### 10.1 Rule

- **UI language defaults to English on first launch, regardless of the system language.** The only supported values: `en` (default) and `zh-Hans`. Never auto-detect the UI language.
- Region formatting (date/number/12-24 h) still follows the system region (`AppLanguage.locale` uses `autoupdatingCurrent` for region and calendar).

### 10.2 Where the switch lives and how it applies

- **Settings (strip gear) > Language**, first row: `English` <-> `简体中文`, plus the first-run `中文` word (3.3). Each option is written in its own language and never translated.
- **Live, no restart**: `LanguageModel.shared.set(_:)` stores to the App Group (`UserDefaults(suiteName: "group.chat.anet.hi")["ui.language"]`), resets the language bundle cache, posts `.appLanguageChanged`. The page does not rebuild (`.id(language)` is forbidden: it would drop recording UI and scroll state). Views read `LanguageModel.current` via `@Observable`, `Text("literal")` follows `\.locale`, and `String`-returning copy is recomputed.
- Persistent turns store **semantic payloads**, and acknowledgements and Hi lines are rendered at view time from the entry kind (so they switch language). Text baked at write time (title annotations by `Titler`, annotation notes, SETTING event bodies) stays in the language of that moment; this is accepted and documented in Settings > About ("Past notes keep the language they were written in").

### 10.3 Mechanism (from 03-speech-and-language.md, section B, chosen: self-managed bundle lookup + SwiftUI environment locale; **never write `AppleLanguages`**)

Code-level notes (files in `Packages/HiKit/Sources/HiCore/`, created by WP0):

1. `AppLanguage.swift`: `enum AppLanguage { case en, zhHans }` with `lproj`, `locale` (language from the selection, region/calendar from system), `displayName`; `LanguageStore.current` (App Group, default `.en`); `@MainActor @Observable LanguageModel` with `set(_:)`, which calls `Bundle.resetLanguageCache()` and posts `.appLanguageChanged`; `Bundle.hi` returns the `.lproj` sub-bundle for the selected language (cached under an `OSAllocatedUnfairLock`, falls back to `self`); `Locale.hi`.
2. Call sites: `String(localized: "...", table:, bundle: .main.hi, locale: .hi, comment:)`. HiDesign `hiL` becomes `String(localized: key, table: "HiDesign", bundle: Bundle.module.hi, locale: .hi)`. The five helper functions (`nL`, `nF`, `cL`, `L`/`LF`, `hiL`) are rerouted **once, in WP0**, so every WP gets language for free. Direct `String(localized:)` calls inside a WP's own files are converted by that WP.
3. SwiftUI: `ANetHiApp` root and each extension root `.environment(\.locale, lang.current.locale)` and `.environment(lang)`. Package views use `Text("...", bundle: .module)` plus the environment locale (E4 verifies) or `Text(verbatim: hiL("..."))`.
4. Replace the three `Locale.current.language` reads that decide zh typography: `HiTextRole.isChinese`, `HiDayBreak.zh` (deleted with v2), `NoteFormat.zh()` -> `LanguageStore.current == .zhHans`. New `ConversationTypography` reads `LanguageModel.current` from the start.
5. Dates/numbers: `.formatted(.dateTime...)` always with `.locale(.hi)`; no `Locale.current` in new code (lint in WP0's script).
6. Input-side Chinese triggers (`OnboardingCommands`, `NoteFormat.looksLikeCommand`, `parseRange`) stay bilingual always; they are not UI language.
7. `String Catalogs`: `sourceLanguage en`; every new key has `en` and `zh-Hans`; new tables per WP (13.2) so merges never touch the same JSON.
8. Debug: `-HiLang en|zh-Hans` sets the store before first render (screenshots without changing the simulator language).

### 10.4 Surfaces

| Surface | Follows in-app choice? | How |
|---|---|---|
| App SwiftUI text | Yes | environment locale + `.hi` strings |
| Hi-written lines, errors, titles at render | Yes | view-time from kinds |
| Widgets (`Extensions/Widgets`) | Yes | read App Group value; root `.environment(\.locale, .hi)`; `WidgetCenter.shared.reloadAllTimelines()` on `.appLanguageChanged` |
| Control Center controls | Partly | build labels with `String(localized:bundle:.main.hi)`; `ControlCenter.shared.reloadControls(ofKind:)` on change |
| Live Activities | Yes (next update) | `ContentState` strings built with `.hi` in the app; `reconcile()` on change |
| Share extension | Yes | same App Group; `.environment(\.locale)` |
| App Intents runtime dialogs/snippets | Yes | `.hi` |
| App Intents metadata (title/description) and App Shortcuts phrases | **No (system)** | platform limit; zh-Hans entries still provided |
| Permission prompts (`InfoPlist.xcstrings`) | **No (system)** | provide en + zh-Hans; for per-app system language the owner sets iOS Settings > ANet Hi > Language; a one-line pointer is shown under Language after switching to 简体中文 (`lang.sys.note`) |
| Local notifications | Yes | built at schedule time with `.hi`; categories re-registered on `.appLanguageChanged` |
| Memory text, search | n/a | user content unchanged |

### 10.5 Speech language independent of UI language

- New `SpeechLanguage` (HiCore, WP0): `zhCN`, `enUS`; stored in the App Group (`speech.language`) with an additional `speech.language.mode` = `auto | manual`.
- **Default derived from the SYSTEM languages/keyboards**, computed once at first launch **before onboarding** by `SpeechLanguage.inferInitial()`: any of `UITextInputMode.activeInputModes[].primaryLanguage`, `Locale.Language.systemLanguages`, `Locale.preferredLanguages` starting with `zh` -> `zhCN`, else `enUS`. Persisted (stable preference). Because we never write `AppleLanguages`, `preferredLanguages` stays the real system value.
- **One-tap toggle**: the `中  EN` chip during recording (5.3). It switches the analyzer for the current recording and sets `speech.language` (mode becomes `manual`). Settings > Speech language cycles `Auto` (resolves to the stored inferred value, shown as `Auto . 中文`) -> `中文` -> `English`.
- `Transcriber.transcribe(url:)` uses `SpeechLanguage.current` (replaces the `Locale.preferredLanguages.first` read at `VoiceRecorder.swift:293-300`), then `SpeechTranscriber.supportedLocale(equivalentTo:)` as today. Show & Tell narration uses the same.
- A language asset that is not installed (`AssetInventory.status(forModules:)`) disables the chip option with a caption `Downloading...` (progress); never download mid-recording.

---

## 11. Transcription

### 11.1 Architecture (replaces `AVAudioRecorder` with one engine tap)

Source of truth: 03 section A. One `AVAudioEngine` input tap (4096 frames) with three exits in the audio thread: (1) level (RMS 0...1), (2) convert -> `AVAudioFile.write` (AAC-in-CAF 16 kHz mono, same as today so `recoverOrphans` works), (3) convert to `SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:considering:)` -> `AsyncStream<AnalyzerInput>.Continuation.yield`. `AVAudioSession` stays `.playAndRecord / .spokenAudio`; no voice processing.
- **Saving comes first**: the file is always written. Live transcript is only a view. If the analyzer fails, recording continues and the stop path falls back to the existing whole-file `Transcriber`.
- Types (WP2): `TapPipeline` (audio thread, `@unchecked Sendable`, two `AVAudioConverter`s, sink under `OSAllocatedUnfairLock`), `LiveSpeech` (`@MainActor`, `prepare`, `begin`, `switchLocale`, `end`), `StableText` (3-tone state), `Lexicon`. Code sketches are in 03 A.3 and A.4 and are the reference; they must be adapted with: `continuation.finish()` when the sink is cleared; route-change rebuild of converters on `AVAudioEngineConfigurationChange`; 60 min segmentation via `segmentLimit` (new analyzer + file per segment).
- **Warm-up on mic touch-down**: `LiveSpeech.prepare(locale:inputFormat:)` is called at touch-down (before the 280 ms hold decision) so the first words are faster.
- Duration = `file.length / file.processingFormat.sampleRate`.
- Stop sequence: `removeTap`, `engine.stop()`, `LiveSpeech.end(finalize: true)` (usually < 1 s), `file = nil`, then the existing `vault.importFile`.
- Low Power Mode or Settings > Live captions Off: file only; whole-file transcription after stop (existing path).

### 11.2 Live rendering (volatile/final)

`SpeechTranscriber(locale:, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange, .transcriptionConfidence])`. State machine `committed += final.text`, `volatile = latest volatile` (volatile replaces previous volatile). UI = `StableText` (03 A.4): `committed` ink 1.0, `firm` (prefix unchanged over two updates) ink 0.6, `tail` ink 0.35; **never shrinks** (ignore a volatile that is a strict prefix of the shown one); UI coalesced to 8 Hz; no per-character animation; a final arriving crossfades `tail->committed` (M6). Single `AttributedString` in one `Text` (no per-word views). Live text is anchored to the bottom and only grows upward.

### 11.3 Contextual vocabulary from memory

`Lexicon.terms(from: docs, pinned:, limit: 100)` (03 A.6): Latin runs (<= 4 words) from the last ~500 memories (title, contentText, userText), scored by document frequency x recency (60-day half-life), >= 0.9 threshold, plus owner-pinned terms. Recomputed at app start and after every 20 new memories, cached in memory; read synchronously at record start. Passed via `AnalysisContext.contextualStrings[.general]` (`setContext`, may be refreshed mid-recording). The list never leaves the device. Starting limits: <= 100 terms, <= 30 chars each; experiment E1 sets the real cap and checks the latency cost (< 100 ms).

### 11.4 Mixed Chinese/English

There is no language-ID API. One transcriber with the selected language (default `zh-CN` for this owner) + vocabulary biasing + local fuzzy correction (11.5). `中 / EN` chip = swap the analyzer over the same audio (`switchLocale`: prepare the new one first, then finalise the old; committed text carries over; no gap). Two-transcriber merge is not built (experiment E3 only).

### 11.5 Post-correction (optional, default conservative)

Layers after the final text, each preserving the original (`transcriptRaw`) with a caption `Fixed 2 terms.` + `Undo`:
1. Vocabulary biasing at recognition time (11.3).
2. **Local fuzzy fix** (always on, no network): for each Latin run in a CJK context with `transcriptionConfidence < 0.6` (read per run) or not a dictionary word (`UITextChecker`), replace with the nearest vocabulary term where normalised edit distance <= max(1, floor(len x 0.25)) (`KVcash` -> `KV Cache`, `egent` -> `Agent`).
3. **LLM proper-noun fix** (Settings > Smart fix, **default Off**; DeepSeek; only when online, not in Low Power Mode, text >= 30 chars, still-suspect spans >= 1, no existing `userText`): send only each suspect span +/- 20 chars of context, redacted by the existing `PrivacyEngine`, plus <= 20 nearby vocabulary terms; reply is JSON `{"fixes":[{"from","to"}]}` (max 8); apply only if `from` occurs verbatim, `|to| <= 2|from|+4`, `to` has no redaction placeholder; silent give-up on failure. System prompt in 03 A.8.

### 11.6 Live Activity transcript line

Feed `committed + firm` into `LiveActivityBridge.updateTranscript(_:)` (existing `lastLine` 60 chars, 2 s coalescing; <= 0.5 Hz). Strings in the Activity are built with `.hi`. Backgrounding: if the analyzer stops producing results in the background (E3), mark `liveFailed`, keep recording, transcribe the file on stop; foreground UI reads `LiveSpeech.fullText`.

### 11.7 After stop

If live had no error and finals cover everything: use the live final text directly (saves a file transcription); otherwise run the whole-file `Transcriber` with the same `AnalysisContext`. `Retranscribe` on long-press menu always runs the file path.

---

## 12. Copy deck

### 12.1 Voice guide (Hi's voice)

- Warm, brief, confident, present tense. Statements over questions. Never cute, never apologetic filler, no emoji, no exclamation marks, no "securely", no "Oops".
- Hi names who saw what ("Sent to DeepSeek with 2 details hidden"), says what is saved before what failed, offers one action.
- A hero is <= 9 words and <= 60 characters (en) / <= 28 characters (zh). Greetings never repeat the previous one; question-form greetings only when the last 3 greetings were statements.
- Text actions are single words or two: `Allow`, `Not now`, `Undo`, `Send all`. Sentence case everywhere, no ellipsis in actions.
- zh: natural, no translationese; 你 not 您; full-width punctuation; no space between Chinese and Chinese; Latin terms kept as is.

### 12.2 Strings (key, English, zh-Hans). `%d` count, `%@` text. Lint: keys prefixed `hero.` obey 2.3 step 1.

**First run and greetings** (table `V3Thread`)

| Key | English | zh-Hans |
|---|---|---|
| hero.first | Hi. I keep what you tell me. | 你好。你说的，我都替你记着。 |
| first.sub | Everything stays on this phone. | 一切只保存在这部手机上。 |
| first.zh | 中文 | English |
| first.after | Got it. Say anything else, or leave it here. | 记下了。还有的话继续说，没有就放在这儿。 |
| hero.morning | Good morning. | 早上好。 |
| hero.morning2 | Morning. What's first? | 早。先做什么？ |
| hero.afternoon | Afternoon. | 下午好。 |
| hero.afternoon2 | What's on your mind? | 在想什么？ |
| hero.evening | Evening. | 晚上好。 |
| hero.evening2 | How did today go? | 今天怎么样？ |
| hero.late | Still up. | 还没睡。 |
| hero.late2 | Put it down here. I'll keep it. | 放在这儿，我替你留着。 |
| hero.count | You've kept %d things today. | 今天你已记下 %d 件事。 |
| hero.back | %d things came back while you were away. | 你不在时，有 %d 件事有了结果。 |
| hero.waiting.low | One thing needs a yes from you. | 有一件事需要你点头。 |
| hero.waiting.high | %@ needs your decision. | %@ 需要你来决定。 |
| hero.queued | %d tasks are kept for later. | %d 项任务先留着，稍后再发。 |
| hero.empty | Nothing here yet. | 这里还什么都没有。 |
| offline.note | No connection. I'm still keeping everything. | 没有网络。我仍在为你记录。 |
| tip.tap | Tap anything I show to copy or delete it. | 点按我显示的任何内容，就能复制或删除。 |

(`hero.morning2`... question variants are used at most once per 4 greetings by `GreetingPolicy`.)

**Acknowledgements and kept**

| Key | English | zh-Hans |
|---|---|---|
| kept.text | Kept. | 记下了。 |
| kept.voice | Kept your voice note. %@ | 语音已记下。%@ |
| kept.voice.undo | Kept your voice note. | 语音已记下。 |
| kept.title | Titled it "%@". | 我把它命名为“%@”。 |
| kept.shot | Kept the screenshot. | 截图已记下。 |
| kept.shots | Kept %d screenshots. %d were duplicates. | 已记下 %d 张截图，其中 %d 张重复。 |
| shot.says | It says "%@". | 上面写着“%@”。 |
| kept.photo | Kept the photo. | 照片已记下。 |
| kept.link | Saved the link from %@. | 已保存来自 %@ 的链接。 |
| kept.paste | Kept what you pasted. %d characters. | 已记下你粘贴的内容，共 %d 个字符。 |
| tell.done | Watched %@ and listened. Here's what I caught. | 看了 %@ 并听了讲解。我捕捉到这些。 |
| tell.transcript | Transcript | 文字稿 |
| voice.play | Play | 播放 |
| voice.pause | Pause | 暂停 |
| voice.writing | Writing it up... | 正在整理成文字…… |
| voice.fail | I couldn't read this one. | 这段我没能识别出来。 |
| voice.retry | Try again | 重试 |
| voice.fixed | Fixed %d terms. | 已修正 %d 个术语。 |
| delete.done | Deleted. | 已删除。 |
| nothing.paste | Nothing to paste. | 没有可粘贴的内容。 |
| more | More | 展开 |
| collapse | Collapse | 收起 |
| action.undo | Undo | 撤销 |

**Ask**

| Key | English | zh-Hans |
|---|---|---|
| ask.scope | From %@ to %@. | 范围：%@ 至 %@。 |
| ask.privacy | Used %d memories. Sent to DeepSeek with %d details hidden. | 用了 %d 条记忆。已发送给 DeepSeek，其中 %d 项细节已隐藏。 |
| ask.privacy.local | Used %d memories. Answered on this phone. | 用了 %d 条记忆。在本机完成回答。 |
| ask.hidden | Hidden: %@. | 已隐藏：%@。 |
| ask.sent | What was sent | 发出去的内容 |
| ask.more | More from these memories | 查看这些记忆 |
| ask.offline | No connection. Your question is saved. | 没有网络。问题已保存。 |
| ask.cloudoff | Ask uses the cloud. Turn that on? | 提问需要用到云端。要打开吗？ |
| ask.err | Couldn't reach DeepSeek. Your question is saved; I'll answer when I'm back. | 连不上 DeepSeek。问题已保存，恢复后我会回答。 |
| ask.none | I couldn't find that in your memory. | 在你的记忆里没找到这个。 |
| ask.searched | Searched %d memories. | 搜索了 %d 条记忆。 |
| ask.nomem | Ask without memory | 不参考记忆直接问 |
| ask.back | Back online. Here's your answer. | 网络恢复了。这是答案。 |
| ask.show | Show in thread | 在对话中查看 |
| action.retry | Try now | 现在重试 |
| action.turnon | Turn on | 打开 |

**Tasks, approvals, trust**

| Key | English | zh-Hans |
|---|---|---|
| task.draft | I can hand this to %@. Send it? | 我可以把这件事交给 %@。要发出吗？ |
| task.send | Send | 发出 |
| task.edit | Edit | 修改 |
| task.queued | Kept for later. Nothing has been sent. | 先留着。还没有发出任何东西。 |
| task.queued.sub | Nothing has been sent. | 还没有发出任何东西。 |
| task.queued.cap | Agent: %@. It goes out once Hi is paired. | 代理：%@。配对完成后才会发出。 |
| task.paired | Hi is paired. Send the %d kept tasks? | 已完成配对。要发出这 %d 项任务吗？ |
| task.sendall | Send all | 全部发出 |
| task.sending | Sending... | 正在发出…… |
| task.progress | Working on it. Step %d of %d: %@. | 进行中。第 %d 步，共 %d 步：%@。 |
| task.done | Done: %@. | 完成：%@。 |
| task.failed | %@ couldn't finish: %@. | %@ 没能完成：%@。 |
| task.open | Open result | 查看结果 |
| task.steps | Steps | 步骤 |
| task.caption | Agent: %@. Trust: %@. | 代理：%@。信任：%@。 |
| appr.low | %@ wants to %@. | %@ 想要%@。 |
| appr.allow | Allow | 允许 |
| appr.deny | Not now | 暂不 |
| appr.deny.high | Deny | 拒绝 |
| appr.high | %@ wants to delete %d files in %@. | %@ 想删除 %@ 中的 %d 个文件。 |
| appr.irrev | This can't be undone. | 此操作无法撤销。 |
| appr.what | What: %@ | 内容：%@ |
| appr.where | Where: %@ | 位置：%@ |
| appr.undo | Undo: %@ | 撤销：%@ |
| appr.hold | Hold to allow | 按住以允许 |
| appr.hold.confirm | Hold to confirm | 按住以确认 |
| appr.timeout | That approval timed out. %@ stopped. | 该审批已超时。%@ 已停止。 |
| appr.allowed | Allowed once. | 已允许一次。 |
| appr.denied | Not allowed. | 未允许。 |
| appr.moved | Moved down while waiting. | 等待期间已移到下方。 |
| appr.alert | Allow %@ to %@? | 允许 %@ %@吗？ |
| wait.line | %d waiting | 等你处理 %d 项 |
| wait.review | Review | 查看 |
| wait.later | Later | 稍后 |
| wait.bar | %@ wants to %@. | %@ 想要%@。 |
| trust.t0 | Ask me every time. | 每次都问我。 |
| trust.t1 | Read freely. Ask before writing. | 读取不用问，写入前先问。 |
| trust.t2 | Do routine things. Ask for risky ones. | 日常操作自行处理，有风险的先问。 |
| trust.t3 | Do anything, and tell me after. | 任何事都可以做，事后告诉我。 |
| trust.t3.warn | %@ will act without asking. High-risk actions still ask. | %@ 将不再询问就执行操作。高风险操作仍会先问你。 |
| trust.recent | Recent: allowed %d, denied %d. | 最近：允许 %d 次，拒绝 %d 次。 |
| pair.not | Hi isn't paired yet. | Hi 还没有配对。 |
| pair.now | Pair now | 现在配对 |

**Permissions, settings lines, errors** (table `V3Thread`)

| Key | English | zh-Hans |
|---|---|---|
| perm.mic | To hear you, I need the microphone. | 要听到你说话，我需要使用麦克风。 |
| perm.mic.sub | Audio stays on this phone. | 音频只保存在这部手机上。 |
| perm.notif | To tell you when something needs a yes, I need notifications. | 有事需要你点头时，我需要通知权限来告诉你。 |
| perm.shots | To keep screenshots for you, I need to see new ones. | 要替你保存截图，我需要能看到新截图。 |
| perm.speech | To write what you say, I need speech recognition. | 要把你说的话写下来，我需要语音识别。 |
| perm.allow | Allow | 允许 |
| perm.not | Not now | 暂不 |
| perm.denied | No problem. I'll ask again when you try voice. | 没关系。下次你用语音时我再问。 |
| perm.on | Microphone is on. | 麦克风已开启。 |
| perm.mic.denied | I can't hear you. Allow the microphone in Settings. | 我听不到你。请在“设置”里允许麦克风。 |
| perm.open | Open Settings | 打开设置 |
| set.done | %@ is %@. | %@%@。 |
| set.cloud.off | Cloud answers are off. | 云端回答已关闭。 |
| set.cloud.on | Cloud answers are on. | 云端回答已开启。 |
| lang.switched.en | Switched to English. | Switched to English. |
| lang.switched.zh | 已切换为简体中文。 | 已切换为简体中文。 |
| err.save | I couldn't save that. Your text is still here. | 没能保存。你的文字还在这里。 |
| err.again | Try again | 重试 |
| err.dismiss | Dismiss | 忽略 |
| day.today | Today | 今天 |
| day.yesterday | Yesterday | 昨天 |
| week.digest | Week of %@. %@. | %@ 这一周：%@。 |
| range.from | From %@ to %@. | 范围：%@ 至 %@。 |

**Composer and capture** (table `V3Composer`)

| Key | English | zh-Hans |
|---|---|---|
| composer.ph | Say or write anything | 说点什么，或写下来 |
| composer.hint1 | Ask about last week | 问问上周的事 |
| composer.hint2 | Paste a link | 贴一个链接 |
| composer.hint3 | Tell me what to do | 告诉我要做什么 |
| intent.keep | Keep | 记下 |
| intent.ask | Ask | 提问 |
| intent.hand | Hand over | 交给代理 |
| intent.label | Send as | 发送方式 |
| listen | Listening. | 在听。 |
| listen.fail | Recording. I'll write it up when you stop. | 正在录音。停下后我来整理成文字。 |
| listen.done | Done | 完成 |
| listen.discard | Discard | 丢弃 |
| listen.chip | 中  EN | 中  EN |
| listen.dl | Downloading... | 正在下载…… |
| attach.photo | Photo | 照片 |
| attach.shot | Screenshot | 截图 |
| attach.tell | Show & Tell | 边演示边讲 |
| attach.camera | Camera | 相机 |
| attach.paste | Paste | 粘贴 |
| attach.link | Link | 链接 |
| slash.hint | Commands | 命令 |

**Strip, tabs, settings** (table `V3Strip`)

| Key | English | zh-Hans |
|---|---|---|
| strip.hi | Hi | Hi |
| tab.memory | Memory | 记忆 |
| tab.tasks | Tasks | 任务 |
| tab.agents | Agents | 代理 |
| tab.settings | Settings | 设置 |
| strip.footer | %d kept today | 今天记下 %d 条 |
| strip.footer2 | %d in memory | 共 %d 条记忆 |
| back.hi | Hi | Hi |
| back.now | Back to now | 回到现在 |
| strip.show | Show menu | 打开菜单 |
| memory.search | Search or ask | 搜索，或直接问 |
| memory.pick | Pick a date | 选一个日期 |
| memory.askinstead | Ask Hi instead | 改为问 Hi |
| memory.notmeant | Not what you meant? Ask Hi. | 不是你想找的？问问 Hi。 |
| memory.none | Nothing found for "%@". | 没有找到“%@”。 |
| memory.showing | Showing %@. | 正在显示：%@。 |
| memory.clear | Clear | 清除 |
| memory.things | %d things | %d 件事 |
| tasks.waiting | Waiting for you | 等你处理 |
| tasks.running | Running | 进行中 |
| tasks.kept | Kept for later | 先留着 |
| tasks.done | Done | 已完成 |
| tasks.unpaired | %d kept for later. Nothing has been sent. | 有 %d 项先留着，还没有发出任何东西。 |
| agents.online | Online | 在线 |
| agents.seen | Last seen %@ | 上次在线 %@ |
| agents.runs | Recent runs | 最近运行 |
| set.language | Language | 语言 |
| set.speech | Speech language | 语音识别语言 |
| set.speech.auto | Auto . %@ | 自动 · %@ |
| set.live | Live captions | 实时字幕 |
| set.cloud | Cloud answers | 云端回答 |
| set.smart | Smart fix | 智能纠错 |
| set.quiet | Quiet greeting | 安静的问候 |
| set.model | Model | 模型 |
| set.privacy | Privacy | 隐私 |
| set.perm | Permissions | 权限 |
| set.faster | Faster entries | 快捷入口 |
| set.deleted | Recently deleted | 最近删除 |
| set.backup | Backup | 备份 |
| set.backup.none | Not set up. | 尚未设置。 |
| set.about | About | 关于 |
| set.about.note | Past notes keep the language they were written in. | 以前的笔记保留它们写下时的语言。 |
| val.on | On | 开 |
| val.off | Off | 关 |
| val.auto | Auto | 自动 |
| lang.en | English | English |
| lang.zh | 简体中文 | 简体中文 |
| speech.zh | 中文 | 中文 |
| speech.en | English | English |
| lang.sys.note | System permission prompts follow iOS Settings > ANet Hi > Language. | 系统权限弹窗的语言请在 iOS 设置 > ANet Hi > 语言 中设置。 |

**Menus and accessibility**

| Key | English | zh-Hans |
|---|---|---|
| menu.copy | Copy | 拷贝 |
| menu.select | Select text | 选择文字 |
| menu.pin | Pin | 置顶 |
| menu.unpin | Unpin | 取消置顶 |
| menu.share | Share | 分享 |
| menu.info | Info | 信息 |
| menu.delete | Delete | 删除 |
| menu.allowalways | Allow always | 始终允许 |
| menu.retranscribe | Retranscribe | 重新识别 |
| a11y.hi | Hi: %@ | Hi：%@ |
| a11y.you | You: %@ | 你：%@ |
| a11y.voice | Voice note, %@, play | 语音，%@，播放 |
| a11y.stop | Stop recording | 停止录音 |
| a11y.mic | Microphone | 麦克风 |
| a11y.plus | Add | 添加 |
| a11y.sendas | Send as %@ | 发送方式：%@ |
| a11y.sendas.sel | Send as, %@, selected | 发送方式，%@，已选 |
| a11y.waiting | %d waiting. Review | 等你处理 %d 项。查看 |

---

## 13. Implementation plan

### 13.1 Work packages, worktrees and order

Four stages: **WP0 (contract, on main, one engineer, first)** then **WP1, WP2, WP3 in parallel in separate git worktrees**, then a **cleanup/integration** step. Worktrees: `git worktree add ../anet-ios-wp1 -b ux-v3/wp1-thread main` (same for wp2, wp3) created **after** WP0 is merged.

| WP | Name | Branch |
|---|---|---|
| WP0 | Contract and plumbing (do first, ~2 days) | `ux-v3/wp0-contract` -> main |
| WP1 | Page and thread (conversation rendering, aging, hero, waiting line/approvals, history/digests) | `ux-v3/wp1-thread` |
| WP2 | Composer, capture, speech (composer, mic, listening mode, attach, live transcription engine, lexicon) | `ux-v3/wp2-capture` |
| WP3 | Strip, tabs, settings, language surfaces, extensions (pager, strip, Memory/Tasks/Agents/Settings, extensions, intents) | `ux-v3/wp3-strip` |

### 13.2 File ownership (disjoint; "stub" = created by WP0, body owned by the WP)

**WP0 (contract, merged to main before branching) owns and creates:**
- `Packages/HiDesign/Sources/HiDesign/Conversation/Core/` : `ConversationTokens.swift` (spacing, ink tiers, `inkMax`), `ConversationTypography.swift` (roles 2.2, ordering clamp, hero length rule `HeroStep.of(String, AppLanguage)`), `TextAction.swift` (action word view incl. hit padding), `ConversationMotion.swift` (named wrappers over `Motion`, Reduce Motion), `HoldWord.swift` (hairline fill word, behaviour from `HiHoldToConfirm`), `PulseDotAdapter` (reuse).
- `Packages/HiDesign/Sources/HiDesign/Icons/LucideIcons.swift` (add `panel-right` only) and `Motion/Motion.swift` (add `Motion.lift` only).
- `Packages/HiKit/Sources/HiCore/AppLanguage.swift` (10.3), `SpeechLanguage.swift` (10.5), `GreetingPolicy.swift`.
- Rerouting of string helpers `nL/nF`, `cL`, `L/LF`, `hiL` (in `App/Sources/Note/NoteSupport.swift`, `App/Sources/Command/CommandKit.swift`, `App/Sources/Onboarding/OnboardingStrings.swift`, `Packages/HiDesign/.../Note/NoteSupport.swift`): only the function bodies.
- `App/Sources/Session/NoteSession.swift` (`@MainActor @Observable`, the engine facade extracted from `NoteViewModel`: send(intent), ask, handToAgent, voice start/stop/discard (via `MicGesture`), attach actions, delete/pin/edit/copy/share, redoAsk, search/range, `pending` from `CommandCenter` only, unread count, entries pass-through) and `App/Sources/Session/MicGesture.swift` (state machine, unit-tested). `NoteViewModel` stays in place, unchanged in behaviour, until cleanup (v2 keeps working in the build).
- Stubs (compile, show placeholder `Text`): `App/Sources/Shell/HiRootView.swift` (WP3 body), `App/Sources/Shell/StripPager.swift`, `App/Sources/Thread/ConversationPage.swift` (WP1 body; signature `ConversationPage(session: NoteSession)` embeds `ComposerZone(session:)`), `App/Sources/Composer/ComposerZone.swift` (WP2 body), `App/Sources/Strip/StripView.swift`, `App/Sources/Strip/TabPageHost.swift` (WP3).
- Flag `-HiV3` (default ON in DEBUG after WP0; `HiRootView` selects v3 or old `NoteScreen`) in `App/Sources/ANetHiApp.swift`.
- `App/Sources/Debug/DebugScenes.swift`: registry `DebugScenes.register(name:handler:)` and parsing of the launch args in 13.8; `DebugLaunch.swift` modified once to call it. After WP0 nobody edits `DebugLaunch.swift` again.
- `scripts/lint-containers.sh`, `scripts/lint-copy.sh` (hero length, "sent" rule, `Locale.current` ban, SF Symbols ban, emoji ban), `scripts/shots.sh` (simctl wrapper).
- `project.yml`/Package manifests: add the new directories if globbing needs it (WP0 verifies xcodegen picks up `App/Sources/{Shell,Thread,Composer,Strip,Session,Debug}` and `App/Resources/V3*.xcstrings`).
- Empty string catalogs `App/Resources/V3Thread.xcstrings`, `V3Composer.xcstrings`, `V3Strip.xcstrings` (WP-specific tables) with the keys from section 12 that belong to each table (so WP0 holds the contract for key names; WPs only edit their own file).
- Tests: `HiCoreTests/AppLanguageTests`, `GreetingPolicyTests`, `MicGestureTests`.

**WP1 owns (and nobody else edits):**
- `Packages/HiDesign/Sources/HiDesign/Conversation/Thread/**` (new): `HiTurnText`, `WordRevealRenderer` (TextRenderer), `FramedThumb`, `DayMarker`, `WaitingLine` (incl. high-risk bar), `ApprovalBlock`, `WaveformUnderline`, `PrivacyLineView`, `ThumbGrid`.
- `App/Sources/Thread/**` (new): `ConversationPage.swift` (body), `ThreadModel.swift` (memoised `[ThreadItem]` + tiers + digests), `ThreadItem.swift`, `TurnViews.swift` (`YouTurn`, `HiTurn`, `AskTurn`, `VoiceTurn`, `MediaTurn`, `TaskTurn`, `ApprovalTurn`, `SystemLine`), `HistoryWindow.swift` (sentinel, back-to-now), `TurnActions.swift` (tap-reveal + context menu), `SlipContent.swift` (chrome-agnostic replacement for the `SlipRegistry` providers).
- Edits to existing App files: `App/Sources/Note/SlipRegistry.swift`, `App/Sources/Command/{ApprovalSlip,TaskDraftSlip,TaskProgressSlip,ResultSlip,CommandSlips}.swift` and `App/Sources/Onboarding/OnboardingSlips.swift` (content logic -> semantic content, no chrome), `App/Sources/Note/NoteCovers.swift` (E1/E2/E3 adapt only; remove `CalendarDropdown`), `App/Sources/Note/NoteSupport.swift` (remove `DaySection`; keep `ThumbCache`, `NoteThumb`, `NoteFormat`).
- Engine (additive): `Packages/HiKit/Sources/HiCore/Stream/Projection.swift` (add `StreamStyle` options: no clustering/folding/showsTime, `weeklyDigests`), new `Stream/Digest.swift`. Existing tests stay green.
- `App/Sources/Debug/V3ThreadScenes.swift`, `App/Sources/StreamFixtures.swift` additions (fixtures for every kind in 13.8).
- Catalog: `App/Resources/V3Thread.xcstrings`.
- Tests: `ThreadModelTests` (tiers, hero step, pending-never-ages), `DigestTests`, contrast script test.

**WP2 owns:**
- `Packages/HiDesign/Sources/HiDesign/Conversation/Composer/**` (new): `MicButton`, `ComposerField`, `IntentLine`, `AttachMenu`, `LiveTranscriptView`, `LevelLine`, `LangChip`.
- `App/Sources/Composer/**` (new): `ComposerZone.swift` (body), `ListeningMode.swift`, `IntentPredictor.swift`, `AttachActions.swift`.
- Engine (App): `App/Sources/VoiceRecorder.swift` (replace `AVAudioRecorder` with engine tap; keep public callbacks `onFinished/onAnnotate/onChange/onNotice/onError`), `App/Sources/Speech/**` (new: `TapPipeline.swift`, `LiveSpeech.swift`, `StableText.swift`, `FuzzyFix.swift`, `SmartFix.swift`), `Packages/HiKit/Sources/HiCore/Speech/Lexicon.swift` (new), `App/Sources/ShowAndTell.swift` (only: speech language + context), `App/Sources/LiveActivityBridge.swift` (only: wire `updateTranscript`, localise via `.hi`), `App/Sources/AppModel.swift` (only: lexicon refresh hook, live wiring), `App/Sources/Settings.swift` (only: add `liveCaptions`, `smartFix`; WP3 does not touch this file; WP3 reads via the existing getters).
- `App/Sources/Debug/V3ComposerScenes.swift`, `App/Sources/Debug/LiveScript.swift` (scripted `LiveSpeech.Snapshot` feed).
- Catalog: `App/Resources/V3Composer.xcstrings`.
- Tests: `StableTextTests`, `LexiconTests`, `FuzzyFixTests`, `IntentPredictorTests`, `TapPipelineTests` (convert + yield with a fixture buffer).

**WP3 owns:**
- `Packages/HiDesign/Sources/HiDesign/Conversation/Strip/**` (new): `StripButton`, `StripTabRow`, `TabPageScaffold`, `SentenceRow`, `TrustList`.
- `App/Sources/Shell/**` (`HiRootView.swift`, `StripPager.swift` bodies, `StripTargets.swift`), `App/Sources/Strip/**` (`StripView`, `TabPageHost`, `MemoryTab`, `MonthIndexView`, `TasksTab`, `AgentsTab`, `AgentPage`, `SettingsPage`, `LanguageRow`).
- Existing: `App/Sources/Index/{IndexData,IndexParts,IndexView}.swift` (reuse `IndexData`; delete archive-sheet views), `App/Sources/Command/{TrustPickerView,CommandKit,PendingTrayHost}.swift` (reuse logic; replace chrome; `PendingTrayHost` -> data source only), `App/Sources/Onboarding/{FasterEntries,SetupGuide}.swift` UI parts, `App/Sources/ANetHiApp.swift` (language environment, root), `App/Sources/Intents/**`, `Extensions/Share/**`, `Extensions/Widgets/**` (language via App Group, no dependency on `HiSlip`/`HiStamp`/`HiMarginRow` after this WP), `App/Resources/{Localizable,InfoPlist,AppShortcuts}.xcstrings` (sole editor), `Extensions/*/Localizable.xcstrings`, `Packages/HiKit/Sources/HiCore/...` command trust enum mapping if needed.
- `App/Sources/Debug/V3StripScenes.swift`.
- Catalog: `App/Resources/V3Strip.xcstrings`.
- Tests: `StripTargetsTests` (commit rule), `LanguageSwitchTests` (E4), widget/Share language snapshot.

**Shared files nobody except WP0 edits after branching:** `DebugLaunch.swift`, `ConversationTokens/Typography/TextAction/HoldWord` (change requests go to WP0's owner as tiny PRs), `NoteSession.swift` API (additive methods only via a PR to main, merged first), `project.yml`.

### 13.3 Merge order

1. WP0 -> main (blocks everything).
2. WP2 (smallest overlap, touches no shared UI files).
3. WP1.
4. WP3 (rebases on 1 and 2; its `HiRootView` embeds the real `ConversationPage`).
5. Cleanup commit by the lead (13.6).
Conflicts are impossible by construction except `project.yml` and catalogs, which are per-WP.

### 13.4 v2 engine reuse: must NOT change

- `Packages/HiKit/**` data layer: `Vault`, `VaultSQL/Tables`, `Records`, `NoteStore`, `NoteStreaming`, `StreamEntry` models, `AskEvent`, `HiBrain`, `PrivacyEngine`/`HiPrivacyModel`, `CommandHub`, `ANetClient` variants, `Titler`. (Only additive: `Projection` options by WP1, speech helpers by WP2.)
- Behavioural truths: save before return (< 50 ms), 5 s delete Undo + 7-day recently deleted, unpaired QUEUED rule, SETTING-as-entry with Undo, privacy line on every cloud answer with citations, hold-to-confirm for high risk, window <= 400 rows / 90 days, `DaySection` replacement must not read the whole store in `body`.
- Capture engines: `ScreenshotIngestor`, share extension processing, `Intents/`, `PermissionCoordinator`, `SettingsLedger`, `OnboardingCommands`, `FasterEntries` logic.
- `Tokens.swift`, `Motion.swift` (additive `lift` only), `Icons/*` (additive `panel-right` only), `Sh*` components, bundled Geist fonts; `HiLevelMeter(live:false)`.
- Public API used by Widgets/Share (`HiSlip`, `HiStamp`, `HiLiveSlipView`, `HiLevelMeter`, `hi(.role)`) stays until WP3 has migrated the extensions; they are deleted only in cleanup.

### 13.5 Per-WP acceptance criteria and screenshots

Screenshot naming: `artifacts/ux-v3/<wp>/<scene>.<lang>.<light|dark>.png` on iPhone 13 Pro Max simulator (428 x 926). **Every scene below: `en` light + dark.** `zh` light for the starred (`*`) scenes. Device (the owner's phone) screenshots for `typical*`, `listening*`, `strip-open*`, `approval-high*` after the last merge (13.7).

**WP0 acceptance**
- App builds with v3 stubs and v2 intact; `-HiV3` toggles. `lint-*.sh` pass. `AppLanguage` unit tests pass; `Text`/`String` lookups switch language live in a preview. `MicGesture` tests cover tap/hold/lock/stop/discard/interruption. `panel-right` renders in `IconGallery`. No screenshots required except `IconGallery` with `panel-right` (en, light).

**WP1 acceptance** (screens: thread only, composer stub OK)
Scenes: `first-run*`, `greeting-evening*`, `typical*`, `typical-ink-aging` (8 turns, shows tiers), `ask-streaming`, `ask-done*`, `ask-privacy-expanded`, `ask-scope`, `ask-offline`, `ask-cloud-off`, `ask-none`, `voice-done`, `voice-transcribing`, `voice-failed`, `shot-one`, `shot-burst`, `tell-done`, `photo`, `link`, `paste`, `task-draft-paired`, `task-queued*`, `task-running`, `task-done`, `task-failed`, `approval-low`, `approval-high*`, `approval-high-expanded`, `approval-expired`, `setting-undo`, `perm-mic`, `perm-denied`, `setup-pair`, `error-save`, `day-change`, `digest-old`, `back-to-now`, `waiting-line-low`, `waiting-bar-high`, `tap-actions`, `unpaired-greeting`.
Criteria:
- P1 measured in `typical` (hero >= 34 pt en / 32 zh, container >= 0.4 x viewport) and `greeting-evening`; first-run hero 44 pt, <= 3 lines.
- Hero rule: strings of 60/61/111 chars select steps 1/2/3 (unit test + screenshot `ask-done`).
- Aging: `ThreadModel` tests: pending never ages; acks never count as substantive; tiers change only on list change; **Instruments (Hitches) on the 5000-entry fixture: <= 1% hitches while scrolling; no `ThreadModel.build` in `body`**.
- WordReveal: 200-word streamed answer holds 60 fps on iPhone 13 Pro Max (A15); no per-word views (grep); Reduce Motion crossfade works.
- P8: two approvals pending, scroll to a month ago: waiting line visible, `Review` expands the block; high-risk bar not dismissible.
- P9 UI test passes (unpaired). Container grep passes. Contrast script passes for all roles in light and dark. Dynamic Type: `typical` at XL, AX1, AX3, AX5 without clipping (en and zh strings from 9.1).

**WP2 acceptance**
Scenes: `composer-rest*`, `typing-keep`, `typing-ask*`, `typing-hand`, `typing-six-lines`, `attach-menu*`, `recording-hold*`, `recording-locked`, `recording-live-mixed*` (scripted "KV Cache" line), `recording-live-fail`, `recording-chip-zh`, `recording-ax3`, `send-lift` (mid-frame via debug pause).
Criteria:
- One send path: `?` + Return sends Ask; the selected intent word always matches what is sent (UI test); `hiEnterSaves` off honoured.
- Mic gesture matrix passes on device: tap-lock, hold-talk, release saves with 5 s Undo, `Discard`, `Done`, interruption; pager disabled while recording.
- Live transcript: first volatile word p50 < 700 ms (E2) with warm-up on touch-down; no visible retraction jumps (StableText tests + 20 recorded sentences, volatile retraction rate logged); 8 Hz UI update; level line 20 fps (10 on thermal fair); thread frozen during recording (no layout in Instruments).
- Live failure path: kill analyzer mid-recording; the file is still saved and transcribed after stop.
- Speech language chip switches analyzer without audio gap (E7-style check); default comes from `inferInitial()` on a device with Chinese keyboard.
- `contextualStrings` experiment E1 results recorded in the PR (hit rate for "KV Cache", "Agent"); fuzzy-fix unit tests turn `KVcash`->`KV Cache`, `egent`->`Agent`.
- Live Activity shows `committed + firm` at <= 0.5 Hz; 10-minute recording energy/thermal numbers recorded (R14).

**WP3 acceptance**
Scenes: `strip-open*`, `strip-peel-50`, `tab-memory*`, `tab-memory-months`, `tab-memory-month-detail`, `tab-memory-results*`, `tab-memory-ask-instead`, `tab-memory-empty`, `tab-memory-datesheet`, `tab-tasks`, `tab-tasks-unpaired*`, `tab-agents`, `tab-agent-trust`, `tab-agent-trust-t3`, `tab-settings*`, `tab-language*` (zh just switched), `strip-ax3`, plus widget and Share extension screenshots in zh and en (`widget-small`, `share-slip`).
Criteria:
- Pager: prototype gate 13.7 passed (or fallback in place); commit rule unit-tested (64 pt / 112 pt predicted); strip button, `Show menu` VO action and Voice Control work; swipe right on a tab page returns to the note in one step.
- Exactly three tabs and one gear; the strip is 160 pt (measure); the note stays visible (268 pt) at 0.40.
- Language: device language Chinese -> first launch English; switching to 简体中文 applies live to the thread, strip, tabs, widgets (timeline reload), Share extension (next open) and Live Activity (next update); `-HiLang` works; no `Locale.current` in new code (lint); `AppleLanguages` never written (grep).
- Memory: results in <= 300 ms for 5000 entries; month index counts from `IndexData`; date range typing ("last week", "上周", "on 12 Nov") works in both UI languages; `Ask Hi instead` on `?`.
- Trust: labels reconciled with `CommandHub` enum names; raise requires hold, lower instant; T3 shows high-risk-still-asks line; engine verified.
- Settings: every cycling row writes a SETTING event, shows the value, and the Undo line appears in the thread.

### 13.6 Final integration and cleanup (lead, after merge 4)

1. Delete v2 presentation (files listed in 1.3): `NoteScreen`, `NoteRows`, `NoteSlips` (keep `InlinePlayer` if reused: move into WP1's `Thread/`), `NoteViewModel` (after `NoteSession` fully replaces it), HiDesign `Note/{HiComposer,HiNoteHeader,HiMarginRow,HiMarginNote,HiSlip,HiCluster,HiDayBreak,HiStamp,HiPendingTray,HiSwipeRow,HiUndoRow}` and `NoteTokens/NoteTypography` (after extensions no longer import them), unused v2 keys in catalogs.
2. Remove `-HiV3` flag (v3 is the only root). Run `lint-*.sh`, all tests, full screenshot matrix (13.8), 5000-entry perf run, device checks (14.2).
3. Update `docs/design/ux-v3/` with the final screenshot set under `artifacts/ux-v3/final/`.

### 13.7 Prototype gates (before WP3 builds on the pager)

Gate G1 (WP3, day 1, on device): build a throwaway page with the horizontal two-page `ScrollView` + inner vertical `ScrollView` of 5000 rows, keyboard up, mic button holding, a native context menu, and run 200 scripted diagonal drags. Pass: zero double-fires, vertical scroll never stalls, keyboard dismiss on strip open works. If it fails: implement `UIGestureRecognizerRepresentable` pan with the same numbers (6.1) and re-run. Record result in the WP3 PR.
Gate G2 (WP1, day 1, on device): `ThreadModel` + 200-word streamed answer with `WordRevealRenderer` at 60 fps; age shift without jump (M4 fallback if not).
Gate G3 (WP2, day 1, on device): engine tap + `SpeechAnalyzer` volatile results, zh-CN, `contextualStrings` effect (E1/E2).

### 13.8 DEBUG fixture and launch-argument plan (screenshots of every state)

Arguments (parsed once in `DebugScenes`; DEBUG only; independent temp vault; never touches real memory):

| Argument | Values / effect |
|---|---|
| `-HiFixture` | `first-run`, `empty`, `typical-day`, `dense-day` (50 turns), `six-months` (5000 entries, digests), `unpaired`, `paired-demo`, `waiting-low`, `waiting-high` |
| `-HiScene` | any scene name in 13.5 (WP1/2/3 register their own) |
| `-HiLang` | `en` (default), `zh-Hans` (writes `LanguageStore` before first render) |
| `-HiAppearance` | `light`, `dark` (overrides `UIUserInterfaceStyle`) |
| `-HiDynamicType` | `xs`...`xxxl`, `ax1`...`ax5` |
| `-HiReduceMotion` | `1` forces the Reduce Motion path |
| `-HiClock` | ISO-8601 instant: freezes "now" for greetings, day labels, digests, 12 h rule |
| `-HiGreeting` | forces a greeting key (e.g. `hero.evening`) |
| `-HiPaired` | `0` / `1` (CommandHub client: `UnpairedANetClient` / `DemoANetClient`) |
| `-HiLiveScript` | `kv-cache` (mixed zh/en volatile/final sequence with timestamps), `fail-midway`, `en-only` (feeds `LiveSpeech.Snapshot`) |
| `-HiPause` | `send-lift:0.5`, `age-shift:0.5` freeze an animation at a fraction (screenshots of motion states) |
| `-HiStrip` / `-HiTab` | `open` / `memory|tasks|agents|settings` (direct state) |
| `-HiTapReveal` | entry index whose action line is shown |

Fixtures include every kind in 4.1, an approval low and high (for `approval-high-expanded`), an expired approval, a failed task, mixed zh/en content ("KV Cache 命中率提升了 37%"), long URL, long single word, 14 days of history plus 6 months of digests, a 4-screenshot burst, and one Show & Tell. Screenshot tool: `scripts/shots.sh <wp> <scene> [lang] [mode]` calls `xcrun simctl launch` with the arguments, waits for a debug "ready" marker, runs `simctl io screenshot`, then `scripts/check-red.py` (red pixels only in logo/dot/unread) and `scripts/check-contrast.py`.

---

## 14. Open risks and on-device checks (iPhone 13 Pro Max)

| # | Risk | Check | Fallback |
|---|---|---|---|
| R1 | Big type tires on long answers | 5 real Ask answers (80/200/400 words): screens to read; tune `More` at 10 lines and `heroM` 28 vs 26 | Lower ask size to 26; clamp at 8 lines |
| R2 | Age steps cause scroll jumps | Record a prototype on device (G2): scroll while a new turn arrives; 5000-entry fixture | Instant swap hidden under blurFade; or ink-only aging |
| R3 | Pager vs vertical scroll / mic / keyboard | G1: 200 diagonal drags, keyboard up, mic hold, sheets | `UIGestureRecognizerRepresentable` pan |
| R4 | Delete/Pin discoverability without swipes | 5 people find delete in <= 20 s (tap-reveal + long press + tip) | Tip repeats; `Delete` word visible in Info sheet |
| R5 | Live transcript flicker; mixed zh/en errors | 20 recorded mixed sentences; retraction rate; E1 contextualStrings | Raise coalescing to 4 Hz; `DictationTranscriber` plan C |
| R6 | zh at 32-34 pt looks heavy or leading is wrong; Geist Latin vs PingFang weights | 30 mixed lines in light/dark; `KV Cache 命中率` at 34 pt | Hero zh 30 pt; PingFang Light for zh hero |
| R7 | No header hides state (pairing, offline, waiting) | Scenario test: unpaired, offline, waiting: each visible in the first screen as a Hi sentence | Add caption line under composer rule |
| R8 | Performance of large text rows | Instruments Hitches on `six-months` fixture; `ThreadModel` memoisation | Fixed heights for clamped rows |
| R9 | Greeting annoyance | Daily-use for a week; `GreetingPolicy` counts | Quiet greeting default On |
| R10 | UI language English default on Chinese systems | System zh test; live switch with recording active; widgets reload | n/a |
| R11 | Pi-inferred behaviours wrong | Owner supplies 6 Pi screenshots; review sections 3, 5, 6 | Adjust spec |
| R12 | Dark mode halation of large type | Hero in a dark room at 3 brightness levels | `inkMax` 0.90 |
| R13 | Truthfulness of queued copy | Automated unpaired UI test; airplane mode manual | n/a |
| R14 | Heat/battery in live transcription + level line | 10 min recording: thermal, battery; Low Power Mode behaviour | 10 fps level, captions off by default under thermal `.serious` |
| R15 | `TextRenderer` word reveal cost | G2 | Chunk reveal (per line) instead of per word |
| R16 | Nested `NavigationStack`-free tab overlay and VoiceOver focus | VO walk-through of strip -> tab -> back | n/a |
| R17 | Trust T0-T3 names vs `CommandHub` | WP3 reconciliation (7.3) | n/a |
| R18 | Analyzer in the background (lock screen recording) | E3 | Degrade to file transcription (already designed) |
| R19 | Strip button visible chrome vs owner's "clean" wish | Owner review of `typical` screenshot; it is ink 0.38, 20 pt | Show only while at rest/top; keep VO/swipe |
| R20 | System permission dialogs follow system language, not in-app | Switch to 简体中文 on an English phone, trigger mic | Pointer line `lang.sys.note` |

### 14.2 On-device checklist (owner's phone, iOS 27.0.1)

E1-E10 from `03-speech-and-language.md` (contextualStrings, latency, background, localized lookup behaviour (E4), systemLanguages after override, AAC-in-CAF recovery, route change, 1-hour energy, live-vs-file accuracy, first-use speech prompt) plus: G1/G2/G3, hold-to-allow haptics feel, Increase Contrast and Reduce Transparency screenshots, AX5 walk-through, Voice Control "Show menu", VoiceOver full pass (initial focus hero, waiting line first when present).

---

## Appendix A. Judge must-fix resolution map

| Judge must-fix | Resolution |
|---|---|
| Strip 288 pt drawer -> narrow peel, <= 3 tabs + gear | 6.1-6.2: 160 pt, Memory/Tasks/Agents + one gear (the only entry to Settings) |
| One age rule | 2.4 and P6: size by age on arrival only, static ink, no scroll-distance effect |
| Hero length cap | 2.3: deterministic 34/28/22 steps; copy lint; waiting.high rewritten; hero <= 9 words |
| Memory not a list/search screen; keep Jump to date | 6.4: big-type language; `Pick a date` native sheet kept inside Memory |
| Delete/pin discoverability | 4 interaction table: tap-reveal action line, long-press menu, one-time tip |
| Text selection vs pager; mic gesture conflicts; arbitration fallback | 6.8, 6.1, 13.7 G1: selection via sheet; mic has no drag; pager disabled while recording; UIKit fallback |
| Live transcript built and verified; speech language independent; contextualStrings | 5.3, 10.5, 11, WP2 acceptance, E1/E2 |
| Language: default English, live switch, zh typography, widgets/share | 10 and WP3 acceptance; zh leading >= 1.4, tracking 0 in 2.2 |
| Hi's voice: rate-limited greetings, no cute fillers, Quiet greeting | P12, 12.1, 12.2 (`set.quiet`), `GreetingPolicy` |
| Hard rules audit | P10, 1.4 grep, 2.10 icon table (`panel-right` added), Reduce Motion for every motion (8) |
| Evidence for Pi-inferred behaviours | Evidence note + R11 (6 screenshots) |
| Trust T0-T3 reconciliation; waiting reachable in one tap | 7.3 and 7.2 |
| Visible fallback for strip (button vs 3 pt handle) | 3.1, 6.1: 44 pt `panel-right` button; the handle is not built |
| One send path; Ask vs Keep ambiguity | 5.2 intent line |
| One recall flow | 6.4, 7.1: Memory is the only find destination; `Back to now` |
| Approvals reachable without the hero trick; aging not for action turns | 7.2, 2.4 (pending never ages, pinned waiting line, auto-expand for high risk) |
| Tap semantics per element | 4 interaction table |
| Back navigation from tabs in one step | 6.3 |
| First run vs "zero system prompts" | 3.3, 4.10, 5.4 (PHPicker; mic prompt after priming) |
| Screenshot flow and burst target | 4.6 |
| Settings change reversible and visible | 4.8, 6.7 |
| Trivial acknowledgement must not take the hero slot | P1 and 2.4: acks are `hi` tier, never hero |
| Word reveal implementation | M1: one `Text` + `TextRenderer`, no per-word views, 900 ms cap |
| Font-swap jump on age shift | M4: `.id(tier)` opacity transition, no scaleEffect trick, G2 fallback |
| Scroll stability, windowing | 3.1, 2.4: stable IDs, `defaultScrollAnchor(.bottom)`, memoised `ThreadModel`, off-screen tier changes without animation; 13.5 WP1 Hitches criterion |
| Reduce type-role count | 2.2: 9 role families |
| Live transcript render cost | 5.3: single `AttributedString` at 8 Hz, level line isolated, thread frozen |
| Lucide names | 2.10 audit; `panel-right` added in WP0 |
| Weekly digests (graft B) | 4.4 |
| Hold-to-allow hairline (graft B), dropped 56 pt ring | 4.9, M10 |
| Waveform underline (graft B); word tone-follow | 4.5 (underline v3.0, tone-follow v3.1) |
| What was sent (graft B) | 4.3 |
| Single non-dismissable waiting line, inverted for high risk (graft C) | 7.2 and whitelist item 3 |
| Length-adaptive hero (graft C) | 2.3 |
| Narrow peel and numeric physics (graft C) | 6.1 |
| Tap-to-lock + Discard/Done instead of slide gestures (graft C) | 5.3 |
| Tab page leaves 20 pt note edge (graft C) | Not adopted: one-step back via swipe/back word is simpler and avoids a second drawer (6.3) |
| Select text sheet (graft B) | 4 interaction table |
