# 35 · Typography v2: one scale for Hi (owner item 10, round 6)

Status: **approved and implemented**, 2026-12-06 (owner: "字号感不太统一……文字大小类型太多了，看得累得慌", taken as approval of section 7
as written). **Implemented 2026-12-06** on branch `p8/type` (round 7, `36-round7.md` section "type"): `HiType` / `HiText` / `.hiType` /
`HiFont` in `HiDesign/Theme/Type.swift` (documents: the `MarkdownStyle` table in HiType roles), every audited usage mapped (section 5), caps copy in sentence
case (en + zh-Hans), zh-Hans punctuation full-width (lint-copy), `scripts/lint-type.sh` (section 6.1). Deviations and open items are in
`36-round7.md`. The text below is the spec as approved.

Original status: **spec for approval**, 2026-12-06. No app code changes with this document. Implementation starts after the owner approves
the system (section 7). The before / after evidence is a throwaway SwiftUI build on branch `p7/type-mock` (never merged), rendered
on the iPhone 13 Pro Max simulator (428 x 926) with the app's own `-HiScene` fixtures, en and zh-Hans:
`artifacts/type/*.before-after.png` (raw shots in `artifacts/type/raw/{before,after}/`).

Owner, item 10: "Text sizes across the app are chaotic and lack beauty."

---

## 1. Audit: what the app sets today

Method: every `.font(`, `.sh(`, `.shMono(`, `Font.custom`, `UIFont(name:`, `.hi(.role)`, `HiStageText`, `HiFlowText`, `HiMetaText`,
`HiMonoCaption`, `StageScale` / `StageSize`, `.tracking(`, `.lineSpacing(` in `App/Sources`, `Shared`, `Extensions`,
`Packages/HiDesign/Sources`, `Packages/HiKit/Sources` (Debug galleries excluded): 251 call sites. Font metrics measured from the
bundled TTFs and from CoreText on the Mac.

### 1.1 The numbers

| | Today | Proposed |
|---|---|---|
| Distinct point sizes | **13**: 11, 12, 13, 14, 15, 16, 17, 18, 20, 22, 24, 28, 32 (plus language-dependent 12/13 and 11/12 in the note roles) | **6**: 28, 22, 17, 15, 13, 12 |
| Weights | 4: Geist 400, 500, 600, and a **synthesized** 600 on Geist Mono Medium (`ShCard.swift:95`, `.fontWeight(.semibold)`: no such face is bundled) | 2: 400, 500 |
| Tracking values | 10: -0.64, -0.42, -0.32, -0.24, -0.2, 0, +0.66/0.72 (stamp 0.06em), +0.88, +0.96, +1.0, +1.2 | 2: -0.28 (display, Latin only), 0 |
| Line-height schemes | 5 ad hoc: Stage formula, note roles, citation `lineSpacing(9)`, composer paragraph style, everything else natural | 1 table, per script |
| Type APIs | 6: `ShSize`/`.sh`/`.shMono`, `HiTextRole`/`.hi()`, `StageSize`/`HiStageFont`, `HiMetaText`, `HiMonoCaption`, raw `.custom("Geist-…")` (11 sites) | 1: `HiType` |
| Ways to say "secondary text" | 3 sizes: 13 (meta), 14 (descriptions, dialogs, dropdown items), 15 (Trace, menu, search) | 2 roles: callout 15 (things you act on), caption 13 (things you glance at) |
| Ways to say "section label" | 2 languages: sans 12/500 (sidebar group, Moments day) and Geist Mono 11/500 UPPERCASE +0.88 (PageLabel, tables, charts, command, sources, dates) | 1: caption 13/500 muted, sentence case |

### 1.2 Inventory by style (file:line, size / weight / tracking / line box, where it appears)

Line box = what is actually rendered. **Measured:** Geist's natural line box is **1.30 em** (hhea 1005 / -295 / 0), PingFang SC's is
**1.40 em** (ascent 1.06, descent 0.34). The code assumes 1.2 (`lineSpacing(leading - size * 1.2)`), so every "specified" line
height is 2-3 pt taller than the spec for Latin and 4-6 pt taller for Chinese (rendered = leading + 0.1 x size, or + 0.2 x size with CJK).

**Stage ladder (`StageSize`, `HiCore/Stage/StageScale.swift:5`; faces `HomeMetrics.swift:66`; views `HiStageText.swift:14`)**

| Step | Spec | Rendered line box en / zh | Weight, tracking | Call sites |
|---|---|---|---|---|
| `.stage` | 32/40 | 43.2 / 46.4 | 500, -0.64 (also applied to CJK) | greeting `StageViews.swift:138`; notice `:525`; approval `:380`; live transcript `:170`; `RunStage.swift:157` |
| `.m` | 28/38 | 40.8 / 43.6 | 500, -0.42 | run task line, question, failed, stopped `RunStage.swift:24,56,71,87,90,99,101,141,142`; answer start (`StageDriver.swift:271`); Peek answer title `EntryPeekDrawer.swift:71` |
| `.l` | 24/34 | 36.4 / 38.8 | 400, -0.24 | `StageScale.answerFloor`; Peek note / transcript / link title `EntryPeekDrawer.swift:39,47,59`; long answers `HiFlowText.swift:127,189,209` |
| `.xl` | 22/32 | 34.2 / 36.4 | 400, 0 | answers and transcripts over 520 weighted characters |

Size by length (`StageScale.size(forLength:)`): `latin + 1.6 x CJK` characters, thresholds 120 / 260 / 520. **The weight changes with
the length** (500 to 400 at 260), so the same answer gets lighter as it streams.

**Note roles (`HiTextRole`, `HiDesign/Theme/NoteTypography.swift:6`)** used by `HiLiveSlipView` (capture Live Activity, Share slip),
`HiStamp`, `HiSlip`, `HiHoldToConfirm`, `CommandKit.swift:55`

| Role | Size en/zh | Face | Line box | Note |
|---|---|---|---|---|
| note / noteStrong | 16 | Geist 400 / 600 | 24 / 28 (spec), rendered 25.6 / 31.2 | `HiLiveSlipView.swift:71,77,88`, `HiHoldToConfirm.swift:75` |
| answer | 15 | Geist 400 | 24 / 26 | (no live call site) |
| margin | 12 / 13 | **Geist Mono** 400 | 18 / 20 | Hi's prose in mono: `HiLiveSlipView.swift:65,79,81,91`, `CommandKit.swift:55`; "+1" preference `hiMarginPlus` |
| stamp | 11 / 12 | Geist Mono 500, +0.06em, UPPERCASE labels | 13 | `HiStamp.swift:75,80`, `HiSlip.swift:79` |
| time | 11 | Geist Mono 400 | 14 | `HiLiveSlipView.swift:59` |

The note roles switch size by **app language**, not by the script of the string: a Chinese note in the English UI gets Latin metrics.

**`ShSize` scale (`HiDesign/Theme/Typography.swift:5`)**: xs 12, sm13 13, sm 14, base 16, lg 18, xl 20, xl2 24, xl3 30, xl4 52, display 64.

| Style | Call sites (file:line) | Where |
|---|---|---|
| `.sh(.xl, .semibold)` 20/600, -0.2 | `PageHost.swift:65`, `ShDrawer.swift:70`, `CitationViews.swift:191` | page titles, drawer titles, "What was sent" |
| `.sh(.xl, .medium)` 20/500 | `ShInputOTP.swift:40` | OTP digits |
| `.sh(.lg, .semibold)` 18/600 | `MenuSidebar.swift:25`, `ShAlertDialog.swift:23` | menu brand "Hi", alert title |
| `.sh(.base, .semibold)` 16/600 (-0.32 at two) | `ShScreen.swift:26`, `ShCard.swift:36`, `HiChartCard.swift:68`, `AgentsPage.swift:49`, `MemoryPage.swift:140`, `ShCalendar.swift:23` | empty-state title, card title, chart conclusion, agent name, Memory group, month |
| `.sh(.base, .medium)` 16/500 | `ShScreen.swift:61`, `ApprovalsPage.swift:93`, `MemoryPage.swift:140` | section header, Approvals day label, Memory subgroup |
| `.sh(.base)` 16/400 | `ShInput.swift:12`, `ShCommand.swift:21` | text field, command search field |
| raw Geist 17 | `HomeComposer.swift:377`, `ShInputGroup.swift:172,214`, `CitationViews.swift:140` (+`lineSpacing(9)`), `:171` (600 highlight) | composer, ghost text, placeholder, source excerpt |
| raw Geist 15 | `HomeStage.swift:134`, `ShSidebar.swift:159` (400/500), `MemoryPage.swift:55` | Trace, menu items, search placeholder |
| `.sh(.sm, .medium)` 14/500 | `ShButton.swift:30` (every button, incl. mode word `HomeComposer.swift:170`), `ShItem.swift:99`, `ShField.swift:51`, `ShInput.swift:77,134`, `ShDropdownMenu.swift:102`, `ShCard.swift:205`, `ApprovalsPage.swift:139`, `PresenceViews.swift:231,274`, `HiIntents.swift:72` | buttons, row titles, field labels, menu section labels, alert titles, Live Activity title, island line |
| `.sh(.sm)` 14/400 | `ShScreen.swift:27,67`, `ShCard.swift:37,206`, `ShAlertDialog.swift:24`, `ShDropdownMenu.swift:75`, `ShCommand.swift:57,70`, `EntryPeekDrawer.swift:55`, `TasksPage.swift:229,235,367`, `PresenceViews.swift:233`, `HiLiveActivities.swift:49`, `HiActivityViews.swift:135,142` | descriptions, dialog text, dropdown items, OCR text, task question/result, Live Activity step, widget rows |
| raw Geist 14 | `ShToggleGroup.swift:56` (400/500), `ShCalendar.swift:73` | segmented control, calendar days |
| `.sh(.sm13)` 13/400 (and `HiMetaText`) | `HiStageText.swift:44` (HiMetaText: `RunStage.swift:48,57,89,91,143`, `StageViews.swift:139,158,235,384-408,526`, `CitationViews.swift:22,57,83,192`, `EntryPeekDrawer.swift:45,46,61,66,72,84`, `CardShelf.swift:146`), `ShItem.swift:106`, `ShField.swift:57,63`, `ShDrawer.swift:76`, `ShOverlay.swift:92`, `HiChartCard.swift:82,83`, `ShTable.swift:91`, `MenuSidebar.swift:106`, `CardShelf.swift:176,283`, `SettingsControls.swift:54`, `NodeDrawer.swift:26,61,95`, `BackgroundDrawer.swift:62`, `Drawers.swift:277-439`, `AgentsPage.swift:32-276`, `ApprovalsPage.swift:140`, `AppSettingsPage.swift:142,275,503,545`, `TasksPage.swift:231`, `NodeViews.swift:69` | meta lines, descriptions, card titles, settings notes, errors |
| `.sh(.sm13, .medium)` 13/500 | `BackgroundDrawer.swift:25`, `ShOverlay.swift:91` | status line, toast title |
| `.sh(.xs, .medium)` 12/500 | `ShSidebar.swift:121,188`, `MomentsPage.swift:75`, `ShCard.swift:87,185` | sidebar group label, Moments day header, badge, avatar +n, menu count |
| `.sh(.xs)` 12/400, `.sh(.xs, .semibold)` 12/600 | `ShTooltip.swift:8`, `ShCalendar.swift:33`; `HiHairlineLine.swift:65,71` | tooltip, weekday initials; chart axis labels |
| `.shMono(.sm)` 14 | `HomeComposer.swift:257` (500, recording timer), `HiIntents.swift:70` (**Siri answer prose in mono**), `HiLiveActivities.swift:18` via `IslandTimer(.sm)` | timer, snippet, island timer |
| `.shMono(.sm13)` 13 | `ShTable.swift:91` | numeric table cells |
| `.shMono(.xs)` 12, values | `EntryPeekDrawer.swift:232`, `AgentsPage.swift:254`, `ApprovalsPage.swift:94`, `AppSettingsPage.swift:498`, `MemoryPage.swift:141,150,272`, `ShCard.swift:223`, `ShCommand.swift:59`, `NodeViews.swift:24,26,71`, `HiRungBars.swift:33,112`, `PresenceViews.swift:120`, `HiActivityViews.swift:48,80` | durations, counts, times, IDs, chart values, progress |
| `.shMono(.xs)` 12, **words** | `PresenceViews.swift:54,96,99`, `HiActivityViews.swift:89,102,114,127,130`, `HiLiveActivities.swift:46,54` | Live Activity state ("Working"), place line ("On this iPhone"), island transcript, "Record", "HI", "Waiting 2", agent name |
| Geist Mono 11/500 UPPERCASE +0.88/+0.96 | `HiStageText.swift:55` (`HiMonoCaption`: `HomeStage.swift:281`, `CitationViews.swift:130,131`, `EntryPeekDrawer.swift:23,60`), `PageParts.swift:95` (`PageLabel`), `MemoryPage.swift:149`, `ShCard.swift:51`, `ShCommand.swift:38`, `HiChartCard.swift:100`, `HiRungBars.swift:27,85`, `ShTable.swift:64,72` | dates and hosts in sources and Peek, page section labels, card labels, command headings, chart sources, table heads |
| Geist Mono 11, fixed, synthesized 600 | `ShCard.swift:95` | citation marker numeral |

**Widgets and Live Activity.** Lock screen presence: title 14/500, step 14, state word mono 12, place mono 12, progress mono 12
(`PresenceViews.swift`). Island expanded: line 14/500, timer mono 14 or 12. Capture Live Activity: `HiLiveSlipView` (note 16, mono
margins 12, mono time 11). Home widgets: "Record" mono 12 +1.0, "HI" mono 12 +1.2, rows 14 (`HiActivityViews.swift:102-142`).
Siri snippet: answer mono 14 (`HiIntents.swift:70`).

### 1.3 What the screenshots show (428 pt, light, `artifacts/type/raw/before/`)

1. **Home idle (`returning`).** "Evening." at 32/500 with -0.64 tracking is the loudest thing in the app, louder than any page title (20).
   In zh "晚上好。" the same -0.64 tracking tightens the ideographs and the Medium weight makes it a headline, not a greeting.
2. **Answer (`ask-done`, `ask-long`).** A three-line answer sits at 28/500; a long answer at 24 runs 11 lines in en and **10 lines of
   13 characters** in zh: a report set like a poster (this is item 4's "huge display"). Meta under it is 13, the "You asked" Trace 15,
   the composer placeholder 17: four sizes in the bottom 120 pt.
3. **Task (`agent-run-*`).** The task title is 28/500 and the live step under it ("Searching your notes", shimmer) is **32**: the
   transient line is the largest text in the app. Done, the task line is 28 muted and the result list 28 (en) / 24: the title of a
   task is set larger than any page title and as large as an answer.
4. **Composer (`typing-keyboard-3lines`).** 17 text, 14/500 mode word, 14 mono timer: three different faces/sizes in one 56 pt pill.
5. **Menu.** Brand 18/600, items 15, group labels 12/500, footer 13: four sizes in a 288 pt panel.
6. **Settings.** Page title 20/600, mono 11 CAPS section labels, row titles 14/500, descriptions 13, values 13: in zh the "caps" labels
   are 11 pt Chinese (no caps exist; the +0.88 tracking spaces the characters apart), below the 12 pt legibility floor for CJK.
7. **Peek.** Mono 11 caps date ("DEC 2 AT 11:30 AM"; zh "12月2日 11:30" in mono widths), and from the code: note text at 24, meta 13,
   duration mono 12, so a two-line note sits at 24 pt in a drawer.
8. **Moments.** Day header 12/500, card titles 13: fine, but the day header here is sans 12 while the same idea on Memory/Approvals
   is mono 11 caps or sans 16/500.
9. **Island / Live Activity (`gallery-island`).** State and place words in mono at 12 next to a 14/500 title: two typefaces for prose
   in a 160 pt region. In zh the mono runs fall back to PingFang anyway, so the "mono" look exists only in English, and the mixed
   string "在这台 iPhone 上" / "另有 1 个" sets the Latin and the digit in mono widths between Chinese: visibly gappy.
10. **Approval (`approval-low`, zh).** "把草稿发给 Aria 的代理?" at 32/500 ends with an ASCII "?" in Chinese copy (should be "？"); the
    risk line "T1 今天会有回复" is 13, the buttons 14/500.
11. **Memory (`page-memory`).** Summary 16/600, "TEXT 3 / SCREENS 1" mono caps, "ON THIS PHONE · UPDATED 3:00 PM" mono caps 11,
    row times "11:30 AM" mono, group "Today" 16/500: five treatments in one screen. In zh the caps lines become 11 pt Chinese.

### 1.4 Diagnosis

1. **Too many steps that are too close.** 12/13/14/15/16/17/18 are seven sizes within 1.4x: the eye cannot rank them, so they read as
   noise. Meanwhile the Stage has four sizes of its own above 22.
2. **Hierarchy inverted.** The Stage (a greeting, a task title) outranks page and drawer titles; the same note is 32 on Home, 24 in
   Peek, 16 in the Live Activity, 14 in Tasks.
3. **Weight carries rank in some places, size in others.** 600 titles, 500 Stage, 500 row titles, 500 buttons, 500 labels: medium is
   everywhere, so it means nothing.
4. **CJK is an afterthought.** Negative tracking is applied to ideographs; uppercase and letter-spacing are applied to Chinese labels;
   line heights come from the Latin face (1.30) and the formula assumes 1.2, so mixed lines jump; the note roles switch by app language
   instead of script; Chinese at 11 pt (mono captions) is below the CJK floor.
5. **Mono misuse.** Geist Mono is used for prose (Hi's margin voice, Live Activity state and place, island transcript, widget labels,
   Siri answer) and for labels (UPPERCASE heads). Mono earns its place only where characters must align or tick: times, durations,
   counts, IDs, code.
6. **The scale does not match Dynamic Type.** 14 scales as `.subheadline` (15), 16 as `.body` (17), 18 as `.title3` (20), 20 as
   `.title2` (22), 32 as `.largeTitle` (34): most steps are off by one to two points from the curve they borrow (only 12 and 13 match).

---

## 2. The system: six sizes

### 2.1 Principle

Hara's "emptiness is not minimalism, it is readiness": the page is an empty vessel, and the type that stays in it should be few voices
at quiet volume. Fukasawa's "design that dissolves into the act": the reader should feel the order, not see it. Translated into rules:

- **Rank by size and ink, not by weight.** Two inks only (`foreground`, `mutedForeground`), two weights only (400, 500). 500 means
  "you can press this" or "this is a heading", nothing else. No 600, no bold, no all-caps, no letter-spacing as decoration.
- **Steps you can see.** Each step is at least 1.13x the one below in the reading zone (13 / 15 / 17) and about 1.3x in the display
  zone (17 / 22 / 28). Nothing sits between 17 and 22, so headings and reading text never blur.
- **Solid setting for CJK (ベタ組み).** Ideographs are never tracked; their line box comes from PingFang, not from Geist. Japanese
  editorial practice (JIS X 4051; the Japanese book tradition of 行送り about 1.5-1.8x for body and 1.3-1.5x for headings) gives the
  ratios below; Chinese digital practice (W3C clreq) agrees.
- **The scale is Apple's default curve.** 28 / 22 / 17 / 15 / 13 / 12 are exactly the default sizes of `.title`, `.title2`, `.body`,
  `.subheadline`, `.footnote`, `.caption`. Every role scales on its own text style's curve 1:1, so Dynamic Type has no off-by-one steps
  and the app sits next to system UI (Live Activity, widgets, Siri) without a seam.

Reference: Hara's MUJI catalogues and the *Designing Design* layouts set body small, regular weight, with wide margins and one size of
heading; the MUJI label system uses one face, two sizes, no bold. Kenya Hara's *WHITE* and Ikko Tanaka's posters show the same: size
contrast is rare and therefore strong.

### 2.2 Tokens

Faces: **Geist** (400 Regular, 500 Medium) for Latin; **PingFang SC** (Regular, Medium) for Han, kana-free CJK punctuation and full-width
forms, paired by weight through an explicit cascade (section 4.2); **Geist Mono** (400, 500) only for the `meta` role.

| Token | Size | Text style (`relativeTo`) | Weight (strong) | Line box en | Line box zh | Tracking Latin | Tracking CJK | Paragraph gap en / zh | Dynamic Type cap | Role |
|---|---|---|---|---|---|---|---|---|---|---|
| `display` | 28 | `.title` | 400 (none) | 34 (1.21) | 40 (1.43) | -0.01em (-0.28) | 0 | 20 / 20 | AX1 (38) | the one sentence on the Stage: greeting, short answer, approval, notice, short transcript |
| `title` | 22 | `.title2` | 400 (500) | 28 (1.27) | 32 (1.45) | 0 | 0 | 16 / 16 | AX2 (39) on the Stage AX1 | Stage text of medium length, run task line, page and drawer titles (strong) |
| `body` | 17 | `.body` | 400 (500) | 26 (1.53); field 24 | 28 (1.65); field 26 | 0 | 0 | 12 / 14 | AX5 (53); Stage AX1; composer AX3 | reading text: long answers, notes, reports, excerpts, composer |
| `callout` | 15 | `.subheadline` | 400 (500) | 22 (1.47) | 24 (1.6) | 0 | 0 | 8 / 8 | AX5 (49); controls AX3 | things you act on: Trace, buttons, menu items, row titles, dropdown items, toasts, widget rows |
| `caption` | 13 | `.footnote` | 400 (500) | 18 (1.38) | 20 (1.54) | 0 | 0 | 6 / 6 | AX5 (44); rows AX3 | things you glance at: meta lines, descriptions, section labels (strong), card titles, Live Activity state and place |
| `meta` | 12, Geist Mono | `.caption` | 400 (500) | 16 | n/a (never CJK) | 0 | n/a | 0 | AX3 (32); widgets xxxLarge | figures that tick or align: times, durations, counts, progress n/m, IDs, code |

Line boxes sit on a 2 pt grid. "Field" = the composer and text inputs, which keep their tighter box so the 56 pt pill and the
five-line maximum stay as they are.

Ink pairs per role: `display`/`title`/`body` default `foreground`; `callout` either; `caption` and `meta` default `mutedForeground`.
A heading never takes the muted ink; a muted text never takes 500 except section labels (caption strong muted) and the composer's mode word.

Spacing between roles (stack gaps): display to caption 12; title to caption 8; body to caption 8; callout to caption 2 (row title
over description); caption to caption 4. These replace the ad hoc 2/4/6/8/12 values in rows and Stage blocks.

### 2.3 Mixed Chinese and English

- **Script decides, not app language.** A string with any Han character, CJK punctuation or full-width form uses the zh line box and
  zero tracking; a Latin-only string uses the en box and the role's tracking. Decided per string (the same `isCJK` ranges as
  `StageScale`), so a Chinese note in the English UI and an English name in the Chinese UI are both set correctly.
- **Line box from the tallest face.** The extra line spacing is `target - naturalLineHeight(face)` where the face is PingFang
  (1.40 em) for CJK strings and Geist (1.30 em) otherwise. Never `size * 1.2`.
- **Weight pairing.** Geist 400 pairs with PingFang Regular, Geist 500 with PingFang Medium, through an explicit cascade list, not the
  system's guess.
- **Latin inside Chinese.** Geist's x-height (0.53 em) and cap height (0.72) sit well beside PingFang's ideographs; no size
  compensation. Copy rule (in `.xcstrings`, checked by lint-copy): one half-width space between Han and Latin letters or digits
  ("发送到 Mac", "30 秒后"), none next to full-width punctuation.
- **Punctuation.** zh copy uses full-width ，。：；？！（）, corner quotes 「」 for quoted words, "……" for ellipsis, "——" for a dash.
  The middle-dot separator " · " stays half-width in both languages (it is drawn by Geist and centres on the Latin x-height in zh
  meta lines too). Line breaking follows CoreText's Chinese kinsoku (no 。，at line start); set `.typesettingLanguage` from the string's
  script so Han glyph forms are the Simplified ones even in the English UI.
- **Numerals.** Proportional figures in prose; `.monospacedDigit()` (Geist `tnum`) wherever a number changes in place (timers, progress,
  counts, OTP, calendar). Times of day and durations in lists are `meta`. Arabic numerals in zh for quantities and times ("3 个来源",
  "14:05").
- **Today's copy** (1,744 zh-Hans strings in the catalogues): the Han / Latin spacing rule already holds (0 violations); **32 strings use
  ASCII , : ? ! after Han** (for example `Note.xcstrings` "含敏感信息,已拦截", `Command.xcstrings` "这类请求要放行多久?需要 Face ID。"),
  and fixtures do the same ("把草稿发给 Aria 的代理?"). lint-copy gains the check: in a zh-Hans value, `[,:;?!]` directly after a
  Han character fails.
- **No case transforms.** `textCase(.uppercase)` / `uppercased()` are retired: they do nothing in zh and shout in en.
- **CJK floor.** The smallest Chinese text is 13 (`caption`). `meta` never carries Chinese; if a meta string is a word, it is a caption.

### 2.4 The Stage, rethought: a line budget, two display sizes, then reading

Today: four sizes picked by weighted character count, weight flips at 260, a long answer stays a poster. New:

1. The Stage has **two display sizes and one reading size**: `display` 28, `title` 22, `body` 17. Weight is always 400.
2. **Pick by lines, not characters.** Measure the text at the Stage width (380 at 428) with the role's real font (CoreText, Geist plus
   the PingFang cascade):
   - fits in **3 lines** at `display` -> `display`;
   - else fits in **6 lines** at `title` -> `title`;
   - else `body` (reading line box, paragraph gaps), with the existing top fade when it overflows the Stage.
   This is script-neutral (no 1.6 weight to tune: a Chinese line holds 13 ideographs at 28 and an English one about 26 characters, and
   the measurement knows it). If measurement is unavailable (tests on Linux), the fallback weight is `latin + 1.9 x CJK` with thresholds
   80 / 200 (calibrated on Geist's 0.58 em average advance at 28 and 22 against 1 em ideographs).
3. **Start points.** Greeting, approval sentence, notice, live transcript: start at `display`. Answers and run results: start at
   `title` (an answer is never shouted). Streaming only steps down (28 -> 22 -> 17), one re-wrap per step, never up, no change after
   the stream ends (spec 2.3 rule kept).
4. **Run cards.** Working: task line `title` foreground, the live step under it `title` muted with the shimmer (same size, the ink
   says it is passing), place `caption`. Asking: the question Hi asks `title` foreground. Done / failed: task line `title` muted,
   result by the rule above. The "thinking" line of an answer is `title` muted too, so the answer replaces it at the same size.
5. **Documents are not Stage text.** A report (Markdown/HTML, item 9) shows on the Stage as its title (`title`) and one `caption` line;
   the document itself opens in the reader, typeset in `body` with the heading map in 2.6. This is the type side of item 4.
6. **Peek** uses the same rule starting at `title` (a drawer is quieter than Home): a two-line note is 22, a long one is 17.

### 2.5 Dynamic Type

Every role scales on its own text style (1:1, no off-by-one). Line boxes and paragraph gaps scale with `@ScaledMetric(relativeTo:)` of
the same style. Sizes in points (Apple's table):

| Role | xS | L (default) | xxxL | AX1 | AX2 | AX3 | AX5 | Cap |
|---|---|---|---|---|---|---|---|---|
| display (`.title`) | 25 | **28** | 34 | 38 | 43 | 48 | 58 | AX1 |
| title (`.title2`) | 19 | **22** | 28 | 34 | 39 | 44 | 56 | AX2 (Stage AX1) |
| body (`.body`) | 14 | **17** | 23 | 28 | 33 | 40 | 53 | AX5 (Stage AX1, composer AX3) |
| callout (`.subheadline`) | 12 | **15** | 21 | 25 | 30 | 36 | 49 | AX5 (buttons, mode word, segmented AX3) |
| caption (`.footnote`) | 12 | **13** | 19 | 23 | 27 | 33 | 44 | AX5 (rows stack at AX3+) |
| meta (`.caption`) | 11 | **12** | 18 | 22 | 26 | 32 | 43 | AX3; widgets / Live Activity xxxL |

Rules kept from spec 2.3 / 9: the Stage holds at AX1 and scrolls; the Trace wraps to 2 lines from AX1; rows stack (title over value,
toggle under label) from AX3; the composer caps at AX3. New: at AX2 and above the Stage's line budget runs on the scaled sizes, so a
greeting that no longer fits 3 lines at 38 becomes `title`: large text never pushes the composer off screen. The citation marker
stays fixed (it is a glyph in a 16 pt box; its hit area scales).

### 2.6 Surfaces

| Surface | Today | New |
|---|---|---|
| Home Stage | 32/28/24/22, 500/400 | `display` / `title` / `body` by line budget, 400 |
| Trace | 15 | `callout` muted |
| Composer | 17/24 field, mode word 14/500, timer mono 14/500 | `body` field; mode word `callout` strong muted; timer `callout` tabular muted |
| Page title / drawer title | 20/600 -0.2 | `title` strong |
| Section label (Memory, Settings, Approvals day, Moments day, tables, command, sources) | mono 11 caps / 12/500 / 16/500 / 16/600 | `caption` strong muted, sentence case |
| Row (ShItem, settings, menu, dropdown, command) | title 14/500 or 15, description 13 | title `callout` 400 (active menu item strong), description `caption` |
| Buttons (ShButton all sizes), segmented control | 14/500 | `callout` strong |
| Cards (ShCard, chart conclusion) | 16/600 | `body` strong; subtitle `caption`; source line `caption` muted (no caps) |
| Chart axis and values | 12/600, mono 11/700 | `meta` |
| Moments | day 12/500, card title 13 | day `caption` strong muted; card title `caption` (card title box 18 en / 20 zh: `HomeMetrics.cardTitleHeight` follows the role) |
| Peek | mono 11 caps date, note 24, meta 13, duration mono 12 | date `meta` (digits) or `caption`; note by the Stage rule from `title`; meta `caption`; duration `meta` |
| Dialog (ShAlertDialog) | 18/600 + 14 | title `body` strong, text `callout` |
| Toast | 13/500 + 13 | `callout` + `caption` |
| Report reader (item 9) | n/a | h1 `title` strong, h2 `body` strong, h3 `callout` strong, p / li `body`, blockquote `body` muted with 2 pt rule, table `caption` with `meta` figures, code `meta` on 18 box, footnotes and sources `caption`. HTML reports get the same scale as CSS custom properties (`--hi-display: 28px` ... with `font-size: max(...)` hooked to the Dynamic Type size passed in) |
| Lock-screen Live Activity | title 14/500, step 14, state/place mono 12, progress mono 12, buttons 14/500 | title `callout` strong, step `caption` muted (2 lines), state word and place `caption`, progress `meta`, buttons `callout` strong |
| Dynamic Island compact / minimal | glyphs; timer mono 12 | glyphs only; recording timer `meta` tabular; no words (keeps the island compact, owner item 6) |
| Dynamic Island expanded | line 14/500, mono 12 place, mono 14 timer | line `callout` strong (1 line), place `caption`, timer `meta` |
| Capture Live Activity / Share slip (`HiLiveSlipView`) | note 16, mono margin 12, mono time 11, CAPS stamp | note `body`, margin `caption` muted, time `meta`, stamp `caption` strong |
| Home widgets | "Record" mono 12 +1.0, "HI" mono 12 caps, rows 14 | label `caption` muted; header "Hi" `caption` strong; rows `callout`; counts `meta` |
| Siri / Shortcuts snippet | answer mono 14 | answer `callout`, button `callout` strong |

---

## 3. Before / after

`artifacts/type/<screen>.before-after.png`: four columns, en before / en after / zh before / zh after, 428 pt each. The "after" build is
`p7/type-mock`: the old APIs remapped onto the six roles (2.2), the Stage line budget approximated with the fallback weights, per-script
line boxes and tracking, mono and caps removed from prose and labels. It is a mock, not the implementation: spacing tokens (2.2,
stack gaps) and the explicit PingFang cascade are not in it.

Reviewed one by one at full size. Verdict per screen:

| Screen | Scene | What changed | Calmer? |
|---|---|---|---|
| home-idle | `returning` | greeting 32/500 -> 28/400; Trace, composer unchanged | yes: the greeting stops shouting; zh "晚上好。" lighter and untracked |
| home-answer | `ask-done` | 3-line answer 28/500 -> 22/400 | yes: answer, meta and Trace now read as one block |
| home-answer-long | `ask-long` | 24 (en 11 lines, zh 10 x 13 characters, scrolled) -> 17/26 and 17/28: the whole answer fits above the sources line without scrolling | yes, the largest change: a page instead of a poster |
| home-task | `agent-run-working` | task 28/500 -> 22; step shimmer 32 -> 22 muted | yes: the step no longer outranks the task |
| home-task-done | `agent-run-done` | task 28 muted -> 22 muted; result 28 -> 17 (en) / 22 (zh) | yes; note the en/zh difference comes from the mock's character-weight fallback; the measured line budget (2.4) sends both to 17 |
| approval | `approval-low` | sentence 32/500 -> 28/400; buttons 14 -> 15 | yes, quieter but still the one thing on screen |
| composer | `typing-keyboard-3lines` | mode word 14 -> 15/500; field unchanged by design | same (intended) |
| menu | `menu-open` | brand 18/600 -> 17/500, group labels 12 -> 13 | barely different: the menu was already close to the scale |
| settings | `page-settings` | title 20/600 -> 22/500; "GENERAL" mono caps -> "General" 13; rows 14 -> 15 | yes in en; in zh the 11 pt mono labels become legible 13 |
| peek | `trace-peek` (the fixture's last entry is a screenshot) | "DEC 2 AT 11:30 AM" mono caps -> "Dec 2 at 11:30 AM" caption | yes; the note-text rule (2.4.6) is not visible in this fixture |
| moments | `page-moments` | day header 12 -> 13, card titles unchanged | same |
| memory | `page-memory` | "TEXT / SCREENS" mono caps -> "Text / Screens" 13; group 16/500 -> 17/500 by the shim (spec: `caption` strong muted); row times stay mono 12 | yes; "ON THIS PHONE · UPDATED" stays caps because the caps are in the copy itself (risk 6, section 8) |
| island | `gallery-island` | state and place words out of mono: "在这台 iPhone 上" and "另有 1 个" set evenly; the expanded regions keep their height in the gallery | yes, especially zh |

What the mock does not show (it only remaps the old APIs): row titles keep 500 (spec: 400), section labels are 400 (spec: 500 muted),
spacing tokens, the explicit PingFang cascade, the measured line budget, report and widget surfaces.


---

## 4. API and implementation

### 4.1 Tokens in code (HiDesign `Theme/Type.swift`, new)

```swift
public enum HiType: CaseIterable, Sendable { case display, title, body, callout, caption, meta }
public enum HiInk { case primary, muted }   // foreground / mutedForeground

public extension HiType {
    var size: CGFloat            // 28 22 17 15 13 12
    var textStyle: Font.TextStyle   // .title .title2 .body .subheadline .footnote .caption
    func lineBox(cjk: Bool, field: Bool = false) -> CGFloat
    func tracking(cjk: Bool) -> CGFloat   // display Latin -0.28, else 0
    var paragraphGap: (en: CGFloat, zh: CGFloat)
    var cap: DynamicTypeSize
}

/// The one way to set text. Script is read from the string.
public struct HiText: View { init(_ s: String, _ role: HiType, strong: Bool = false, ink: HiInk? = nil) }
/// For Text concatenations, AttributedString and timers: the caller names the script.
public extension View { func hiType(_ role: HiType, strong: Bool = false, script: HiScript = .latin) -> some View }
public enum HiScript { case latin, cjk; static func of(_ s: String) -> HiScript }
```

`HiStageText`, `HiMetaText`, `HiMonoCaption`, `HiTextRole`, `ShSize`, `ShWeight`, `Font.sh`, `Font.shMono`, `HiStageFont`, `StageSize`
are retired (shims during migration, deleted in phase 5). `StageScale` keeps its pure, tested shape but returns `HiType`
(`display`/`title`/`body`) and takes a measuring closure: `StageScale.role(for: text, width:, measure:) -> HiType`.

### 4.2 Font construction

`UIFontDescriptor(name: "Geist-Regular", size:)` with `.cascadeList = [UIFontDescriptor(name: "PingFangSC-Regular", size:)]`
(Medium with Medium), scaled with `UIFontMetrics(forTextStyle:).scaledFont(for:compatibleWith:)` for the current
`dynamicTypeSize` (read from the environment and converted to a trait collection), wrapped as `Font(uiFont)`. The modifier rebuilds
the font when `dynamicTypeSize` changes. Line spacing = scaled line box - `uiFont.lineHeight` of the face that sets the string
(PingFang for CJK). One cache keyed by (role, strong, script, size category).

---

## 5. Mapping: every audited usage -> new role

| Old style | Sites (1.2) | New |
|---|---|---|
| Stage `.stage` 32/500 | greeting, approval, notice, transcript | `display` (line budget) |
| Stage `.stage` 32 muted + shimmer | run step `RunStage.swift:157`, thinking line `StageViews.swift:315`, `ShimmerSweep` `:330` | `title` muted (shimmer takes the role) |
| Stage `.m` 28/500 | run task / question / failed / stopped lines, Peek answer title | `title` (muted where it was muted) |
| Stage `.l` 24/400 | answer floor, Peek note, Peek transcript, link title, long answers | `title` if <= 6 lines, else `body` |
| Stage `.xl` 22/400 | answers > 520 | `body` |
| `HiFlowText` (word layout) | `HiFlowText.swift:127-209` | role from `StageScale.role`; line height from `lineBox(cjk:)` |
| Composer 17/24 | `HomeComposer.swift:377`, `ShInputGroup.swift:172,214` | `body` field box |
| Citation excerpt 17 + 9 / 600 highlight | `CitationViews.swift:140,171` | `body` (reading box); highlight `body` strong |
| Trace 15 | `HomeStage.swift:134` | `callout` muted |
| Menu item 15 400/500 | `ShSidebar.swift:159` | `callout` (active strong) |
| Search placeholder 15 | `MemoryPage.swift:55` | `callout` muted |
| `.sh(.xl, .semibold)` 20/600 | `PageHost.swift:65`, `ShDrawer.swift:70`, `CitationViews.swift:191` | `title` strong |
| `.sh(.xl, .medium)` OTP | `ShInputOTP.swift:40` | `title` tabular |
| `.sh(.lg, .semibold)` 18/600 | `MenuSidebar.swift:25`, `ShAlertDialog.swift:23` | `body` strong |
| `.sh(.base, .semibold)` 16/600 | `ShCard.swift:36`, `HiChartCard.swift:68`, `AgentsPage.swift:49`, `ShScreen.swift:26`, `ShCalendar.swift:23` | `body` strong |
| `.sh(.base, .semibold/.medium)` group / day labels | `MemoryPage.swift:140`, `ApprovalsPage.swift:93`, `ShScreen.swift:61` | `caption` strong muted |
| `.sh(.base)` fields | `ShInput.swift:12`, `ShCommand.swift:21` | `body` field box |
| `.sh(.sm, .medium)` 14/500 buttons, mode word, dropdown label | `ShButton.swift:30`, `HomeComposer.swift:170`, `ShInput.swift:134`, `ShDropdownMenu.swift:102`, `HiIntents.swift:72` | `callout` strong |
| `.sh(.sm, .medium)` row titles, field labels | `ShItem.swift:99`, `ShField.swift:51`, `ShInput.swift:77`, `ShCard.swift:205`, `ApprovalsPage.swift:139` | `callout` (field label: `caption` strong) |
| `.sh(.sm, .medium)` Live Activity title, island line | `PresenceViews.swift:231,274` | `callout` strong |
| `.sh(.sm)` descriptions, dialogs, results | `ShScreen.swift:27,67`, `ShCard.swift:37,206`, `ShAlertDialog.swift:24`, `EntryPeekDrawer.swift:55`, `TasksPage.swift:229,235,367` | `callout` (muted where muted) |
| `.sh(.sm)` items | `ShDropdownMenu.swift:75`, `ShCommand.swift:57,70` | `callout` |
| `.sh(.sm)` Live Activity step, LA text, widget rows | `PresenceViews.swift:233`, `HiLiveActivities.swift:49`, `HiActivityViews.swift:135,142` | step `caption` muted; LA text and widget rows `callout` |
| raw 14 segmented / calendar day | `ShToggleGroup.swift:56`, `ShCalendar.swift:73` | `callout` (selected strong; days tabular) |
| `.sh(.sm13)`, `HiMetaText`, `ShItemDescription`, `ShFieldDescription`, `ShDrawerDescription`, settings notes | all 13/400 sites in 1.2 | `caption` |
| `ShFieldError` 13 destructive | `ShField.swift:63` | `caption`, ink stays destructive (red rule unaffected: it is not brand red) |
| `.sh(.sm13, .medium)` | `BackgroundDrawer.swift:25` status, `ShOverlay.swift:91` toast title | status `caption` strong; toast title `callout` |
| Card shelf title 13 | `CardShelf.swift:176,283` | `caption` (box from role) |
| `.sh(.xs, .medium)` 12/500 | `ShSidebar.swift:121`, `MomentsPage.swift:75`, `ShCard.swift:87` | `caption` strong muted (badge `caption` strong) |
| `.sh(.xs, .medium)` counts | `ShSidebar.swift:188`, `ShCard.swift:185` | `meta` |
| `.sh(.xs)` tooltip, weekdays | `ShTooltip.swift:8`, `ShCalendar.swift:33` | `caption` |
| `.sh(.xs, .semibold)` chart axis | `HiHairlineLine.swift:65,71` | `meta` |
| Mono 11 caps (+0.88/0.96) labels | `PageParts.swift:95`, `MemoryPage.swift:149`, `ShCard.swift:51`, `ShCommand.swift:38`, `HiChartCard.swift:100`, `HiRungBars.swift:27,85`, `ShTable.swift:64,72` | `caption` strong muted, sentence case (strings in .xcstrings change from caps to sentence case) |
| `HiMonoCaption` dates, hosts, app names | `HomeStage.swift:281`, `CitationViews.swift:130,131`, `EntryPeekDrawer.swift:23,60` | times and dates in digits `meta`; words (host, app, "Mon 4 Dec") `caption` |
| Mono 12 values (counts, times, durations, IDs, progress, chart values) | 1.2 row "values" | `meta` (unchanged size, now 400 unless it was a figure in a heading) |
| Mono 12 words | `PresenceViews.swift:54,96,99`, `HiActivityViews.swift:89,102,114,127,130`, `HiLiveActivities.swift:46,54` | `caption` (agent name `caption` strong) |
| Mono 13 table cells | `ShTable.swift:91` | `meta` |
| Mono 14 timers | `HomeComposer.swift:257`, `IslandTimer(.sm)` (`HiLiveActivities.swift:18`) | composer `callout` tabular; island `meta` |
| Mono 14 Siri answer | `HiIntents.swift:70` | `callout` |
| Mono 11 fixed marker (synth. 600) | `ShCard.swift:95` | `meta` strong, fixed size (exception: does not scale) |
| `HiTextRole.note/noteStrong` | `HiLiveSlipView.swift:71,77,88`, `HiHoldToConfirm.swift:75` | `body` (strong) |
| `HiTextRole.answer` | none live | `callout` |
| `HiTextRole.margin` (mono) | `HiLiveSlipView.swift:65,79,81,91`, `CommandKit.swift:55` | `caption` muted (sans) |
| `HiTextRole.stamp` (mono caps) | `HiStamp.swift:75,80`, `HiSlip.swift:79` | `caption` strong, sentence case |
| `HiTextRole.time` | `HiLiveSlipView.swift:59` | `meta` tabular |
| `hiMarginPlus` (+1 margin) | `ANetHiApp.swift:20`, Settings | retired: Dynamic Type does this for every role (owner decision, section 7) |

---

## 6. Migration plan

Each phase is one branch, screenshots before / after for its scenes (en + zh, AX1 for Stage phases), all lints and `mac.sh test` green.

0. **Tokens (HiDesign).** `Theme/Type.swift`: `HiType`, `HiText`, `.hiType`, `HiScript`, the cascade font builder. Tests
   `TypeTokensTests`: the size set is exactly {28, 22, 17, 15, 13, 12}; text styles 1:1; line boxes and gaps; `HiScript.of` on Han,
   punctuation, full-width, mixed strings; spacing uses measured face metrics (Geist 1.30, PingFang 1.40), never 1.2. Turn the old APIs
   into **shims** onto the roles (`Font.sh(.sm)` -> callout, `.xs/.sm13` -> caption, `.base/.lg` -> body, `.xl` -> title, semibold ->
   medium; `shMono` -> meta). The mock shows the shims alone move most of the app onto the scale on day one.
1. **Components (HiDesign):** `ShButton`, `ShItem`, `ShField`, `ShInput`, `ShInputGroup` (field box), `ShSidebar`, `ShDrawer`,
   `ShDropdownMenu`, `ShCommand`, `ShTable`, `ShToggleGroup`, `ShCalendar`, `ShInputOTP`, `ShAlertDialog`, `ShScreen`, `ShOverlay`,
   `ShTooltip`, `ShCard` (marker, badge, labels), charts. Caps labels go; their strings change to sentence case (lint-copy, xcstrings).
2. **Home:** `StageScale.role` (line budget, measured), `StageScaleTests` rewritten for 3 lines / 6 lines and the fallback weights;
   `HiStageText`, `HiFlowText`, `RunStage`, `StageViews`, Trace, composer mode word and timer, `CardShelf` title box,
   `CitationViews`, `EntryPeekDrawer`. Keyboard / IME UI tests (`KeyboardUITests`, `IntentUITests`) must stay green: composer height
   is unchanged by design.
3. **Menu and pages:** `MenuSidebar`, `PageHost`, `PageParts.PageLabel`, Memory, Tasks, Approvals, Agents, Settings
   (`SettingsControls`, `AppSettingsPage`), Moments, drawers (`NodeDrawer`, `BackgroundDrawer`, `Drawers`), `NodeViews`, `CommandKit`.
4. **Shared and extensions:** `PresenceViews`, `HiActivityViews`, `HiLiveActivities`, widgets, `ShareSlip`, `HiIntents` snippet;
   `HiLiveSlipView` / `HiStamp` / `HiSlip` / `HiHoldToConfirm` onto `HiType`; `HiTextRole` and `hiMarginPlus` removed. Re-measure the
   island regions (the 160 pt expanded limit; caption 13 Geist is about as wide as mono 12 for words, verify with the gallery).
   The report renderer (item 9, another stream) adopts `HiType` directly.
5. **Lock it:** delete the shims, `ShSize`, `ShWeight`, `StageSize`, `HiStageFont`; drop `Geist-SemiBold.ttf` and `Geist-Bold.ttf` from
   the bundle and from `HiDesign.registered`; enable the lint.

### 6.1 Lint: `scripts/lint-type.sh` (added to the list in the brief's house rules)

Scope: `App/Sources`, `Shared`, `Extensions`, `Packages/HiDesign/Sources` except `HiDesign/Theme/Type.swift` and `App/Sources/Debug/**`
galleries. Fails on:

- raw sizes and faces: `Font.custom(`, `.custom("`, `UIFont(name:`, `.system(size:`, `systemFont(ofSize`, `UIFont.preferredFont`,
  `Font(UIFont`, `size: <digits>` inside a font expression;
- system text styles used directly: `.font(.largeTitle|.title|.title2|.title3|.headline|.body|.callout|.subheadline|.footnote|.caption|.caption2)`;
- legacy APIs after phase 5: `.sh(.xs|.sm13|.sm|.base|.lg|.xl…)`, `.shMono(`, `.hi(.`, `HiStageText(`, `HiMetaText(`, `HiMonoCaption(`;
- decoration: `.fontWeight(`, `.bold()`, `.italic()`, `.tracking(`, `.kerning(`, `.textCase(.uppercase)`, `.uppercased()` on a
  `Text` argument, `.lineSpacing(` (line boxes belong to the role);
- `HiType.meta` applied to a `hiL(` / `V4.` localized word (heuristic: meta takes figures and IDs, not copy);
- exception: `// lint-type:allow <reason>` at the end of the line (expected: the citation marker's fixed size, `TextRenderer`
  measuring code).

`--self-test` writes one violation per rule to a temp file and checks that each fails, like `lint-ui.sh`. A unit test pins the token
table (exactly six sizes) so the scale cannot grow quietly.

---

## 7. Decisions for the owner (one question)

Approve the system as specified, including these choices (each can be flipped without touching the rest):

1. Greeting and short Stage text at **28 Regular** (today 32 Medium).
2. Answers start at **22** and become **17 reading text** when longer than 6 lines (today 28 -> 24 -> 22).
3. **No all-caps mono labels** anywhere; section labels become small muted sentence case.
4. **Two weights** only (no SemiBold): page titles 22 Medium.
5. Retire the "margin +1" display preference in favour of Dynamic Type.

## 8. Risks

1. **Home may feel emptier.** That is the intent (Hara's empty vessel), but it changes the app's first impression; the owner should
   see the after shots on the device before phase 2 merges.
2. **Layout drift.** Buttons and rows grow 14 -> 15, fields 16 -> 17, titles 20 -> 22: re-check 375 pt screens, the settings rows at
   AX3, the menu at 288 pt, the card shelf title box (18 -> 20 in zh), and the Live Activity / island regions (owner item 6: the island
   must not grow; compact presentation carries no words by rule).
3. **Font fallback.** Without the explicit cascade, iOS picks PingFang's weight by its own rules; with it, `Font(uiFont)` must be
   rebuilt on Dynamic Type changes (covered by a UI test at AX1/AX3 switching live).
4. **Measuring the Stage** costs a CoreText layout per step decision; do it at word boundaries while streaming and cache by
   (text length, role, width). Determinism: tests use the fallback weights; device behaviour uses measurement; both must agree on the
   fixtures (`StageScaleTests` checks both on the Mac).
5. **Other streams touch the same files this round** (island, history, reports, composer). Migrate after their merges, phase by phase;
   new code from those streams should use the shims' names in the meantime and `HiType` once phase 0 lands.
6. **Copy changes.** Caps labels and stamps become sentence case: their `.xcstrings` values change (en and zh) and lint-copy's line
   budgets may move.
7. **Pinned values in tests** (`PresenceTests` sizes, `HomeMetrics.cardTitleHeight`, `StageScaleTests`, snapshot-like UI assertions on
   heights) need updating in the same phase as their area.
