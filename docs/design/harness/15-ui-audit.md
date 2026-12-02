# 15 - UI audit: "Is it really the new design style?" and "Do the icons follow a standard?"

Date 2026-12-02. Scope: docs + shipped code + screenshots. No code was changed. Write-up in English; owner question is quoted at the end of section 0.
Spec under test: `docs/design/ux-v4/00-spec.md` (v4 "One thing at a time"), `20-contract.md`. Code read: `App/Sources/{Home,Menu,Pages}/**`, `Packages/HiDesign/Sources/HiDesign/**`.
Screenshots viewed (all cited ones were opened): `artifacts/device.png` (owner phone, 1125x2436 = 375 pt wide), `artifacts/ux-v4/mine/menu-open.en.light.png`, `artifacts/ux-v4/polish/{ask-done,approval-low,recording-live,ask-sources-open}.en.light.png`, `artifacts/ux-v4/final/{page-settings,attach-menu,page-memory,page-agents,first-run}.en.light.png`, and three fresh shots taken on sim "ANetHi V4" (iPhone 13 Pro Max, 428 pt) into `artifacts/ux-v4/audit/`: `typing-keyboard-3lines.zh.light.png`, `approval-low.en.light.png`, `page-settings.en.light.png`.
Caveat: `artifacts/ux-v4/final/*` pages show a 16 pt content gutter, current code uses 24 (`HomeMetrics.gutter`, e.g. `MemoryPage.swift:35`). `final/` is stale for gutters; `audit/` and `polish/` match HEAD.

## 0. Verdict (short)

1. Is the interaction in the new style? Structurally yes (Stage + one Trace + Composer, left sidebar, sibling pages, Sh* everywhere; `scripts/lint-ui.sh` passes). Visually and in feel, only partly. The shipped result reads as "shadcn components arranged on v3 layout rules" rather than "Fukasawa without thought". The concrete reasons: (a) the composer wastes a third of its width so Chinese cannot fill a line (F1); (b) chrome is dimmed while typing (spec removed dimming); (c) the Home approval screen shows 6 interactive things; (d) three different gutters/positions for the same trigger; (e) text-only Deny/Edit/Undo beside filled buttons; (f) a red raster logo in a monochrome UI; (g) a resting-state rendering bug in the menu trigger icon (dot inside the panel glyph, F9/I1).
2. Do the icons follow a design standard? No. All icons are Lucide path data (good, no SF Symbols, `Image(systemName:)` count = 0) but there is no size/stroke/colour standard: stroke is `weight * size / 24` (so a "weight 2" icon is 0.83 pt at 10 pt, 1.33 at 16, 1.67 at 20, 2.33 at 28), sizes 10/11/12/14/16/20/24/28 coexist for the same role, three colour tokens are used for the same role (list rows), and the one raster/colour icon (red AnetSmile logo) is the only non-Lucide, non-template glyph. Spec 2.7 asks for `absoluteStrokeWidth 1.5 at 16`; it was never implemented (`Icon.swift`/`MorphIcon.swift`).

Owner question being answered (verbatim): "再就是交互上你确定是新设计的风格了吗？UI icon的设计规范了吗？"

## 1. Interaction deviations (spec v4 / zen principles)

Severity: S1 = owner-visible and breaks a stated principle, S2 = visible inconsistency, S3 = polish. "Spec" cites `00-spec.md` line numbers.

| # | Sev | Finding | Evidence | Spec |
|---|---|---|---|---|
| F1 | S1 | **Composer text column is far too narrow; Chinese cannot fill a line.** Composer is x 24..404 (380 pt) not 16..412 (`HomeComposer.swift:68` `.padding(.horizontal, HomeMetrics.gutter)`), then `ShInputGroup` adds 4+4 pt (`ShInputGroup.swift` body), `plus` reserves 44 pt on the left and the primary button 44 pt on the right for ALL lines (buttons are `alignment: .bottom` in an `HStack`, so the column stays empty above them), then `ShTextView` insets 8+5 each side (`ShInputGroup.swift` `hInset 8`, `lineFragmentPadding 5`). Text width = 380 - 8 - 88 - 26 = 258 pt on a 428 pt phone, 205 pt on the owner's 375 pt phone. At 17 pt that is about 15 CJK characters per line on 428 and about 12 on 375. The fresh zh screenshot `audit/typing-keyboard-3lines.zh.light.png` shows 14 glyph-widths per line with a 62 pt blank indent under the top-left and a blank column under the right button. `device.png` shows the Stage version of the same problem: "帮我查查，土豆怎么" then an orphan "做" at 32 pt. | `audit/typing-keyboard-3lines.zh.light.png`, `device.png`, `HomeComposer.swift:68`, `ShInputGroup.swift` | 154, 399 (field x 72..336 = 264, already narrow) |
| F2 | S1 | **Chrome is dimmed while typing**, which v4 explicitly removed: top bar `opacity 0.4` (`HomeStage.swift:57`), Trace `0.5` (`HomeStage.swift:80`), Stage answer 0.4 (`StageViews.swift:75`, this one is allowed). The only allowed dim is the answer (A1, line 86; v3 dimming removal, line 111). The trigger becomes grey (see `audit/typing-keyboard-3lines.zh.light.png`, trigger at top-left is grey) and its contrast falls below 3:1, so the menu is hardest to find exactly when the keyboard is up. | `HomeStage.swift:57,80` | 86, 111 |
| F3 | S1 | **Home approval shows more than one thing.** Stage sentence 32 pt + T1 badge + meta + two buttons + a Trace line ("Kept: Coffee with Mia at ten" with check icon) + composer + red dot on trigger. The Trace is a second "recent thing" competing with the question the user must answer. Spec allows the Trace in all states, but A13 and the paper rule (A11 >= 60 % paper) are violated in practice: the approval screen has 4 text sizes and 3 control styles within 300 pt. | `audit/approval-low.en.light.png` | 86-98, 1.2 |
| F4 | S1 | **Text-only button next to a filled one.** `Approve` (`ShButton default lg`) + `Deny` (`ghost lg`, `StageViews.swift:317-319`); hand-off sheet `Send` + `Edit` (`StageViews.swift:445-447`, i==0 default, rest ghost); Trace `Undo` ghost sm (`HomeStage.swift:68`). A ghost button has no shape, so the pair reads as one button plus a stray label, and the 24 pt horizontal padding of `lg` pushes `Deny` ~60 pt away from `Approve` (device.png, approval-low). Spec allows ghost for Deny but the owner reads it as unfinished. | `device.png`, `audit/approval-low.en.light.png`, `StageViews.swift:317,445` | 217 |
| F5 | S2 | **Three gutters for the same column.** Home content and composer 24 (`HomeMetrics.gutter`), pages 24 content but top bar `padding(.horizontal, 8)` so trigger glyph at x 22 vs Home x 24 (`PageHost.swift:59` vs `HomeStage.swift:55` `gutter - 14`); page titles start at x 61 (trigger 44 + 8 gap), drawers use 16 (`Drawers.swift:27,184,231`, `AgentsPage.swift:137`, `TasksPage.swift:158`); spec 2.2 says composer/top bar 16, content 24. Trigger glyph jumps 2 pt when switching Home <-> any page (visible in `page-settings` vs `ask-done`). | `HomeStage.swift:55`, `PageHost.swift:59`, `Drawers.swift:27` | 144-158 |
| F6 | S2 | **Menu trigger is not a Sh component** and has no pressed state: `ShSidebarTrigger` is a bare `Button` + `.buttonStyle(.plain)` + `MorphIconFrame` at size 20 (`ShSidebar.swift:208-222`). Spec row 2 (line 197) says `ShButton(ghost, iconSm)` + `MorphIcon`. Same for sidebar rows (`ShSidebar.swift:156-170`, `.buttonStyle(.plain)`, no press feedback). | `ShSidebar.swift:156,208` | 197, 262 |
| F7 | S2 | **Trace is wrong vs spec**: glyph is AFTER the text at 14 pt (`HomeStage.swift:95`) with a note-specific override `.note -> circle-check` (`HomeStage.swift:92`); spec 3.1 (line 381) and 2.7 (line 328) say glyph leads, 16 pt, `pen-line` for a note. A trailing check next to every "Kept" reads as a button state, and the `ask` trace shows a trailing `quote` glyph after "You asked: ..." (`ask-done`, `ask-sources-open`) which carries no meaning (decoration; the verb "You asked" already says it). | `ask-done.en.light.png`, `HomeStage.swift:92-95`, `StageOccupant.swift:31` | 328, 381 |
| F8 | S2 | **Recording shows the time twice** (Stage meta "Listening . 0:08" and mono timer inside the composer) and the level ticks are near-invisible (`recording-live.en.light.png`: 1 pt dotted line). The stop button is an outlined `square` (stroke), not a filled stop; reads as "window". | `recording-live.en.light.png`, `HomeComposer.swift:114-124` | 405 |
| F9 | S1 | **Resting trigger icon is drawn wrong.** Every screenshot shows panel-left with a dot inside it. `ShSidebarTrigger` renders `MorphIconFrame(from: .panelLeft, to: .panelLeftClose, progress: 0)`; the `to` icon has one more subpath (chevron) than `from`, `MorphPlan.aligned` pairs the extra subpath with "a single point at its own centroid" (`MorphIcon.swift` ~line 80-85), 64 identical points stroked with a round cap = a dot. Static resting frames must draw the exact Lucide (as `MorphIcon` does when `flight == nil`), `MorphIconFrame` does not. Also `MorphIconFrame` ignores `weight` (hard-coded `2 * size / 24`). | all Home and page screenshots (top-left); `MorphIcon.swift` `MorphIconFrame` | 325 |
| F10 | S2 | **Faux controls**: Memory search is a `ShInputGroup` with `.onTapGesture` (`MemoryPage.swift:50-61`), not a button, not a `ShCommand` input; it duplicates the menu "Search memory" entry and the Today-list. Attachment chips use `.onTapGesture` (`HomeComposer.swift:260`), `ShBadge` with `.onTapGesture` for "What was sent" (`CitationViews.swift:96`). These have `.isButton` traits added by hand but no pressed state or 44 pt hit target. | `page-memory.en.light.png`, `MemoryPage.swift:61`, `CitationViews.swift:96` | 16, A6 |
| F11 | S2 | **Memory page leads with a chart + "Show as table" ghost button** before the list the user came for ("4 notes, 4 this week" / 2 rung bars / source line / button). Charts belong to Insights; here it pushes the day list below the first third of the screen. | `page-memory.en.light.png` | 349 |
| F12 | S2 | **Boxed settings**: every Settings group is a bordered `ShCard`-style box with inner hairlines (`page-settings.en.light.png`), 3 more levels of containment than Home. Spec 2.5 row 41 says `ShFieldGroup/ShField` + `ShItemGroup(.outline)`: compliant by letter but contradicts "no boxes" mood (A6 line 91 is about prose, so S2 not S1). Row heights are inconsistent (56 vs 76 vs 48 pt rows), and descriptions run to 2 lines. | `audit/page-settings.en.light.png` | 236 |
| F13 | S2 | **Menu header uses a red raster logo** (`Image("AnetSmile")`, `MenuSidebar.swift:22`, 24x24 colour bitmap, dense pixel-art red/black). Spec A10 allows it once, but it is the only multi-colour, non-template glyph on screen and clashes with the neutral shadcn palette (`mine/menu-open.en.light.png`). Pairing row uses `sidebarForeground.opacity(0.5)` instead of a token (`MenuSidebar.swift:99-100`). Spec 7.5 lists Calendar and a count-badge for Approvals only when > 0; the shipped menu has no Calendar row (moved into Memory page trailing button, `MemoryPage.swift:19`) and shows Approvals always. | `mine/menu-open.en.light.png` | 190, 7.5 |
| F14 | S2 | **Source avatars below minimum size**: `ShAvatarGroup(size: 20)` draws icons at `size * 0.55` = 11 pt (`ShCard.swift:181`); in `ask-done` the middle avatar shows a darker fill than its neighbours (overlap ring + `muted`). The shield (12 pt, `CitationViews.swift:59`) then sits next to the group as a 3rd tiny glyph before the text. Sources line therefore has 5 micro-glyphs (3 avatars + shield + chevron). | `ask-done.en.light.png`, `ask-sources-open.en.light.png` | 211 |
| F15 | S2 | **"What was sent" ghost button is full foreground** (black icon + black label) under a muted caption line (`CitationViews.swift:100`; `ask-sources-open`), so it outranks the answer's own muted meta. Same for `Show as table` (page-memory, page-agents): icon 20 pt in a `ghost sm` (`PageParts.swift:142`, `AgentsPage.swift:96`). | `ask-sources-open.en.light.png` | 91 |
| F16 | S3 | **Containers for the same role differ**: item media = rounded-square 32 with border (`ShItem.swift:70-74`) but agent rows use `ShAvatar` circle 32 (`AgentsPage.swift:64,125`); icon colour is `foreground` in item media, `mutedForeground` in dropdown/sidebar/command. | `page-agents.en.light.png`, `page-memory.en.light.png` | 256 |
| F17 | S3 | **Motion not from transitions.dev or not wired**: (a) `ShDrawer` is a native `.sheet` (`ShDrawer.swift:26`), its present/dismiss spring is UIKit's, not "Drawer"/"Modal 06"; only the content reveal is td (`ShDrawerReveal`). (b) `MenuPanInstaller.swift:168` settles with `.interpolatingSpring(420, 30)` (morphicons snappy, documented) rather than a td easing; acceptable but not td. (c) `ShDot.swift:19`, `ShScreen.swift:148`, `CommandKit.swift:86`, `ShCard.swift:154`, `HiRungBars.swift:46`, `HiStamp.swift:102` use raw `.easeInOut/.linear/.easeOut`. (d) `Motion.smoothOut(Motion.fast)` (legacy v3 aliases, not `Motion.td`) in `ShButton.swift:43`, `ShInput.swift:25,26,128`, `ShOverlay.swift:30`, `Motion.swift:122`. (e) `AgentsPage.swift:205,237` wrap state in `Motion.animate {}` with no td curve. Everything else on the shipped path (Stage swap `blurFade`, page swap 8 pt, sidebar progress 400/350 ms, dropdown scale 0.97, alert `tdModal`) does follow td. | grep results | 888-953 |
| F18 | S3 | **v3 leftovers still compiled**: `Note/HiAskParts.swift` (zero references), `Note/HiSlip.swift`, `HiLiveSlipView.swift`, `HiStamp.swift`, `NoteSupport.swift` text-action chip (`Icon(.., 12)`/`10`), `ShScreen` struct (only `ShEmpty` in the same file is used), `ShRow` (spec 2.6: delete at cleanup), `Icons.xcassets` (116 `lucide-*.imageset` PNG/PDF templates plus `panel-right`, duplicated by the vector `LucideIcons.swift`), `IconGallery`. They are dead weight and give grep false positives for "icon sizes 10/12". | grep | 278, 12 |
| F19 | S3 | **Hit targets**: trace button 44 (ok), marker 16 with 44 contentShape (ok), composer attachment chip 22 (`ShBadge .secondary`, below 44), `ShToggleGroup` segments 36 high visual (hit via padding?), Settings rows with inline `ShButton iconSm` 32 + 6 padding = 44 (ok). Only chips (F10) fail. | `HomeComposer.swift:260` | 253 |
| F20 | S3 | **Stage transitions**: greeting hides when typing (`StageViews.swift:70`, opacity only, ok); answer->Trace hand-off and approval->check linger exist; no `Stage transition` fails seen in code review, but nothing was verified on device (sim only). | `StageViews.swift` | 9.x |

What is correct (do not touch): single Stage occupant arbiter, bottom-anchored Stage text, Trace tap = Peek drawer, left sidebar with angle-tested pan, no NavigationStack, `ShItem`/`ShField` pages, `Sh*`-only product UI per `lint-ui.sh`, Texts reveal / blurFade / page swap / dropdown scale from td, marker 44 pt hit.

## 2. Icon inventory (every icon in shipped code)

Source of icon art: all via `LucideIcon` path data generated from lucide-static 1.85.0 (`scripts/gen_icons.py`, `LucideIcons.swift`, 103 icons), drawn by `Icon` (static) or `MorphIcon`/`MorphIconFrame` (morph). `Image(systemName:)`: 0 hits. Raster: `Image("AnetSmile")` (`MenuSidebar.swift:22`, colour), `Image("AgentNetworkWordmark")` (template, `AppSettingsPage.swift:324`), `Icons.xcassets` (unused template PNGs), widget `Symbols.xcassets` (outside app UI).
Stroke column = effective drawn stroke in pt given current code (`weight 2 * size / 24`).

| Role / where | Icon(s) | Size | Stroke (pt) | Colour token | Container | Source | Flag |
|---|---|---|---|---|---|---|---|
| Menu trigger `ShSidebar.swift:212` | panel-left <-> panel-left-close | 20 | 1.67 | `foreground` | bare 44x44 button | Lucide morph frame | F9 dot bug, not `ShButton`, no pressed state |
| Plus / x (attach) `HomeComposer.swift:93` | plus <-> x | 20 | 1.67 | inherit (`foreground`) | `ShButton ghost iconLg` 40 | Lucide morph | ok |
| Primary round `HomeComposer.swift:132` | mic / mic-off / arrow-up / square | 20 | 1.67 | `primaryForeground` | `ShButton default iconLg pill` 40 | Lucide morph | `square` stroked not filled |
| Trace glyph `HomeStage.swift:95` | by kind (audio-lines, pen-line, camera, quote, ...) | 14 | 1.17 | `mutedForeground` | none, trailing text | Lucide morph | size 14 (spec 16), trailing, quote decoration (F7) |
| Source avatars `ShCard.swift:181` | file-text, mic, image, link, camera, bot | 11 (0.55 * 20) | 0.92 | `mutedForeground` | `ShAvatar` 20 circle | Lucide | below min size (F14) |
| Privacy shield `CitationViews.swift:59` | shield-check <-> shield-alert | 12 | 1.0 | `mutedForeground` | none | Lucide morph | 12 pt |
| Privacy badge/button `CitationViews.swift:95,100` | shield-check/alert | 16 (button) / 12 (badge) | 1.33 / 1.0 | `foreground` / `secondaryForeground` | `ShButton ghost sm`, `ShBadge` | Lucide | same glyph, 3 sizes (12/12/16) |
| Collapsible chevron `ShCollapsible.swift:11` | chevron-down <-> chevron-up | 16 | 1.33 | `mutedForeground` | none (44 hit) | Lucide morph | ok |
| Row disclosure `AgentsPage.swift:71`, `AppSettingsPage.swift:243,322` | chevron-right | 16 | 1.33 | `mutedForeground` | `ShItemActions` | Lucide | ok |
| `ShItemMedia` icon `ShItem.swift:71` | kind icons | 16 (xs: 14) | 1.33 / 1.17 | `foreground` | rounded-square 32 (xs 24) `muted` + border | Lucide | colour differs from dropdown/command (muted) |
| Agent avatar `AgentsPage.swift:64,125` | bot | 16 | 1.33 | `mutedForeground` | `ShAvatar` circle 32 | Lucide | circle vs square container |
| Sidebar rows `ShSidebar.swift:158` | search, house, list-todo, check-check, book-open-text, chart-no-axes-column, bot, settings | 16 | 1.33 | active `sidebarForeground`, inactive `mutedForeground` | row 32 (44 hit) | Lucide | ok; no pressed state |
| Sidebar header `MenuSidebar.swift:22` | AnetSmile (raster) | 24 | n/a | colour (red/black) | none | raster PNG | F13 |
| Sidebar new-note `MenuSidebar.swift:25` | square-pen | 16 | 1.33 | `foreground` | `ShButton ghost iconSm` 32 | Lucide | ok |
| Sidebar pairing `MenuSidebar.swift:99` | wifi / wifi-off | 16 | 1.33 | `sidebarForeground.opacity(0.5)` | none | Lucide | ad-hoc opacity instead of token |
| Dropdown items `ShDropdownMenu.swift:65` | image, scan, monitor-play, camera, clipboard-paste, link, pen-line, quote, bot, copy, share, refresh-cw, trash-2 | 16 | 1.33 | `mutedForeground` (destructive: `destructive`) | row 40 | Lucide | ok |
| Command item/search `ShCommand.swift:16,56` | search <-> x, kind icons | 16 | 1.33 | `mutedForeground` | `frame(28, 44)` | Lucide | ok |
| Toggle group `ShToggleGroup.swift:53`, `ShInput.swift:131` | any | 14 | 1.17 | inherit | segment | Lucide | 14 |
| `ShButton` icon+label `ShButton.swift:100` | any | 16 (sm/default/lg), 20 (icon, iconLg), 16 (iconSm) | 1.33 / 1.67 | `fg` of variant | button | Lucide | `.icon` 36 uses 20 and `.iconSm` 32 uses 16: consistent by rule, but 20 inside 36 is 55 % fill vs 16 in 32 = 50 % |
| Badge icon `ShCard.swift:84` | shield etc. | 12 | 1.0 | inherit | `ShBadge` | Lucide | 12 |
| Marker / meta (chips) `NoteSupport.swift:141,143` | arrow-up-right, chevrons | 12 / 10 | 1.0 / 0.83 | inherit | text chip | Lucide | dead v3 |
| `HiAskParts.swift:67,76,113,120`, `HiSlip.swift:86`, `HiLiveSlipView.swift:70` | misc | 14/12/10 | 0.8-1.2 | `mutedForeground` | v3 | Lucide | dead v3 |
| Toast `ShOverlay.swift:84-87` | check (animated), circle-alert, info | 16 | 1.33 | `foreground` / `destructive` / `mutedForeground` | none | Lucide | red-coloured error icon is `destructive` (allowed for destructive only, spec 136: "never a banner"; a toast icon is borderline) |
| Alert `ShCard.swift:203` | info etc. | 16 | 1.33 | `foreground` | `ShAlert` | Lucide | ok |
| Empty `ShScreen.swift:83,109,113` | inbox, book-open-text, bot, list-todo | 20 / 24 | 1.67 / 2.0 | `foreground` / `mutedForeground` | `ShEmptyMedia` 40 | Lucide | spec: 40 box, icon 24; shipped 20 in `.default` |
| Spinner `ShSpinner.swift:10` | loader-circle | 16 | 1.33 | `mutedForeground` | none | Lucide | ok |
| Page trailing `MemoryPage.swift:19` | calendar-days | 16 | 1.33 | `foreground` | `ShButton ghost iconSm` | Lucide | ok but visually heavy vs 20 pt title |
| Chart/table toggle `PageParts.swift:142`, `AgentsPage.swift:96`, `HiChartCard.swift:76` | table-2 <-> chart-no-axes-column | 16 | 1.33 | `foreground`/`mutedForeground` | ghost button | Lucide morph | colour differs per call site |
| Peek playback `EntryPeekDrawer.swift:226` | play <-> pause | 16 | 1.33 | `foreground` | `ShButton outline iconSm` | Lucide morph | ok |
| Trust lock `AgentsPage.swift:172` | lock <-> lock-open | 16 | 1.33 | `mutedForeground` | none | Lucide morph | ok |
| Settings actions `AppSettingsPage.swift:220,295,297` | external-link, refresh-cw, trash-2 | 16 | 1.33 | inherit | `ShButton ghost iconSm` | Lucide | ok |
| Drawer back `HomeStage.swift:121` | chevron-left | 16 | 1.33 | inherit | `ShButton ghost iconSm` | Lucide | back arrow in a Drawer: spec says no back buttons (7.4 is about pages; drawer stack is an extra pattern) |
| Success check `StageViews.swift:323`, `ShOverlay.swift:84` | check (trim-drawn) | 28 / 16 | 2.33 / 1.33 | `foreground` | none | Lucide | 28 is the only 28 |
| Icon gallery `IconGallery.swift` | all | 24 / 32 | 2.0 / 2.67 | n/a | debug | Lucide | debug only |

Totals (production paths): sizes in use = 10, 11, 12, 14, 16, 20, 24, 28 (8 distinct); stroke widths in use = 0.83, 0.92, 1.0, 1.17, 1.33, 1.67, 2.0, 2.33 (8 distinct); colour tokens used for the same "inline row icon" role = `foreground`, `mutedForeground`, inherit (3).
Icons missing for parity: Calendar menu row (spec 7.5 `calendar-days`, absent); Trace leading glyph (spec) vs trailing; Pair button has no icon (fine, text); recording has no `mic` glyph on the Stage (red dot only; spec-correct). Spec 2.7 icons not yet in the set: none missing from `LucideIcons.swift` (all spec names exist; `panel-right` only in the asset catalogue).
Morph pairs shipped: plus<->x, mic<->mic-off<->arrow-up<->square, panel-left<->panel-left-close (frame), chevron-down<->up, shield-check<->alert, play<->pause, lock<->lock-open, table-2<->chart-no-axes-column, search<->x, trace glyph swap. `MorphPlan` has rotation-aware alignment for 45-degree multiples; no velocity carry, no corner anchors (spec ladder 5).

## 3. Proposed ICON STANDARD (ICON-STD v1)

Source of truth: Lucide only (ISC). One stroke family: round cap, round join, no fills, no multi-colour. Renderer: `Icon`/`MorphIcon` only. Raster allowed only for the ANet mark and the app icon.

### 3.1 Sizes by role (pt, on a 24-unit grid; drawn box = frame, no extra padding)

| Role | Size | Stroke (absolute pt) | Container / hit |
|---|---|---|---|
| Inline in text / badge / marker caption | 12 | 1.5 | none; never alone |
| Row, menu item, dropdown, command, chevron, button-with-label, `ShItemMedia` | 16 | 1.5 | row/button >= 44 hit; media box 32 |
| Standalone icon button (`iconSm` 32 visual) | 16 | 1.5 | 44 hit |
| Primary controls (menu trigger, plus, primary round) and `iconLg` 40 | 20 | 1.75 | 44 hit, visual 32/40 |
| Empty state media | 24 | 2.0 | 40 box |
| Hero (hold-to-approve check, success) | 28 max | 2.0 | none |
| Forbidden | 10, 11, 14 | | replace by 12 or 16 |

Rule: stroke is ABSOLUTE (Lucide `absoluteStrokeWidth`), so `lineWidth = stroke` regardless of size, not `weight * size / 24`. Result: 12/16 pt icons read as 1.5, 20 pt as 1.75, 24 and above as 2.0. One default per size removes the 8-width spread of today.

### 3.2 Optical alignment and padding

- Icon box equals its frame; Lucide already has 2 unit built-in padding (content 20 of 24). Do NOT add extra inset for visual centring.
- Left-aligned icons sit so the glyph's visible edge, not its frame, aligns with the gutter: frame x = gutter - 2 for 20 pt (as `HomeStage.swift:55` already does with `gutter - 14` for a 44 pt hit), frame x = gutter - 1.3 for 16.
- Text beside an icon: gap 8 (16 pt icon), 6 (12 pt icon), baseline-aligned to the text's x-height centre via `.alignmentGuide(.firstTextBaseline)` is NOT needed; centre-aligned in an HStack with line height equal to icon frame.
- Trailing/leading: leading icon = type or action (menu rows, Trace), trailing icon = disclosure only (chevron) or state-after-text only for `ShSidebarMenuBadge`/dot. Trace glyph returns to leading (spec 3.1).
- Hit target 44 x 44 everywhere (`contentShape`), visual 32/40 only through `ShButton` sizes.

### 3.3 Colour tokens per state (no ad-hoc opacity)

| State | Token |
|---|---|
| Default inline/meta icon | `mutedForeground` |
| Control icon (button, trigger, plus) | `foreground` (inherits `fg` of the ShButton variant) |
| Primary button icon | `primaryForeground` |
| Active row / selected | `foreground` (sidebar: `sidebarForeground`) |
| Pressed | container goes `accent`; icon unchanged |
| Disabled | whole control at 0.5 opacity (ShButton does it) |
| Destructive | `destructive` only for Forget/Delete rows and AlertDialog action; never a toast icon |
| Brand | `brand` only in `ShDot` (8 pt) and the ANet mark; the mark must be monochrome template (`foreground`) + one `brand` dot, or the menu header shows no mark at all |
| Success/Error toast | `foreground` / `mutedForeground`; no coloured icons |

### 3.4 Morph pairs allowed (closed list, anything else uses Icon swap 09)

plus<->x; mic<->arrow-up<->square; mic<->mic-off; arrow-up<->square; panel-left<->panel-left-close (progress-driven, resting frame must equal the static icon); chevron-down<->chevron-up; chevron-right<->chevron-down; search<->x; copy->check (1.5 s); shield-check<->shield-alert; play<->pause; lock<->lock-open; wifi<->wifi-off; eye<->eye-off; table-2<->chart-no-axes-column; circle-dashed->loader-circle->circle-check/circle-alert; pen-line->check (Trace keep). Pairs whose subpath counts differ (panel-left/close, mic/square, shield-check/alert) must pass a rest-frame test (3.6).

### 3.5 When an icon may appear without a label

Allowed alone (accessibility label mandatory, 44 hit): menu trigger, plus, primary round (mic/send/stop), collapsible chevron, row disclosure chevron, copy/play/pause/refresh/external-link/trash in an `iconSm` ghost button inside a row whose title names the object, `new note` in the sidebar header, calendar-days on Memory. Must carry a label: every `ShButton` that triggers a decision (Approve, Deny, Open, Pair, Retry, Undo, What was sent, Show as table), every menu/dropdown/command row, every Trace item (the text IS the label, so the Trace glyph is a leading type marker, 16 pt, `mutedForeground`, never decoration: no trailing `quote` after "You asked"; for `ask` use no glyph, or a leading `circle-help`), every empty state (title). Decorative glyphs that carry no extra meaning beyond adjacent text are removed (Trace `check` after "Kept", `quote` after "You asked", shield next to "3 sources").

### 3.6 Code changes to comply (exact list)

1. `Packages/HiDesign/Sources/HiDesign/Icons/LucideShape.swift` (`Icon`): replace `lineWidth: weight * size / 24` with an absolute width from a new `IconStroke.forSize(size)` (12/16 -> 1.5, 20 -> 1.75, >= 24 -> 2.0); keep `weight` as an override. Assert in DEBUG on sizes 10/11/14.
2. `Icons/MorphIcon.swift`: same stroke rule in `MorphIcon.body` and in `MorphIconFrame` (currently hard-codes `2 * size / 24`, ignores weight).
3. `MorphIcon.swift` `MorphPlan.aligned`: for the unmatched ("born from a point") subpath, collapse to a degenerate point only when `t > 0`; at `t == 0` emit zero-length segment with `lineCap: .butt` or skip the subpath; and make `MorphIconFrame` at progress 0 / 1 return `LucideShape(from)` / `LucideShape(to)` exactly. Add a `HiDesignTests` rest-frame test for each allowed pair (pixel-equal to static icon at 0 and 1) to prevent the F9 dot.
4. `Components/ShSidebar.swift:196-224` `ShSidebarTrigger`: rebuild as `ShButton(variant: .ghost, size: .iconSm) { MorphIconFrame(... size: 20) }` so it gets the pressed state, 44 hit and the same stroke; sidebar rows `ShSidebarMenuButton` (`ShSidebar.swift:156-170`) get `ShItemPressStyle`-like pressed `sidebarAccent` instead of `.plain`.
5. `Components/ShCard.swift:181` `ShAvatarGroup`: icon size `16` for avatar 24 (make default avatar size 24, remove `size * 0.55`); delete the extra `ring` colour difference by giving all avatars the same fill `muted`.
6. Replace 10/11/14 sizes: `ShItem.swift:71` xs 14 -> 12 inside 24 box or use 16 in 28 box; `ShToggleGroup.swift:53` and `ShInput.swift:131` 14 -> 16; `HomeStage.swift:95` 14 -> 16 and move before the text; `CitationViews.swift:59` 12 -> 16 or delete (privacy state is already in the sentence "on this phone"); `ShCard.swift:84` stays 12 (badge only).
7. Colour tokens: `ShItem.swift:71` `foreground` -> `mutedForeground` for list media; `MenuSidebar.swift:99-100` replace `opacity(0.5)` with `Color.sh.mutedForeground`; `ShDropdownMenu.swift:65` already compliant; pick `mutedForeground` for table-2 toggle at all three call sites (`PageParts.swift:142`, `AgentsPage.swift:96`, `HiChartCard.swift:76`).
8. Menu header: remove `Image("AnetSmile")` from `MenuSidebar.swift:22` or replace it by a template `Image` (render mode `.template`, `foreground`) with one `ShDot(size: 6)`; delete red from the 24 pt bitmap. `scripts/check-red.py` then expects blobs only in `ShDot`.
9. Trace: `TraceGlyph.ask` (`StageOccupant.swift:40`) -> `nil` glyph (or `circle-help`) and `HomeStage.swift:92-95` -> leading 16 pt, `.note` stays `pen-line` (remove the `circle-check` override); morph to `check` only during `keptPulse`.
10. `ShScreen.swift` `ShEmpty` default icon 20 -> 24 inside the 40 box; `ShOverlay.swift:86` error toast icon -> `mutedForeground`.
11. Delete dead icon carriers: `Note/HiAskParts.swift`, `Note/HiSlip.swift`, `Note/HiLiveSlipView.swift`, `Note/HiStamp.swift` (if unreferenced after check), `NoteSupport.swift` chip, `ShScreen` struct, `ShRow`, `Assets/Icons.xcassets/lucide-*` and `panel-right.imageset`.
12. Add `scripts/lint-icons.sh` (extends `lint-ui.sh`): fail on `Icon(`/`MorphIcon(` with a literal size not in {12, 16, 20, 24, 28}, on `foregroundStyle(...opacity` applied to an icon, on `Image("` outside an allow-list, and on `Image(systemName:`.
13. `IconGallery.swift`: add a standards page (rows by role, three sizes, light/dark, rest-frames of every morph pair) and screenshot it as `gallery-icons` for the next review.

## 4. Ranked interaction fix list (before / after)

| Rank | Fix | Before | After | Files |
|---|---|---|---|---|
| 1 | Composer geometry (F1) | `[ + | 258 pt text | up ]` on one row; buttons reserve columns on every line; 15 CJK chars per line (12 on 375 pt) | Textarea spans full width (380 - 26 = 354 pt, 20 chars on 428, 17 on 375); `plus` and primary sit in a bottom addon row only when the text is > 1 line (shadcn InputGroup `block-end` addon), or buttons overlay the last line only; composer inset 16 as in spec (x 16..412) | `HomeComposer.swift:68,76-86`, `ShInputGroup.swift` (add `blockEnd` addon variant), `HomeMetrics.swift` |
| 2 | Stop dimming chrome while typing (F2) | trigger 0.4, Trace 0.5 | trigger and Trace stay at 1.0; Trace may fade out (opacity 0) only after the first character, as one cause: typing | `HomeStage.swift:57,80` |
| 3 | Menu trigger rest frame + Sh component (F9, F6) | glyph shows a stray dot, no pressed state | exact Lucide at rest, `ShButton ghost iconSm`, pressed `accent` | `MorphIcon.swift`, `ShSidebar.swift:196-224` |
| 4 | Approval: one thing (F3, F4) | sentence + T1 badge + meta + Approve + ghost Deny + Trace + dot | Trace hidden while an approval is the occupant (it returns on resolve); Approve/Deny as an equal-width pair `default` + `outline` (both `lg`, 2 x 50 % of 380 - 12 gap); Edit/Send same; Trace `Undo` -> `outline sm` | `StageViews.swift:317-319,445-447`, `HomeStage.swift:68,80` |
| 5 | One gutter (F5) | Home trigger x 24, pages x 22, drawers 16, composer 24, spec 16 | content 24 everywhere, chrome (top bar, composer) 16, trigger glyph edge at 24 on every page, drawers 24; one `HomeMetrics.contentInset`/`chromeInset` used by `PageScaffold`, Drawers, Home | `PageHost.swift:59`, `HomeStage.swift:55`, `Drawers.swift:27,184,231`, `AgentsPage.swift:137`, `TasksPage.swift:158`, `HomeComposer.swift:68` |
| 6 | Trace spec parity (F7) | trailing 14 pt glyph, `quote` after question, check after Kept | leading 16 pt kind glyph, no glyph on "You asked", pen-line -> check pulse only on keep | `HomeStage.swift:88-103`, `StageOccupant.swift:40` |
| 7 | Icon standard rollout (section 3.6) | 8 sizes, 8 stroke widths, red raster mark | 12/16/20/24 absolute strokes, one colour rule, monochrome mark | section 3.6 items 1-12 |
| 8 | Kill faux controls (F10) | `onTapGesture` search field, chips, badge-as-button | Memory search = `ShCommand` entry button (`ShButton outline`, full width, leading `search`); attachment chip = `ShBadge` inside a `Button` with `x` icon and 44 hit; "What was sent" badge inside `ShButton ghost` | `MemoryPage.swift:50-61`, `HomeComposer.swift:260`, `CitationViews.swift:96` |
| 9 | Memory page opens on the list (F11) | chart + table button before the list | list first; chart moves to Insights (or collapses behind the "Insights" menu row only) | `MemoryPage.swift`, `PageParts.swift:142` |
| 10 | Recording single timer + visible level (F8) | "Listening . 0:08" and "0:08" in the composer; 1 pt ticks | timer only in composer; Stage keeps dot + "Listening"; ticks 2 pt wide, `foreground` at 0.5; stop button uses filled `square` (fill variant of `Icon`) | `StageViews.swift:110`, `HiBarcodeLevel` (Charts), `HomeComposer.swift:114` |
| 11 | Source line (F14, F15) | 3 micro avatars + shield + text + chevron; black "What was sent" under muted meta | text + chevron only ("3 sources . on this phone"); kind icons appear in the opened list; "What was sent" `ghost sm` with `mutedForeground` | `CitationViews.swift:50-60,100`, `ShCard.swift:181` |
| 12 | Settings density (F12) | bordered group boxes, three row heights | one `ShItem(xs)` row height 56, no nested hairline box, groups separated by label only | `AppSettingsPage.swift`, `SettingsControls.swift` |
| 13 | Motion cleanup (F17) | legacy `Motion.smoothOut`, raw easings | all through `Motion.td.*`; lint rule: no `withAnimation(.` / `.animation(.` literal curves outside `Motion/` | files in F17 |
| 14 | Dead v3 removal (F18) | v3 types compiled | deleted; `lint-ui.sh` allow-list shrinks | F18 list |
| 15 | Menu parity (F13) | no Calendar row, Approvals row always shown, opacity token | Calendar row (`calendar-days`) opens `ShDrawer(ShCalendar)`; Approvals count badge only when > 0 | `MenuSidebar.swift:34-60,99` |

## 5. Riskiest unknowns

1. Owner device is 375 pt wide (1125x2436 px); all layout verification was on the 428 pt simulator, so F1 is worse on the real phone than the fresh screenshot shows. A new sim type with 375 pt (iPhone 13 mini / 12 mini is 375) should be added to `scripts/shots.sh` runs before signing off.
2. `final/` screenshots are stale (16 pt gutters); `audit/` ones are current but I could not verify every page at HEAD (only settings, approval-low, typing). The simulator app build date is not recorded in the screenshots.
3. IME behaviour (marked text, candidate bar, hardware keyboard Chinese) could not be driven on the simulator; the narrow width (F1) is proven, but a second cause (e.g. `sizeThatFits` default width 320 at `ShInputGroup.swift`) cannot be excluded without typing on the device.
4. The absolute-stroke change (3.6 item 1) alters the look of every icon at once; needs a gallery pass and the chart/MorphIcon tests (`HiDesignTests`) before merging.
5. Removing the Trace during approvals (rank 4) interacts with `StageArbiter` rules (spec 5.5); the Trace must reappear after resolve without double-animation.
6. Licence: lieflat charts remain PolyForm NC (spec 13); icon art is ISC; AnetSmile mark rights are owner's.
7. Native `.sheet` for `ShDrawer` cannot adopt td Modal/Drawer motion without replacing it by a custom overlay (large risk: keyboard, detents, interactive dismiss); F17(a) is left as an accepted exception unless the owner objects.
