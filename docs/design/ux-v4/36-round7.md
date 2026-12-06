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
2. **Code blocks** keep an 18 pt line box (`MDRole.code`), as the spec's report table says, though `meta`'s own box is 16.
3. **Composer field box stays 24 pt in both scripts** (the UITextView uses one fixed line height): switching to 26 on the first
   Chinese character would make the pill jump. Placeholder and ghost text use the field box of their own script.
4. **`ShEmptyTitle`** is `body` strong (an empty-state title), not `caption` strong muted: the audit row (ShScreen.swift:61) read it as
   a section header.
5. **Memory day groups** are `caption` strong; "Today" keeps the foreground ink (the current group), older ones muted.
6. **Controls cap at AX3** (`ShButton`, segmented controls, calendar days) as spec 2.5 says; rows that are built as ghost `ShButton`s
   (history rows) inherit that cap.
7. **Markdown emphasis** stays italic (synthesized oblique: content semantics), allowed by a `lint-type:allow` comment; strong is 500.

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

RESULTS_PLACEHOLDER

### 5. Open

OPEN_PLACEHOLDER
