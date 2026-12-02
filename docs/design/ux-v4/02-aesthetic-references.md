# ANet Hi UX v4: Audit of the four mandated aesthetic references

Status: audit v1 | Date: 2026-12-02 | Scope: docs only, no code changed.
Owner mandate (verbatim intent): lieflat-charts for ALL charts and tables; transitions.dev for ALL motion and transitions; morphicons for ALL icons and icon transitions (no emoji); shadcn/ui strictly for ALL UI; one consistent aesthetic.

Sources actually read (2026-12-02): GitHub pages and raw files of `larashero3-dotcom/lieflat-charts` (SKILL.md, catalog.md, mono-tokens.js, color-presets.js, templates/basics-gallery.html), `Jakubantalik/transitions.dev` (`skills/transitions-dev/_root.css`, SKILL.md and all 38 per-transition files), `guillermolg00/morphicons` (README, CONTEXT.md, docs/how-it-works.md), `ui.shadcn.com` pages for Sidebar, Chart, Item, Empty. Other shadcn values (Button, Badge, Card, Sheet, Drawer, Select, Table, ...) come from the new-york-v4 registry as known to the author and were NOT re-fetched; they are marked "(registry, re-verify)" where a wrong number would matter. Local code read: `Packages/HiDesign/Sources/HiDesign/{Components,Motion,Icons,Theme}/**`, `scripts/gen_icons.py`, a grep of `App/Sources/**`.

---

## 0. Findings that change the plan (read this first)

1. **v3's conversation UI is not shadcn.** Everything under `HiDesign/Conversation/**` (1,854 lines: `TextAction`, `StripTabRow`, `StripButton`, `SentenceRow`, `TrustList`, `ApprovalBlock`, `HiTurnText` with its `[n]` markers) is custom text-only SwiftUI. Only about 1-2 App files each touch `ShCard`, `ShBadge`, `ShTabs`, `ShSkeleton`, `ShEmpty`, `ShAvatar`, `ShKbd`, `ShAlert`. The App still uses native `DatePicker`, `Picker`, `Toggle`, `Menu`, `.contextMenu`, `List`, `.sheet`. "Strict shadcn everywhere" is therefore a rebuild of the presentation layer, not a polish pass. This is also the root of the "ugly" feedback: the text-only underlined actions have no shadcn counterpart.
2. **There is no chart or table anywhere in the app today** (no `import Charts`, no table view), and **lieflat-charts ships no table component at all** (0 `<table>` in its basics gallery; its catalog is 63 chart types). "Lieflat for tables" must be defined by us: shadcn `Table` anatomy wearing lieflat's hairline/typography skin (section 1.7).
3. **Palette conflict, resolved:** lieflat Mono is a warm paper/ink ladder (`#F0EFEB` / `#1C1C1A`); shadcn neutral is cool white/`#0A0A0A`. Decision: keep shadcn neutral tokens as the only colors; adopt lieflat's *rule* ("lightness is data, darkest = most important, no hue") by mapping its 7-step ladder onto neutral-950..200. Lieflat's color presets (Porcelain Blue, Palm Green, Editorial Red) are rejected: they violate "neutral palette, brand red only for logo, recording dot, unread dot".
4. **Motion conflict, resolved:** lieflat enters charts in 900 ms `quarticOut` with bar stagger 100 ms; transitions.dev's token scale tops out at 500 ms with stagger 40 ms. Owner says transitions.dev governs all motion, so lieflat supplies only the *choreography* (what staggers, what draws, replay on tap) and transitions.dev supplies every duration and easing.
5. **transitions.dev has no drawer/sidebar transition and no iOS-gesture transition.** Its closest items are Panel reveal (07), Page side-by-side (08) and Modal (06). The left drawer is composed from those plus shadcn Sheet geometry (section 2.4).
6. **Our `MorphIcon` is a partial port.** It lacks morphicons' Procrustes alignment (rotation/scale/translation interpolated separately), corner-anchored resampling and min-cost subpath pairing; it is used in only 4 places (`ComposerZone` plus/x, `MicButton`, `CommandKit` state icon, `IconGallery`). Chevron/arrow pairs that are rotations of each other will currently collapse through a flat line instead of rotating.
7. **Existing Sh* components that break the visual rules or deviate from v4:** `ShButtonVariant.brand` and `ShBadgeVariant.brand` (red fill; brand red is allowed only for the logo, recording dot, unread dot); `ShBadge` is a `Capsule` while v4 Badge is `rounded-md`; `ShSwitchStyle` matches; `ShRow` ItemMedia is a borderless 32x32 `rounded-md` while v4 `ItemMedia[variant=icon]` is `size-8 rounded-sm border bg-muted`; `ShEmpty` differs from v4 `Empty` (section 4).
8. **License notes to hand to the owner:** lieflat-charts is PolyForm Noncommercial 1.0.0 (commercial use needs a license from the author; its SKILL.md asks to credit "躺在废墟里" when distributing). We copy no template code, only measured values and the discipline, but if Hi ships commercially, get the license or keep our implementation clearly independent and uncredited-by-copy. transitions.dev skill license: free for personal and commercial use, no redistribution of the library itself (we port parameters only, consistent with `docs/design/visual/motion-spec.md`). morphicons MIT, Lucide ISC (keep notices in THIRD-PARTY-NOTICES.md; add lieflat as "style reference, no code").

---

## 1. lieflat-charts

### 1.1 What it is
An agent skill (SKILL.md format) that turns data into HTML charts, slide decks and report pages. Default output is charts. 63 chart types in three families, tagged by data shape, occasion and reader time:

| Family | Count | Character | Reader time |
| --- | --- | --- | --- |
| Lupi Editorial (L1-L20) | 9 public | 0.5-0.7 px hairlines, one dot = one record, no aggregation, generous whitespace | 30 s+ |
| Basics (F1-F17) | 13-17 (README inconsistent) | Familiar silhouettes (bar, line, area, donut) drawn Lupi-style: every unit countable | ~30 s |
| Glance (G1-G22) | 18-20 | 2 px+ bold bars, big numbers, pre-aggregated conclusions | under 10 s |
| Interactive (B1-B3) | 3 | Force graph, circular graph, threads | n/a |

Its own selection policy: default Lupi Editorial, then Lupi Basics; Glance only for dashboards/weekly reports. Charts are hand SVG or ECharts/Chart.js; entry animation plays when scrolled into view and replays on click.

### 1.2 Tokens extracted from `mono-tokens.js` (the single source of truth)

| Token | Value | Notes |
| --- | --- | --- |
| INK | `#1C1C1A` | main data, titles |
| PAPER | `#F0EFEB` | page and card background (cards have no border, separated by whitespace) |
| MUTED | `#8F8E88` | secondary text |
| FAINT | `#C6C5BF` | source line, auxiliary ticks |
| GRID | `#DEDDD6` | grid and hairlines |
| 7-step ladder | `#1C1C1A #4A4944 #6A6963 #8F8E88 #B0AFA9 #C6C5BF #D8D7D1` | series assigned by importance, darkest first |
| 5-step ladder | `#1C1C1A #4A4944 #8F8E88 #B0AFA9 #D8D7D1` | few-series charts |
| Dark card | bg `#1C1C1A`, ink `#F0EFEB`, muted `#8F8E88`, faint `#55554F`, grid `#2E2D29` | ladder reversed: `#F0EFEB #DCDAD2 #C9C7BD #B3B0A4 #8F8E88 #6A6963 #4A4944` |
| Font | Inter 400/500/600/700/800 | numbers in charts always 800 |
| Title | 16.5 px / 700 / -0.02em | big standalone chart 19 px |
| Subtitle | 11.5 px / 400, muted | legend lives here, parts separated by "·" |
| Source line | 9.5 px / 500 / +0.08em, ALL CAPS, FAINT | |
| Axis label | 9.5 px / 600 | min SVG text 6.5 px (half card) / 5.5 px (full width); below that move info to hover |
| Card radius | 24 px, padding 28/28/20 | no border, no shadow |
| Bar end radius | 99 (capsule): vertical bars round top only, horizontal bars round outer end only | |
| Tooltip | radius 12, padding 10x14, INK bg, PAPER text, 12 px (dark card inverted) | |
| Line weight | Lupi 0.5-0.7 px hairlines; Glance 2 px+; colored variants x1.8 with opacity floor 0.85 | |
| Enter animation | 900 ms (1200 ms large), `quarticOut`, no bounce (elastic only for wave entrances) | |
| Stagger | dots 8-15 ms (default 12), bars 80-130 ms (default 100) | |
| CSS helpers | pop `.5s cubic-bezier(.2,.7,.3,1.3)` scale 0 to 1; fade `.9s ease`; draw `1s cubic-bezier(.4,0,.2,1)` via dashoffset; `prefers-reduced-motion` disables all | |
| Determinism | demo data uses a seeded pseudo-random, never `Math.random()` | applies to our fixtures and screenshots |

Card anatomy ("four-piece set", mandatory): conclusion-style title (h2) + subtitle with legend and range + chart + ALL-CAPS source line. Rules worth keeping verbatim: area encodes by `sqrt(value)` radius; values proportional to marks; Mono grey conveys hierarchy only; "animation must not outrank structure"; ranking = darkest.

**Not specified by lieflat (our decisions):** number formatting, empty states, loading states, table styling, touch interaction, dark-mode behaviour on a light card, accessibility labels. Decisions are in 1.4 to 1.7.

### 1.3 Mapping tokens to our system (`Color.sh` neutral, Geist)

| lieflat | Hi token | Reason |
| --- | --- | --- |
| INK `#1C1C1A` | `Color.sh.foreground` | main data |
| PAPER | `Color.sh.background` (page) | no card chrome by default |
| MUTED `#8F8E88` | `Color.sh.mutedForeground` `#737373` | lieflat's muted fails AA (about 2.7:1 on paper); `#737373` on white is 4.7:1 |
| FAINT `#C6C5BF` | `Color.sh.ring`-class neutral-300 `#D4D4D4` | decorative only, never text (our source line uses mutedForeground) |
| GRID `#DEDDD6` | `Color.sh.border` | hairline |
| Ladder 7 | neutral `#0A0A0A #404040 #525252 #737373 #A3A3A3 #D4D4D4 #E5E5E5` | add `HiChart.ladder`; dark mode auto-reverses |
| Inter | Geist / Geist Mono (already bundled) | keep one family; numbers Geist Mono or `.monospacedDigit()` |
| 800 weight | Geist Bold 700 | Geist has no 800 in bundle |
| Card radius 24 | none by default (chart sits on page); if grouped, `ShCard` radius xl 14 | shadcn wins for containers |
| Capsule bar end | `cornerRadius` = half bar width, one end only (custom shape) | |
| Tooltip INK/PAPER inverted | shadcn Tooltip (`bg-foreground text-background px-3 py-1.5 text-xs rounded-md`) | the two references agree here; use shadcn tokens |
| Min text 6.5 px | iOS floor 11 pt (Dynamic Type honoured, chart labels scale up to AX1 then hide secondary labels) | phone is not a poster |

### 1.4 Visual rules for every Hi chart (the contract)
- Default family: **Lupi Basics (F-series)**. Glance only for a single hero number or a gauge on the home/sidebar. Never pie/donut with colors; use waffle/tick donut in greys.
- Hairlines: grid 0.5 pt `Color.sh.border`; data lines 0.6 pt (Lupi) or 2 pt (Glance); axis line and tick lines hidden (matches shadcn Chart `tickLine={false} axisLine={false}`, horizontal grid only `vertical={false}`).
- Bars: capsule ends, width at least 6 pt; bar radius 4 per shadcn when the unit-rung form is not used.
- Labels: Geist 11 pt/600 axis, muted; values Geist Mono 11 pt/700 ink; direct labels beat legends; legend text goes into the subtitle line separated by " · ".
- Titles are conclusions, not nouns: "412 notes, 38 this week", not "Memory stats".
- Source line, ALL CAPS, tracking 0.08em, 10 pt Geist Mono muted: "ON THIS PHONE · UPDATED 21:04". It doubles as the privacy reminder.
- Number format: `NumberFormatter` with locale; compact above 9,999 ("12.4k"); tabular digits; units in label not value; negative with true minus; percentages integer unless under 10.
- Empty: draw the grid and axis skeleton at 40% ink, no data marks, one muted sentence in the subtitle slot ("Nothing yet. Notes appear here as you capture."), via shadcn `Empty` when the whole block is empty. Loading: `Skeleton` blocks of the chart's bounding shape, then Skeleton reveal (transitions.dev 14).
- Interaction on touch: press-and-hold or tap on a mark selects it (`chartXSelection`), RuleMark plus tooltip above finger, haptic `select`. Release keeps pinned for 2 s then fades (tooltip close 50 ms per transitions.dev 17).
- Reduce Motion: marks appear instantly, no draw.
- VoiceOver: each chart has `accessibilityLabel` = title + subtitle and an `accessibilityChartDescriptor` (Swift Charts `AXChartDescriptorRepresentable`), plus a "Show as table" Button (ghost sm) that swaps in the lieflat-skinned Table. This is the one place charts and tables meet.

### 1.5 How to build it in SwiftUI
- **Swift Charts** (`import Charts`, iOS 26 fine) for: F2/F3 hairline line/area (`LineMark` lineWidth 0.6, `AreaMark` gradient-free fill ink 8%, `PointMark` symbolSize 12), G3/F5 bars (`BarMark` with `.cornerRadius`), donut/tick donut (`SectorMark` innerRadius .ratio(0.62), `angularInset` 2), `RuleMark` for grid/selection, `chartXSelection`. Style with `.chartXAxis { AxisMarks { AxisValueLabel().font(...) } }`, `AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))`, hide `AxisTick`, `.chartPlotStyle { $0.background(.clear) }`.
- **Canvas** (`Canvas` + `Path`, deterministic) for what Swift Charts cannot do: F1 Rung Bars (one rung = one unit), F11 Tick Gauge, G4/L14 Dot Waffle/Hundred Field, F10 Dot Heat, L3 Barcode Lollipop, L17 Calendar Heat. Reuse the existing `Canvas` habit in `HiLevelMeter`/`HiWaveform`.
- New files proposed (design only): `HiDesign/Charts/HiChartTokens.swift` (ladder, hairline widths, formatters), `HiChartCard.swift` (four-piece layout: Title, Subtitle, content, Source), `RungBars.swift`, `HairlineLine.swift`, `TickGauge.swift`, `DotWaffle.swift`, `HeatCalendar.swift`, `ShTable.swift`, and `ChartReveal` modifier (section 2).
- Charts that animate on value change use transitions.dev Donut (35) semantics: each segment eases old share to new share, 2 pt corner radius, equal parallel gaps.

### 1.6 Where Hi shows (or should show) a chart or table

| # | Place | Data | Form (lieflat id) | Hi target |
| --- | --- | --- | --- | --- |
| 1 | Memory overview (sidebar Memory page header) | notes by kind: text, voice, screenshot, photo, link, Show & Tell (at most 8) | Rung Bars F1 (one rung = 10 notes) | chart |
| 2 | Memory captures per day, last 30 days | count/day | Hairline Line F2 (hollow dot weekends) | chart |
| 3 | Memory date picker | which days have notes | Calendar Heat L17 mini (dot under day number) | Calendar cell decoration |
| 4 | Weekly digest | 7 day counts, top kinds, tasks done | Rung Bars + hero number (Glance G18 counter) | chart + big number |
| 5 | Capture mix | share voice/screen/text/photo | Tick Donut F4 or Dot Waffle G4 (greys) | chart |
| 6 | Privacy "what was sent" (per Ask) | rows: field, original kind, replaced token, sent yes/no | **Table** (Geist Mono values) | table in Drawer/Collapsible |
| 7 | Privacy redactions overview | counts by category (name, phone, email, id, place) | Rung Bars F1 | chart |
| 8 | Ask cost/latency/tokens | per day or last 20 asks | Hairline Line F2 + total | chart (Settings, Developer) |
| 9 | Task steps | ordered steps with state, time | Timeline of `Item`s with state icon (not a chart); progress as Tick Gauge F11 | list + gauge |
| 10 | Task history | done/failed per week | Paired/Stacked Rungs F7 | chart |
| 11 | Agent list | agent, trust T0-T3, last seen, queue length | **Table** (compact) and trust as 4-tick gauge | table / Item list |
| 12 | Trust distribution | agents per trust level | Rung Bars (4 categories) | chart |
| 13 | Approvals | pending/approved/denied counts | Ballot Tally L15 or numbers | numbers |
| 14 | Settings values | key / value (model, language, server, version) | **Table** (2 columns, mono value) inside `Item` group | table |
| 15 | Storage | audio/photos/screens/text bytes | Stacked Rungs F7 + Tick Gauge for total | chart |
| 16 | Model download / index build | 0-100% | Tick Gauge F11 (shadcn `Progress` fallback) | gauge |
| 17 | Voice level in composer, waveform in turns | live amplitude | Barcode style (L3) restyle of `HiLevelMeter`/`WaveformUnderline`: hairline vertical ticks, ink 0.9 | custom Canvas |
| 18 | Citation relevance | match score per source | 5-tick micro gauge (F11 mini) beside source | inline |
| 19 | Pairing/connection history | uptime per day | Dot Heat F10 | chart (optional) |

### 1.7 The Table (our definition: shadcn `Table` anatomy + lieflat skin)
Anatomy (shadcn): `Table > TableCaption, TableHeader > TableRow > TableHead, TableBody > TableRow > TableCell, TableFooter`. Skin: no card, no zebra, no cell borders; header row 11 pt/600 uppercase tracking 0.08em muted; 0.5 pt `border` rule under header and between rows (shadcn `border-b`); row min-height 44 pt (touch) with `p-2` shadcn cell padding scaled; numbers right-aligned Geist Mono tabular, text left Geist; selected row `bg-muted` (shadcn `data-[state=selected]`); source line as `TableCaption` ALL CAPS. Max 3 columns on a 428 pt screen; more columns collapse into `Item` rows with `ItemDescription`.

---

## 2. transitions.dev

### 2.1 What it is
A collection of reusable CSS transitions plus CLI, agent skill and "Refine" live tuner. README lists 12, About says 43+, the skill package ships **38 reference files** (SKILL.md prose says 36) and a shared `_root.css` token block. Each snippet ships a `prefers-reduced-motion` guard. Hook model: `data-state`/`data-open`/`data-page` attributes switch CSS states.

### 2.2 Shared token scale (`_root.css`)

| Group | Tokens |
| --- | --- |
| Durations | stagger 40, micro 80, quick 150, fast 250, medium 350, slow 400, very-slow 500 (ms) |
| Easings | smooth-out `cubic-bezier(0.22,1,0.36,1)`; ease-in-out; ease-out; linear; bounce `(0.34,1.36,0.64,1)`; bounce-strong `(0.34,3.85,0.64,1)` |
| Distances | micro 4, small 6, base 8, medium 12, large 30 (px) |
| Scales | large .96, medium .97, small .98, tiny .99 |
| Blur | small 2, medium 3, large 8 (px) |

### 2.3 Catalogue (all 38) with values, and Hi relevance

| # | Name | Core values | Hi use |
| --- | --- | --- | --- |
| 01 | Card resize | 300 ms smooth-out | list/Collapsible height change, chart block resize |
| 02 | Number pop-in | 600 ms, exit 155, enter delay 50, stagger 40, distance .52em, blur .171em, start scale .7, peak 1.03 | big counts (weekly digest hero) |
| 03 | Notification badge | slide 260, pop 500 (bounce), close 180, offset -8.2/12.4, blur 2 | unread/approval dot on sidebar trigger |
| 04 | Text states swap | 150 ms, y 4, blur 2, ease-in-out | status text swaps ("Listening" to "Thinking") |
| 05 | Menu dropdown | open 250 / close 150, pre-scale .97, closing .99, smooth-out, origin-aware | DropdownMenu, attach menu, Select |
| 06 | Modal | open 250 / close 150, scale .96 both | Dialog, AlertDialog |
| 07 | Panel reveal | open 400 / close 350, translateY 100, blur 2, smooth-out | bottom Drawer content, sidebar panel |
| 08 | Page side-by-side | 250 slide + 250 fade, distance 8, blur 3, page 1 exits left, page 2 exits right | page change (drawer item to page) |
| 09 | Icon swap | 250, blur 2, start scale .25, ease-in-out | icon changes that are not morphable |
| 10 | Success check | opacity 500, rotate from 80deg 500, y-bob 40 px 500 (bounce 0.34,1.35,0.64,1), blur from 10 px 500, path draw 500 delay 80 | task done, copy done, toast success |
| 11 | Avatar group hover | lift -4, 320 ms, scale 1.05, falloff .45, return bounce-strong | agent avatars (optional) |
| 12 | Error shake | +6/-6/+4/0, segments 80/60/80/60, revert hold 3000 then 280 | invalid pairing code, rejected input |
| 13 | Input clear dissolve | total 1000, out 400 fly 12, in 400, blur 2, glow delay 50 peak .15 opacity .42 | composer clear / send handoff |
| 14 | Skeleton reveal | pulse 1000 min .5; reveal 400 blur 2 ease-in-out | loading charts, lists |
| 15 | Shimmer text | 2000 linear, band 400%, base #7c7c7c, highlight #0d0d0d | "Thinking", live transcript pending words |
| 16 | Tabs sliding | 250 smooth-out | Tabs, ToggleGroup pill |
| 17 | Tooltip | in 150 (scale .98, delay 80), out 50, travel between triggers 160 | chart tooltip, HoverCard preview |
| 18 | Texts reveal | 500, distance 12, stagger 40, blur 3 | hero greeting, empty states, drawer first open |
| 19 | Card hover tilt | perspective 1000, follow 400, return 1000, glare .32 | not used (no pointer) |
| 20 | Plus to menu morph | open 350 / close 250, ease `(0.34,1.25,0.64,1)` open, smooth-out close, radius 40 to 20, slide 40, rotate 45deg, scale .97, blur 2, fade 200 | attach (+) button becomes the attach menu |
| 21 | Accordion | 250 expand/collapse, chevron 250, inner blur 2 | citation list, history groups, settings groups |
| 22 | Toast | open 350 / close 250, distance 16, blur 2, scale .97 | Sonner toast |
| 23 | Like button | fill 150, pop 350 `(0.34,1.96,0.64,1)`, 8-ish particles 600, dist 20, size 2.5 | not used (no likes) |
| 24 | Learn-more hover | shift 2, spread 8deg, 350 | not used (touch) |
| 25 | Checkbox check | box 150, draw 350, uncheck 150 | Checkbox (task select, consent) |
| 26 | Spinning counter | step 130, stagger 90, ease `(0.35,-0.02,0.43,1)`, land 740 peak 1.03 | milestone counts only |
| 27 | Toggle | 350, travel 14.66 px, ease `(0.34,1.35,0.64,1)`, overshoot 1/0 px | Switch (already ported) |
| 28 | Thinking states | hold 2000, swap 150, gap 50, distance 8, blur 2, shimmer 2000 | Ask "Searching memory / Reading 3 notes / Writing" |
| 29 | Reasoning stream | step 500, hold 840, 2 lines, fade 28 | agent task live log |
| 30 | Streaming text | word gap 60, fade 350, blur 1 | Ask answer streaming in |
| 31 | Matrix dot loader | cycle 1200, base #d9d9d9, active #85858f | loader for Ask pending (zen alternative) |
| 32 | Banner stacking | open 350 / close 250, rise 60, scale .97, peek 12, depth scale .06, fade .4, blur 1/2 | stacked toasts (we cap at 1; optional) |
| 33 | Text morph | (file present, values in `33-text-morph.md`) | word/label morph |
| 34 | Text swap soft | (file present) | quiet label change |
| 35 | Donut chart | segment morph with `--chart-morph-dur/ease`, corner 2 px, even gaps | donut/tick donut data change |
| 36 | Number subtle change | 455, distance .14em, blur .042em | live counters (pending count, memory count) |
| 37 | To-do reorder | shift 220, lift 180, drop 260, lift 1.02, tilt .6deg, gap 6 | task queue reorder |
| 38 | Magnetic slider | snap 380 `(0.34,1.45,0.64,1)`, grab 180, grab scale 1.06 | Slider (trust level T0-T3 steps) |

Free vs Pro: `docs/design/visual/motion-spec.md` already records which transitions-dev items are Pro (not to be ported). The 38 files above are what the published skill contains; before implementing any item re-check it against that Pro list. Values for 33 and 34 were not re-read in this pass.

### 2.4 Compare to `Motion/Motion.swift` (what we have)

| Have | Gap |
| --- | --- |
| Durations `fast .15, base .25, medium .35, slow .4, slower .5, stagger .04` | names differ from web (`quick/fast/medium/slow/very-slow`): `Motion.fast` = web quick (150), `Motion.base` = web fast (250). **Rename or alias** to avoid mis-porting. Missing `micro` 80. |
| `smoothOut`, `bounce`, snappy/smooth/bouncy springs, `lift` | missing `easeInOut`, `easeOut`, `bounceStrong (0.34,3.85,0.64,1)`, `morphOpen (0.34,1.25,0.64,1)`, `toggle (0.34,1.35,0.64,1)` as named tokens, `reel`, `magneticSnap (0.34,1.45,0.64,1)` |
| `blurSm/Md/Lg` | missing distance tokens (4/6/8/12/30) and scale tokens (.96/.97/.98/.99) |
| `BlurFadeModifier` (`blurFade`, `popIn` scale .96) | no dropdown variant (pre .97, close .99, origin-aware anchor), no modal close asymmetry, anchor hard-coded `.top` |
| `ShakeEffect` (6/-6/4, 280 ms) correct | missing revert-to-neutral (hold 3000 then 280) |
| `AnimatedCheck` (path draw 500, delay 80) | missing opacity, rotate from 80deg, y-bob 40, blur from 10 (full Success check 10) |
| `PulseDot` (1 s easeInOut, 0.35 floor) | transitions.dev pulse min is .5; recording dot only |
| `Motion.animate`/`.motion` reduce-motion guards | good; keep |
| Toast (asym blurFade 16/.97, 350 in / 250 out) matches 22 | |
| Switch curve matches 27 | |
| Tabs matchedGeometry 250 matches 16 | |
| none | **missing entirely:** Page side-by-side 08, Panel reveal 07 (horizontal variant), Text states swap 04, Icon swap 09, Tooltip 17, Texts reveal 18, Accordion 21, Skeleton reveal 14, Shimmer text 15, Thinking states 28, Streaming text 30, Plus-menu morph 20, Input clear 13, Number subtle 36, Donut 35, Reorder 37, Banner stacking 32, Magnetic slider 38, Checkbox 25 |

### 2.5 Mapping every Hi transition to a transitions.dev item

| Hi transition | transitions.dev item | Concrete spec for SwiftUI |
| --- | --- | --- |
| **Left drawer open/close** (new) | 07 Panel reveal (axis changed to X) + Modal scrim timing + shadcn Sheet geometry | Panel `translateX(-100%)` to 0 plus opacity .0 to 1 plus blur 2 to 0; open 400 ms, close 350 ms, smooth-out. Scrim `black/50` fade 250 in / 150 out (06 timings). **Gesture-driven:** progress follows finger 1:1; on release use `Motion.snappy` spring seeded with release velocity, and commit if progress > 0.35 or velocity > 400 pt/s. Items inside run Texts reveal 18 (40 ms stagger, 12 px, blur 3) on first open only. Not in transitions.dev: this is a composition and is documented as such. |
| Drawer trigger icon | morphicons `panel-left` to `panel-left-close` driven by `MorphIconFrame(progress:)` tied to drawer progress | |
| **Page change** (drawer item to page; Ask to Memory) | 08 Page side-by-side | 250 ms, 8 pt nudge (not full width), blur 3, outgoing exits toward lower index side, direction by sidebar order; fade 250 |
| **Message arrive** (user) | 18 Texts reveal | 500 ms, 12 pt, blur 3, stagger 40 per line |
| **Message arrive** (Hi answer, streaming) | 30 Streaming text | word gap 60 ms, fade 350, blur 1; skeleton before first word |
| **Waiting for Ask** | 28 Thinking states (+ 15 Shimmer) | status line hold 2000 ms, swap 150 + gap 50, distance 8, blur 2, shimmer 2000 ms linear muted to foreground. Reduce Motion: static text |
| **Send** (composer text to turn) | 13 Input clear dissolve + existing `Motion.lift` hand-off | composer text flies 12 pt up with blur 2 over 400 ms while the turn Texts-reveals; keep lift spring only for the matched geometry |
| **Record start/stop** | 09 Icon swap family via morphicons `mic` to `square`; recording state text via 04; recording dot pulse 14 pulse (1000 ms, min .5) | live transcript lines enter via 30 Streaming text |
| **Attach (+) open** | 20 Plus-menu morph | button box grows to menu, radius 40 to 20 (we use 22 to 14 for a 44 pt trigger), icon rotates 45deg and cross-fades, content slides 40, open 350 / close 250, ease (0.34,1.25,0.64,1) open / smooth-out close |
| **Citation expand** (list under answer) | 21 Accordion | 250 ms height, inner blur 2, chevron morph/flip 250 |
| **Citation preview** (long press on `[n]`) | 17 Tooltip / HoverCard | in 150 (scale .98, delay 80), out 50, travel between markers 160 |
| **Citation detail sheet** | 07 Panel reveal in a native sheet | native detent sheet keeps interactive dismiss; inner content blurFade |
| **Sheet / Drawer (bottom)** | 07 Panel reveal | open 400 / close 350, blur 2 |
| **Dialog / AlertDialog** | 06 Modal | open 250 / close 150, scale .96 |
| **Dropdown / Select / context actions** | 05 Menu dropdown | open 250 / close 150, scale .97 / .99, origin = trigger |
| **Toast** | 22 Toast (stack: 32) | open 350, close 250, 16 pt, blur 2, scale .97 |
| **List insert/remove** | 01 Card resize + `blurFade(2,8)` | 300 ms smooth-out layout, row fades with blur 2 |
| **Task reorder** | 37 To-do reorder | shift 220, lift 1.02, drop 260 |
| **Icon morph** | morphicons spring (snappy k420 c30) for morphable pairs; 09 Icon swap otherwise | 250 ms, scale .25 to 1, blur 2 |
| **Toggle / Switch** | 27 | already matches |
| **Tabs / segmented** | 16 | 250 ms pill slide |
| **Checkbox** | 25 | box 150, check draw 350 |
| **Task done** | 10 Success check | full composition (fix `AnimatedCheck`) |
| **Invalid input** | 12 Error shake | plus revert 3000/280 |
| **Count changes** (pending, memory) | 36 Number subtle change | 455 ms, .14em |
| **Skeletons to content** | 14 | pulse 1000, reveal 400 blur 2 |
| **Chart enter** | lieflat choreography on transitions.dev timing | first reveal 500 ms smooth-out, bars stagger 40 ms, dots 12 ms (lieflat value kept, below stagger scale), line draw via `trim` 500 ms; replay on tap; data change uses 35 Donut / 01 resize semantics |
| **Slider (trust T0-T3)** | 38 Magnetic slider | snap 380, grab scale 1.06 |
| **Notification dot** | 03 | pop 500 bounce |

Rules: all motion goes through `Motion.animate`/`.motion` so Reduce Motion degrades to instant or 150 ms fade; blur is only used on small elements (cost on iPhone 13 Pro Max); never run two spring families on one element.

---

## 3. morphicons

### 3.1 What it is
Zero-dependency (~7 KB gzip), MIT, spring-driven SVG icon morpher. **It ships no icons of its own**: icons are data (Lucide `IconNode` format or a `d` string); works with Lucide, Tabler, Heroicons, Material Symbols, Phosphor or custom paths. Our Lucide choice is exactly the documented primary path. Three usage modes: change the `icon` prop; drive `from`/`to` with `progress`; imperative `morphTo()/set()`. Props: `size`, `color`, `strokeWidth`, `absoluteStrokeWidth`, `spring` (`snappy` k420 c30 default, `smooth` k170 c26, `bouncy` k300 c14, or custom), `reducedMotion` (`never|user|always`), `label`. 24x24 grid expected (others via `fitIcon`/`svgToIcon`). Stroke default follows Lucide (2); README states no other defaults.

### 3.2 How morphing works (docs/how-it-works.md)
normalize (everything to cubic Beziers) then resample (64 arc-length points per subpath; corners kept exact, so rest state is sharp) then match (both directions, all 64 starts for closed paths; subpath counts differ: extras split off nearest, so nothing appears from nowhere) then align (closed-form Procrustes: best rotation theta and scale sigma; candidate score `error + 0.05*|theta|/pi`, so equal shapes take the shortest turn) then interpolate (rotation, scale and shape interpolated **separately**, so a rotated copy rotates instead of collapsing) with a spring `x'' = k(1-x) - c x'`; a new `morphTo` mid-flight starts from the on-screen shape and keeps velocity; at settle the exact target `d` is written. Filled icons use a lazily loaded "region" path (distance-field contours); Lucide is stroke-only so we skip it.

### 3.3 Compare to our `Icons/*` and `scripts/gen_icons.py`

| Aspect | morphicons | Ours | Gap / action |
| --- | --- | --- | --- |
| Icon source | Lucide data | Lucide 1.85.0 (ISC) lowered to cubic subpaths by `gen_icons.py`, 86 constants in `LucideIcons.swift` | fine; expand list (3.5) |
| Resample | 64 pts, corner-anchored, Gauss-Legendre length | 64 pts uniform (no corner anchoring) | only visible mid-flight; low priority; add corner anchors to avoid rounded corners during morph |
| Pairing | min-cost surjection (centroid + length), exhaustive up to 8 | proportional index repeat | **fix** for multi-subpath pairs (mic, settings, loader); cost-based pairing |
| Align | Procrustes rotation + scale, shortest turn | best start/direction by squared distance only | **add** `theta`/`sigma` pre-alignment; needed for chevron rotation, arrow rotation, panel-left to panel-left-close |
| Interpolate | rot/scale/shape separate | linear per point | follows from above |
| Interrupt | rebases from current shape, keeps velocity | rebases from flight points, velocity reset | add velocity carry |
| Spring | k/c presets | same k/c mapped to `Animation.spring` equivalents for `Motion`, and integrated manually inside `MorphIcon.run` | OK |
| Progress mode | `from/to/progress` | `MorphIconFrame(from:to:progress:)` | OK; **use it for gesture-driven morphs** (drawer trigger) |
| Fill icons | region chunk | not ported | not needed |
| Reduced motion | `reducedMotion` | `accessibilityReduceMotion` swap | OK |
| Stroke | `strokeWidth`, `absoluteStrokeWidth` | `weight` (default 2, scaled by size/24) | add `absoluteStrokeWidth` option so small icons keep 1.5 pt |
| Usage | everywhere | **4 call sites only**; most icons are static `Icon(...)` | route every stateful icon through `MorphIcon` (3.6) |

### 3.4 Names: Lucide names we must have
Existing 86 are in `LucideIcons.swift` (nav, capture, status, content, privacy, devices; see `gen_icons.py` list). **Missing and needed for v4** (add to `ICONS`, Lucide names): `panel-left`, `panel-left-close`, `menu`, `list-checks`, `list-todo`, `inbox`, `languages`, `globe`, `quote`, `book-open-text`, `file-search`, `external-link`, `corner-down-left`, `undo-2`, `chevrons-up-down`, `check-check`, `circle-x`, `ban`, `hourglass`, `timer`, `cloud-off`, `database`, `hard-drive`, `paperclip`, `image-plus`, `shield-alert`, `fingerprint-pattern`, `square-dashed`, `calendar-days`, `calendar-check`, `history` (have), `message-square-text`, `sliders-horizontal` (have as `sliders`), `x` (have), `arrow-down-to-line`, `gauge`, `chart-no-axes-column`, `chart-line`, `table-2`, `rows-3`, `audio-waveform`, `smile` (have; used for the ANet smiley placeholder only, the real logo is the brand asset).
`panelRight` exists from v3 and should be dropped in favour of `panel-left`.

### 3.5 Icon inventory for Hi with names, and which morph

| Where | Icon (Lucide name) | Morph pair (spring) |
| --- | --- | --- |
| Sidebar trigger | `panel-left` | `panel-left` to `panel-left-close` (smooth), progress-driven by drawer drag |
| Attach button | `plus` | `plus` to `x` (snappy); with Plus-menu morph 20 |
| Mic button | `mic` | `mic` to `square` (recording stop, snappy); `mic` to `mic-off` (permission denied) |
| Send / Ask button | `arrow-up` | `arrow-up` to `loader` (pending, spinning) to `check` (done, 800 ms) to `arrow-up` |
| Stop generating | `square` | from `arrow-up` |
| Search | `search` | `search` to `x` when text present (clear) |
| Accordion / Collapsible | `chevron-down` | `chevron-down` to `chevron-up` (needs Procrustes: rotation) |
| List row disclosure | `chevron-right` | `chevron-right` to `chevron-down` (rotation) |
| Copy | `copy` | `copy` to `check` then back after 1.5 s |
| Visibility | `eye` | `eye` to `eye-off` |
| Lock / trust | `lock` | `lock` to `lock-open` on trust change |
| Connectivity | `wifi` | `wifi` to `wifi-off` |
| Play inline audio | `play` | `play` to `pause` |
| Theme | `sun` | `sun` to `moon` |
| Task state | `circle-dashed` (queued) | to `loader-circle` (running) to `circle-check` (done) / `circle-alert` (failed) |
| Privacy line | `shield-check` | `shield-check` to `shield-alert` when something could not be redacted |
| Source/citation | `quote` / `file-text` / `image` / `mic` by kind | static |
| Capture verbs | `audio-lines`, `screen-share`, `camera`, `scan-text`, `clipboard-paste`, `pen-line`, `link`, `image-plus` | static in menu; item icon enters with menu stagger |
| Status / feedback | `circle-check`, `circle-alert`, `triangle-alert`, `info` | via toast, with Success check 10 |
| Settings groups | `settings`, `languages`, `shield-check`, `bot`, `database`, `key-round` | static |
| Language switch | none (text) | text swap 04 |
| Delete / share | `trash-2`, `share-2` | static |

No emoji anywhere (copy, toast, empty states, menus). The ANet smiley is the logo image, not an emoji and not an icon-font glyph. Lint rule proposal: `scripts/lint-copy.sh` rejects code points in the Emoji_Presentation set (already exists; extend to cover `.xcstrings`).

---

## 4. shadcn/ui (new-york-v4) audit

### 4.1 Components relevant to a phone app, with anatomy/tokens and our status
Token baseline: `--radius: 0.625rem` (10 pt) with sm 6 / md 8 / lg 10 / xl 14; neutral palette already in `Theme/Tokens.swift`; focus `ring-[3px] ring-ring/50`; disabled opacity .5; text-sm default; Geist.

| Component | Anatomy / tokens (registry unless noted) | In HiDesign | Fidelity / action |
| --- | --- | --- | --- |
| Button | variants default/destructive/outline/secondary/ghost/link; sizes default h-9 px-4, sm h-8 px-3, lg h-10 px-6, icon size-9, icon-sm size-8, icon-lg size-10; rounded-md; text-sm medium; outline = border + shadow-xs, dark `bg-input/30` | `ShButton` + `ShButtonStyle` | Good. **Fix:** remove `brand` variant (red) from public API; add `icon-lg` (40) and `shape: .pill` override for round send/mic; outline lacks `shadow-xs`; add `loading` (Spinner) state |
| ButtonGroup (new) | joined buttons, shared border, `ButtonGroupSeparator` | no | add (language switch, trust T-levels) |
| Badge | `rounded-md border px-2 py-0.5 text-xs font-medium w-fit gap-1`, svg size-3; variants default/secondary/destructive/outline | `ShBadge` | **Fix:** `Capsule` to `RoundedRectangle(sm 6)` (v4 is rounded-md); remove `brand` |
| Card | `rounded-xl border bg-card py-6 shadow-sm gap-6`; Header (grid, gap-2, `CardAction`), Title (semibold leading-none), Description (muted sm), Content px-6, Footer px-6 | `ShCard`, `ShCardHeader` | Partial. Add `ShCardTitle/Description/Content/Footer/Action`; current header is title+description only |
| Item (new) | `ItemGroup > Item(variant default/outline/muted, size default/sm/xs) > ItemMedia(variant default/icon/image), ItemContent > ItemTitle + ItemDescription, ItemActions`, `ItemHeader/Footer`, `ItemSeparator`; icon media `size-8 rounded-sm border bg-muted` (registry, re-verify); title text-sm medium; description sm muted line-clamp-2 | `ShRow` (approximation) | **Rebuild `ShRow` as `ShItem` family**; this is Hi's main list/row primitive (sheet, settings, task, agent, citation, memory) |
| Empty (new) | `Empty > EmptyHeader > EmptyMedia(variant default/icon) + EmptyTitle + EmptyDescription; EmptyContent` (fetched) ; registry: p-6 md:p-12, gap-6, text-balance, optional border-dashed, icon media size-10 rounded-lg bg-muted with size-6 icon, title text-lg medium tracking-tight | `ShEmpty` | Close but different metrics (title 16 vs 18, padding 32, no content slot). **Fix:** add `EmptyContent` slot and variant outline (dashed) |
| Separator | 1 px `bg-border`, horizontal/vertical | `ShSeparator` | OK |
| Sheet | `SheetContent side top/right/bottom/left`, `w-3/4 sm:max-w-sm` (mobile 3/4 of width capped at 24 rem), `border-l/r`, `shadow-lg`, overlay `bg-black/50`, header/footer `p-4 gap-1.5`, close `X` top-4 right-4 size-4 opacity-70; transition open 500 / close 300 slide (registry, re-verify) | only bottom via native `.presentationDetents` (`shSheet`) | **Add `ShSheet(side:)`** custom overlay container (left/right) with interactive drag; bottom stays native |
| Drawer (vaul) | bottom, `rounded-t-lg border-t`, handle `h-2 w-[100px] rounded-full bg-muted` mt-4, `DrawerHeader/Footer p-4`, overlay black/50 | `shSheet` (native handle) | OK in spirit. **Fix:** custom handle 100x8 muted if we replace native indicator; footer slot pattern |
| Dialog / AlertDialog | `max-w-lg rounded-lg border p-6 shadow-lg gap-4`, overlay black/50, close X; AlertDialog has no X, Cancel + Action buttons | `shDialog` | Dialog OK. **Add `shAlertDialog`** (confirm forget memory, deny high-risk approval) |
| Sidebar | fetched: `SidebarProvider`, `Sidebar(side, variant sidebar/floating/inset, collapsible offcanvas/icon/none)`, `SidebarInset`, Header/Content/Footer/Group(+Label,Action,Content)/Menu/MenuItem/MenuButton(isActive)/MenuAction/MenuBadge/MenuSkeleton/MenuSub*/Rail/Trigger; widths 16 rem desktop, **18 rem mobile (288 pt)**; mobile renders inside `Sheet`; `useSidebar` `{state, open, setOpen, openMobile, setOpenMobile, isMobile, toggleSidebar}`; shortcut Cmd/Ctrl+B; tokens `--sidebar` `#FAFAFA` light / `#171717` dark, `--sidebar-accent` `#F5F5F5` / `#262626`, `--sidebar-border`, `--sidebar-ring`. MenuButton (registry): h-8, text-sm, gap-2, icon size-4, active `bg-sidebar-accent font-medium` | **no** | **Add** `ShSidebar*` family (section 4.4) plus `--sidebar-*` tokens (note `--sidebar-primary` dark is blue in stock; override to neutral) |
| Tabs | list `h-9 rounded-lg bg-muted p-[3px]`; trigger `rounded-md px-2 py-1 text-sm medium`, active `bg-background shadow-sm dark:bg-input/30`; optional line variant | `ShTabs` | Good; add `line` variant and swipe between pages |
| Command | `CommandInput` (search icon, h-9), `CommandList`, `CommandGroup` (heading xs muted), `CommandItem` (px-2 py-1.5 rounded-sm), `CommandEmpty` (py-6 center), `CommandShortcut`, `CommandDialog` | `ShRow` only | **Add `ShCommand`** (Memory search, "ask or find" palette) |
| Input / Textarea | h-9 px-3 py-1 `rounded-md border-input shadow-xs`, text-base mobile, textarea min-h-16, invalid ring destructive/20-40 | `ShInput`, `shField` | Good. Add `InputGroup` (addon start/end, block-end) for composer |
| InputGroup (new) | `InputGroup > InputGroupInput/Textarea + InputGroupAddon(align inline-start/end, block-start/end) + InputGroupButton/Text` | no | **Add** (composer, search) |
| Field (new) | `FieldSet, FieldGroup, Field(orientation vertical/horizontal), FieldLabel, FieldDescription, FieldError, FieldSeparator, FieldLegend` | `ShLabel` only | **Add** for Settings |
| Label | text-sm medium leading-none gap-2 | `ShLabel` | OK |
| Switch | 32 x 18.4 (h-[1.15rem] w-8), thumb size-4 | `ShSwitchStyle` | OK, matches 27 motion |
| Checkbox | size-4 rounded-[4px] border shadow-xs, checked `bg-primary` | no | **Add** (consent, task select) with 25 motion |
| Radio Group | size-4 circle, dot size-2 | no | add (trust level alternative, language radio) |
| Toggle / ToggleGroup | Toggle h-9 min-w-9 px-2 rounded-md, `on` = `bg-accent`; outline variant (border); sizes sm h-8, lg h-10; group joined | no | **Add** (selectable chips, language switch, trust T0-T3) |
| Select | trigger h-9 `rounded-md border-input px-3` + chevron-down size-4 opacity-50; content `popover rounded-md border shadow-md p-1`, item `py-1.5 pl-2 pr-8 rounded-sm` with check right | native `Picker` in places | **Add `ShSelect`** (popover menu with 05 dropdown motion) |
| Dropdown Menu / Context Menu | content `min-w-[8rem] p-1 rounded-md border shadow-md`; item `px-2 py-1.5 text-sm rounded-sm gap-2`, icon size-4 muted; label, separator, shortcut (xs muted), destructive variant, checkbox/radio items, sub menus | native `.contextMenu`, custom `AttachMenu` | **Add `ShDropdownMenu`** and use for turn actions (long-press), attach (+ morph 20), overflow |
| Popover / HoverCard | popover `w-72 rounded-md border p-4 shadow-md`; HoverCard `w-64` same | no | add (citation preview on long press) |
| Tooltip | `bg-foreground text-background px-3 py-1.5 text-xs rounded-md`, arrow size-2.5 | no | add (chart value tooltip; on touch behaves as long-press popover) |
| Collapsible / Accordion | trigger `py-4 text-sm font-medium`, chevron-down size-4 muted rotates 180, item `border-b`, content `pb-4 text-sm` | no | **Add** (citations, history, settings groups) with 21 motion |
| Skeleton | `bg-accent animate-pulse rounded-md` | `ShSkeleton` | OK |
| Spinner (new) | Loader size-4 animate-spin | `spinning()` modifier | wrap as `ShSpinner` |
| Progress | `h-2 rounded-full bg-primary/20`, indicator `bg-primary` | no | add; lieflat Tick Gauge is the preferred skin |
| Slider | track h-1.5 rounded-full, range primary, thumb size-4 border | no | add with 38 |
| Sonner (Toast) | w-356 p-4 radius md/lg, popover bg, border, shadow-lg, icons success/info/warning/error/loader, action + cancel buttons, close button | `Toaster`, `ToastView` | Good base. **Add** action/cancel button, loader (promise) state, swipe-to-dismiss, optional stack (32) |
| Alert | grid icon + `AlertTitle` + `AlertDescription`, `rounded-lg border px-4 py-3 text-sm`, destructive variant | `ShAlert` | OK |
| Avatar | size-8 rounded-full, `AvatarFallback bg-muted`, group `-space-x-2 ring-2 ring-background` | `ShAvatar` | add `AvatarGroup` |
| Table | see 1.7; `TableHead h-10 px-2 font-medium`, `TableCell p-2`, `border-b`, hover `bg-muted/50`, selected `bg-muted`, caption muted sm | no | **Add `ShTable`** |
| Chart | `ChartContainer(config)`, `ChartTooltip(Content: indicator dot/line/dashed, hideLabel)`, `ChartLegend(Content)`, `--chart-1..5` (stock values are colorful: `--chart-1` `oklch(0.646 0.222 41.116)` etc. — **we override to the grey ladder**), grid vertical=false, axis no lines, `tickMargin 10`, bar radius 4, `accessibilityLayer` | no | **Add `ShChart`** wrapper over Swift Charts (section 1) |
| Calendar / Date picker | day-picker cell size-8 (registry), selected `bg-primary`, today `bg-accent`, nav ghost icon buttons; Date Picker = Popover/Drawer + Calendar | native `DatePicker` in `MemoryTab` | **Add `ShCalendar`** in Drawer; decorate days with memory dots |
| Input OTP | slots h-9 w-9 `border-y border-r first:rounded-l-md`, active ring | no | add (pairing code if numeric) |
| Breadcrumb | `ol gap-1.5 text-sm muted`, separator chevron-right size-3.5, page `text-foreground` | no | optional (Memory > Day > Entry in sheet header) |
| Kbd | h-5 min-w-5 rounded-sm bg-muted text-xs medium | `ShKbd` | OK (iPad keyboard hints only) |
| Scroll Area | custom thin scrollbar | n/a | native `ScrollView` is the sanctioned exception |
| Carousel | embla, `CarouselItem basis-full`, prev/next outline icon buttons | n/a | `ScrollView` paging for photo sets |
| Aspect Ratio | ratio box | n/a | `.aspectRatio` |
| Typography | `blockquote border-l-2 pl-6 italic`, `p leading-7`, `small text-sm font-medium leading-none`, `muted text-sm text-muted-foreground` | partly `HiTurnText` | adopt blockquote style for citation excerpts |
| Resizable, Menubar, NavigationMenu, Pagination, Form (react-hook-form), Direction | desktop-only or web-only | n/a | not used |

### 4.2 Native-by-necessity exceptions (documented, finite)
System permission prompts, `PhotosPicker`, `SCContentSharingPicker`, share sheet, keyboard and text selection/loupe, `ScrollView` physics and swipe-back, Live Activity/Dynamic Island, widgets. Everything else is a shadcn component. The existing `.contextMenu` and native `DatePicker`/`Picker`/`Menu` are NOT exceptions and must be replaced.

### 4.3 Table: EVERY Hi UI element mapped to a shadcn component and variant

| # | Hi UI element | shadcn component + variant | Status in HiDesign | Action |
| --- | --- | --- | --- | --- |
| 1 | Page background / scroll container | `SidebarInset` + native scroll, `bg-background` | `ShScreen` | wrap in `ShSidebarProvider` |
| 2 | Composer container | `InputGroup` (block-end addon) + `Textarea`, radius xl, `shadow-xs`, focus ring | custom `ComposerField` | add `ShInputGroup` |
| 3 | Mic button | `Button` `ghost` `icon-lg` pill; idle `mic`, recording = `outline` + recording dot (brand red allowed) + `square` morph | custom `MicButton` | restyle onto `ShButton` |
| 4 | Send / Ask | `Button` `default` `icon` pill; `arrow-up` to `loader` to `check` morph | custom | restyle |
| 5 | Attach trigger | `Button` `ghost` `icon` + Plus-menu morph 20 | custom `AttachMenu` | restyle |
| 6 | Attach menu | `DropdownMenu` (items with icon, `DropdownMenuLabel`, `Separator`) | custom | add `ShDropdownMenu` |
| 7 | Intent line / suggestion chips | `Toggle` `outline` `sm` (selectable) or `Button` `outline` `sm` (tap-once) | custom `IntentLine`, `LangChip` | replace |
| 8 | Left sidebar / drawer | `Sidebar` side `left`, `collapsible="offcanvas"`, mobile = `Sheet` side `left` 18 rem | none (v3 right strip `StripView`) | **add**; delete right strip |
| 9 | Sidebar header (logo, new note, search) | `SidebarHeader` + `SidebarMenuButton` size lg + `Button` ghost `icon-sm` | none | add |
| 10 | Nav items (Home, Memory, Tasks, Agents, Settings) | `SidebarMenu > SidebarMenuItem > SidebarMenuButton(isActive)` + icon size-4 | `StripTabRow` (text 24 pt) | replace |
| 11 | Count / pending numbers | `SidebarMenuBadge` (number, subtle change 36) | `ShCountBadge` | adapt |
| 12 | Unread / waiting dot | custom `ShDot` (brand red, 8 pt; allowed exception) | `PulseDotAdapter` | keep, rename |
| 13 | Sidebar footer (language, pairing status, settings) | `SidebarFooter` + `ButtonGroup` (EN / 中文) + `Item` size xs | `LanguageRow` | replace |
| 14 | Sidebar trigger | `SidebarTrigger` = `Button` `ghost` `icon-sm`, `panel-left` morph | none | add |
| 15 | Settings screen | `Field/FieldGroup/FieldSet` + `ItemGroup(outline)` per group | `ShScreen`, `ShRow` | add Field |
| 16 | Settings toggle row | `Item` (default) with `ItemActions` = `Switch` | `ShRow` + `ShSwitchStyle` | rebuild on Item |
| 17 | Settings choice (speech language, model) | `Select` (popover) or `ToggleGroup` when 2-3 options | native `Picker` | add `ShSelect` |
| 18 | Settings value rows | `Table` 2 columns (mono value) | none | add `ShTable` |
| 19 | Search memory | `Command` (inline) with `CommandInput`, groups by day, `CommandEmpty` | none | add |
| 20 | Date picker | `Drawer` + `Calendar` (selected `bg-primary`, memory dot) + `Button` `outline` trigger | native `DatePicker` | add `ShCalendar` |
| 21 | Approval block (low risk) | `Card` (outline) with `CardHeader` (title + `Badge outline` "T1"), `CardFooter` `Button default` Approve / `Button ghost` Deny | custom `ApprovalBlock` | rebuild |
| 22 | Approval block (high risk) | same + `AlertDialog` confirm or hold-to-confirm on `Button` with `Progress` ring | `HiHoldToConfirm` | keep gesture, shadcn chrome |
| 23 | Approval expired / resolved | `Badge secondary` + muted `Item` | custom | rebuild |
| 24 | Trust level T0-T3 picker | `ToggleGroup` single `outline` (4 items) + `Slider` alt (38) | custom `TrustList`, `TrustPickerView` | replace |
| 25 | Task draft / queued / running / done / failed | `Item` (outline) + `ItemMedia icon` (state-morph) + `Badge` (queued outline, running secondary + Spinner, done default, failed destructive) | custom | rebuild |
| 26 | Task steps | `Collapsible` + `ItemGroup` of `Item size=xs` + `ItemSeparator`; progress `Progress` or Tick Gauge | custom | rebuild |
| 27 | Agent row | `Item` + `Avatar` (bot icon fallback) + `Badge outline` trust | `AgentsTab` custom | rebuild |
| 28 | Agent detail | `Drawer` + `Table` (settings, last seen) | none | add |
| 29 | Inline citation marker `[n]` | `Badge outline` compact (h-4 min-w-4 px-1 text-[10px], rounded-sm) as `HoverCardTrigger` | `HiTurnText` underlined text | replace |
| 30 | Citation list under answer | `Collapsible` trigger = `Button ghost sm` "3 sources" + chevron morph; content = `ItemGroup` of `Item size=sm variant=outline` (index in `Kbd`-style square, title, `ItemDescription` excerpt line-clamp-2, date mono) | custom caption links | rebuild |
| 31 | Citation detail | `Drawer` with `Card`, blockquote (`border-l-2 pl-4`), `Badge` kind, `Separator`, `Button outline` "Open original" | `.sheet(item: citation)` custom | rebuild |
| 32 | Privacy line under Ask | `Collapsible` text-xs muted + `shield-check`; content `Table` (what was sent) + `Badge` counts | `PrivacyLineView` | rebuild |
| 33 | Day marker | `Separator` with centered `small` label | `DayMarker` | adapt |
| 34 | Turn text (user/Hi) | Typography (`p leading-7`), no bubble; Hi answer inside no Card (zen) | `HiTurnText` | keep typography, drop custom actions |
| 35 | Turn actions (copy, share, retry, delete) | `DropdownMenu` (long-press) + inline `Button ghost icon-sm` row for primary two | native `.contextMenu` | replace |
| 36 | Live transcript | Typography muted + Shimmer 15 on last word | `LiveTranscriptView` | restyle |
| 37 | Waiting / thinking line | Shimmer text 15 + Thinking states 28 | `WaitingLine` | restyle |
| 38 | Waveform / level | custom Canvas, lieflat barcode skin (documented non-shadcn exception) | `HiWaveform`, `LevelLine` | restyle |
| 39 | Photo / screenshot thumbs | `AspectRatio` + rounded-md image + `Badge` count; set view = `Carousel` | `ThumbGrid`, `FramedThumb` | adapt |
| 40 | Empty states | `Empty` + `EmptyMedia icon` + `EmptyContent` Button | `ShEmpty` | fix |
| 41 | Toasts | Sonner (`Toaster`) kinds normal/success/error/info/loading + action | `Toaster` | extend |
| 42 | Confirm destructive (forget memory) | `AlertDialog` | none | add |
| 43 | Info/Error notice (offline, key missing) | `Alert` default (never red banner per spec) with `circle-alert` | `ShAlert` | OK |
| 44 | Pairing code | `InputOTP` + `Button` | `PairingSheet` custom | add |
| 45 | Pairing sheet | `Drawer` | `.sheet` | wrap |
| 46 | Result / select-text sheet | `Drawer` | `.sheet` | wrap |
| 47 | Loading placeholders | `Skeleton` + reveal 14 | `ShSkeleton` | OK |
| 48 | Charts | `Chart` (ChartContainer, tooltip, legend) in lieflat skin | none | add |
| 49 | Tables | `Table` in lieflat skin | none | add |
| 50 | Language chip / switch | `ToggleGroup` outline sm (EN | 中文) | `LangChip` | replace |
| 51 | Hardware-key hints (iPad) | `Kbd` | `ShKbd` | OK |
| 52 | Section labels | `SidebarGroupLabel` / `ShSectionLabel` (xs medium muted) | `ShSectionLabel` | OK |
| 53 | Link-style action (previously underlined text) | `Button` `link` or `ghost sm` | `TextAction` | **delete `TextAction`** (owner called text-only UX ugly) |
| 54 | Hold-word / hold-to-talk visual | custom overlay (exception) | `HoldWord` | restyle |

### 4.4 shadcn Sidebar to serve "swipe right = menu on the left"
- **Pattern:** `SidebarProvider` at the root, `Sidebar side="left" collapsible="offcanvas"`; on mobile (`isMobile`, always true on iPhone) the sidebar is not a column but a **`Sheet` side left, 18 rem = 288 pt wide** (`SIDEBAR_WIDTH_MOBILE`) containing the same `SidebarHeader/Content/Footer`. `SidebarInset` is the Thread. `openMobile/setOpenMobile/toggleSidebar` is the state API; `SidebarTrigger` is a `ghost icon-sm` Button with `panel-left`.
- **Gesture (our addition, shadcn has none):** a left-edge pan (start zone 24 pt from the leading edge, past 10 pt horizontal travel before vertical, ignored while composer text is focused and during mic hold) drags the Sheet in 1:1 (`translateX = -288 + dx`), scrim `black/50 * progress`, trigger icon morph by `progress`. Drag the open drawer left or tap the scrim to close. Commit threshold 0.35 or velocity 400 pt/s, release spring `Motion.snappy` seeded with velocity.
- **Conflict handling:** inside pushed pages iOS's own swipe-back owns the left edge (`SwipeBackEnabler` in `ShScreen`); the drawer only opens from the root (Thread) where there is nothing to pop. This removes v3's right-side strip entirely (swipe-left no longer does anything at the root; reserved for later).
- **Content:** `SidebarHeader` (smiley logo, wordmark "Hi", New note, Search `Command`), `SidebarGroup` "Now" (Tasks with pending badge + unread dot, Approvals), `SidebarGroup` "Memory" (Today, Calendar, Search), `SidebarGroup` "Agents", `SidebarFooter` (Settings, language ButtonGroup, pairing status `Item` xs). Active item `isActive` = `bg-sidebar-accent font-medium`; everything else muted foreground. Items are `h-8` visually, 44 pt hit target.
- **Zen rule:** drawer shows navigation only; no history lists in it. History lives inside the Memory page, collapsed by day with Accordion 21.
- **Tokens to add:** `--sidebar` `#FAFAFA`/`#171717`, `--sidebar-foreground`, `--sidebar-accent` `#F5F5F5`/`#262626`, `--sidebar-border`, `--sidebar-ring`; `--sidebar-primary` stays neutral (stock dark is blue and violates our palette).
- **Not copied from web:** `Rail`, `collapsible=icon`, Cmd+B (keep only for iPad keyboards), cookie persistence of open state (not meaningful on mobile).

---

## 5. Gaps to close (ordered backlog, design-only)

| P | Item | Why |
| --- | --- | --- |
| P0 | Remove `brand` variants from `ShButton`/`ShBadge`; add `ShDot` for brand-red dots | hard rule |
| P0 | `ShSheet(side:)` + `ShSidebar*` + edge-pan gesture + `panel-left` morph | owner's main ask |
| P0 | `ShItem` family (replace `ShRow`), `ShCollapsible/Accordion`, `ShDropdownMenu`, `ShHoverCard`, `ShBadge` rounded-md | citations, lists, menus |
| P0 | Replace `TextAction`/`StripTabRow`/custom approval, task, trust UI with shadcn compositions | "strictly shadcn" |
| P1 | `ShInputGroup`, `ShToggle(Group)`, `ShSelect`, `ShCommand`, `ShCalendar`, `ShAlertDialog`, `ShCheckbox`, `ShProgress`, `ShField`, `ShInputOTP`, `ShSpinner` | settings, search, pairing |
| P1 | `Motion` rename/alias + missing tokens + Page, Panel-X, Dropdown, Tooltip, Texts reveal, Accordion, Streaming, Thinking, Shimmer, Icon swap, Success check completion, Error-shake revert | transitions.dev coverage |
| P1 | `MorphIcon`: Procrustes align, cost-based pairing, corner anchors, velocity carry, `absoluteStrokeWidth`; add the missing icons (3.4); route all stateful icons through `MorphIcon` | morphicons fidelity |
| P2 | `HiChart` tokens + `ShChart`, `ShTable`, Rung Bars, Hairline Line, Tick Gauge, Dot Waffle, Heat Calendar; charts at places 1-19 | lieflat |
| P2 | Restyle waveform/level meter as barcode ticks | one aesthetic |
| P2 | Decide licensing posture for lieflat-charts (PolyForm Noncommercial) and add notice | legal |

Open decisions for the owner (one batch): (a) accept grey-only charts (no Porcelain Blue/Palm Green)? (b) keep the Hi answer as plain typography (no Card) with sources collapsed under it? (c) drawer overlay (shadcn Sheet, content static) vs push (content slides right as in many iOS apps)? Recommended: overlay, to match shadcn and avoid re-layout of the Thread.
