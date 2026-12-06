# 36 · Round 7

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
  attributed runs; `HiProse` (`ProseType.swift`) is the one role table for documents; `.stageBlock()` (App) for Stage text.
- **Mixed zh/en.** Every role font is `Geist-Regular|Medium` with an explicit `cascadeList` to `PingFangSC-Regular|Medium` (paired by
  weight), scaled with `UIFontMetrics` for the environment's `dynamicTypeSize` and rebuilt when it changes (one cache). Line spacing is
  the scaled line box minus the natural line height of the face that sets the string (Geist 1.30 em, PingFang 1.40 em; never
  `size * 1.2`). `.typesettingLanguage(zh-Hans)` when the string is CJK. `TextScript` (HiCore) is the one CJK test.
- **The Stage.** `StageRole` (HiCore) = `display` / `title` / `body`; `StageScale.role(for:measure:)` is the line budget: 3 lines at
  `display`, else 6 lines at `title`, else `body`; measured by CoreText on the Stage's width and text size (`StageMeasure`, fed by
  `HomeStage`), fallback `latin + 1.9 x CJK` with 80 / 200 when not measured (tests). Only steps down. Greeting, approval, notice,
  transcript start at `display`; answers and run results at `title`; the run's live step and the thinking line are `title` muted
  (the shimmer takes the role). Weight is always 400. Peek: same rule from `title` on the drawer's width.
- **Every audited usage mapped** (doc 35 section 5): 234 call sites in product code (App, Shared, Extensions, HiDesign components,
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

1. **Inline code in prose** is Geist Mono one step below the run (body -> 15, callout -> 13, caption -> 12): `meta` 12 inside 17 pt
   reading text was too small. Still only the six sizes (`HiFont.font(role, mono: true)`).
2. **Code blocks** keep an 18 pt line box (`HiProse.codeBlock`), as the spec's report table says, though `meta`'s own box is 16.
3. **Composer field box stays 24 pt in both scripts** (the UITextView uses one fixed line height): switching to 26 on the first
   Chinese character would make the pill jump. Placeholder and ghost text use the field box of their own script.
4. **`ShEmptyTitle`** is `body` strong (an empty-state title), not `caption` strong muted: the audit row (ShScreen.swift:61) read it as
   a section header.
5. **Memory day groups** are `caption` strong; "Today" keeps the foreground ink (the current group), older ones muted.
6. **Controls cap at AX3** (`ShButton`, segmented controls, calendar days) as spec 2.5 says; rows that are built as ghost `ShButton`s
   (history rows) inherit that cap.
7. **Markdown emphasis** stays italic (synthesized oblique: content semantics), allowed by a `lint-type:allow` comment; strong is 500.

### 3. Markdown role mapping (for the docs stream)

`MarkdownView` goes through `HiProse` only (`.hiProse(style)`, `style.font(strong:size:)`, `style.codeFont(size:)`,
`HiProse.citationFont(size:)`):

| Markdown | HiProse | Role |
|---|---|---|
| `#` | `.h1` | `title` strong |
| `##` | `.h2` | `body` strong |
| `###` and below | `.h3` | `callout` strong |
| paragraph, list item | `.paragraph` | `body` |
| block quote | `.quote` (or `muted: true`) | `body` muted |
| list number / bullet | `.listMarker` | `body` muted, tabular |
| fenced code | `.codeBlock` | `meta` on 18 |
| inline code | `style.codeFont` | Geist Mono one step down |
| link | `style.font(strong: true)` | the run's role, 500 |
| citation `[n]` | `HiProse.citationFont` | `meta` strong |
| table header / cell | `.tableHeader` / `.tableCell` | `caption` strong / `caption`, tabular |
| sources, footnotes, captions | `.sourceNumber` + `.sourceText` / `.caption` | `meta` strong + `caption` muted |

HTML reports (`MarkdownInline` CSS, `HiCore/Documents`) still set `16px/1.55`; the docs stream should move them to the same scale
(`--hi-body: 17px` etc., doc 35 section 2.6).

### 4. Evidence

RESULTS_PLACEHOLDER

### 5. Open

OPEN_PLACEHOLDER
