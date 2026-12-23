# UX v4 contract (WP0, frozen)

Source of truth for design: `00-spec.md`. This file freezes what the three parallel work packages compile against.
From ANet Hi 0.3.0 the navigation parts of this contract (sidebar, `MenuPanTargets`, `PageHost` sibling pages) no longer
apply; see `docs/design/navigation.md`.
Merged to `main` before WP1/WP2/WP3 start; worktrees branch from it. Ownership changes are requests in `requests.md`.

## 1. Build / run
```
export ANETHI_REMOTE_DIR=work/anethi-wpN ANETHI_SIM="ANetHi WPN" ANETHI_SIM_TYPE="iPhone 13 Pro Max"
scripts/mac.sh sim-ensure                 # once
scripts/mac.sh test                       # HiKit tests (swift test on the Mac)
scripts/mac.sh build-sim | run-sim | check-device | sh '<cmd>'
scripts/shots.sh <wp> <scene> <en|zh-Hans> <light|dark> [extra launch args]    # -> artifacts/ux-v4/<wp>/<scene>.<en|zh>.<light|dark>.png
ANETHI_SHOT_TAG=x scripts/shots.sh ...    # file name gets ".x" (same scene, different args)
scripts/lint-copy.sh ; scripts/lint-ui.sh # lint-ui is a skeleton until WP1
```
`run-sim` must have installed the app on your simulator before `shots.sh`. Physical device: only the agent explicitly allowed.

## 2. Flag
`V4Flag.isOn` (HiCore): DEBUG default ON, `-HiV4 0` = v3 root (`HiRootView.v3Body`; v3 scenes/fixtures need it), Release OFF until WP4.
`HiRootView` branches: v4 -> `V4Root` (or a registered gallery for `-HiScene gallery-*`).

## 3. Launch args (parsed once in `DebugScenes.Launch`)
Kept: `-HiScene -HiFixture -HiLang -HiAppearance -HiDynamicType -HiReduceMotion -HiClock -HiGreeting -HiPaired -HiLiveScript -HiPause name:fraction`.
New: `-HiV4 0|1`; `-HiMenu open|closed` (alias `-HiStrip open`); `-HiPage home|tasks|approvals|memory|insights|agents|settings` (alias `-HiTab x`);
`-HiDrawer kind[:arg]` -> `launch.drawer` (`peek:<id|last> source:<n> sent marker:<n> search:<q> calendar task:<id> agent:<id> pair`);
`-HiLangSwitch en,zh` -> `launch.langSwitch`. Pause names: `menu-open handoff stream hold-approve morph shake` via `DebugScenes.pauseFraction(name)`.
`V4Root` (stub) already applies `-HiMenu`, `-HiPage`, `-HiPause menu-open`. Whoever owns a drawer/feature consumes `launch.drawer` for its kinds.
Without `-HiLang`, scene/fixture launches force English.

## 4. How to register scenes and fixtures (no shared-file edits)
- Scene: in your own `V4<Name>Scenes.register()` (called from `DebugScenes.bootstrap`): `DebugScenes.register(name: "x") { session in ... }`.
  Owners: `V4HomeScenes` WP2, `V4MenuScenes` + `V4PageScenes` WP3, `V4GalleryScenes` WP1.
- Gallery (full-screen display page, WP1): `DebugScenes.registerGallery(name: "gallery-buttons") { session in AnyView(...) }`.
- Fixture: `HomeFixtures.named(_:)` (WP2) / `PageFixtures.named(_:)` (WP3) return `NoteStore?`; `V4Fixtures.named` tries Home then Page; `StreamFixtures.named` asks V4 first when V4 is on. Fixtures deterministic (`StreamFixtures.referenceNow`).
- New files under `App/Sources/**`, `App/Resources/**`, `Packages/*/Sources|Tests/**` are picked up automatically (XcodeGen / SwiftPM); do not edit `project.yml`.

## 5. Strings
`V4.home/menu/pages(key[, args])`, `V4.render(V4Sentence)`, `V4.render(GreetingPolicy.Greeting)` (`Session/V4Strings.swift`). Tables `App/Resources/V4Home|V4Menu|V4Pages.xcstrings`
(generated once by `scripts/gen_v4_catalogs.py` from spec 11.4; WP2 owns Home, WP3 owns Menu+Pages; the generator refuses to overwrite). Counts `%lld`, text `%@`, positional when >= 2.
Persistent copy rules (lint-copy): en+zh for every key, same placeholder count, no `!` in en, no emoji anywhere, P9, greeting <= 8 words / 14 zh chars, no imperative help (allow-list in script).

## 6. Types
```swift
// HiCore
enum MenuDestination: String, CaseIterable { home, tasks, approvals, memory, insights, agents, settings }  // .index .isPage .titleKey
enum V4Flag { static var isOn: Bool }
struct V4Sentence { table(.home/.menu/.pages), key, args [.int/.text], verbatim }   // V4Sentence.home("k", .int(3))
enum TraceGlyph; struct TraceItem { id, entryID, glyph, text: V4Sentence, at, count, mergedIDs }
struct StageRecording / StageApproval / StageAnswer(.Phase) / StageNotice(.Kind,.Action); enum StageOccupant { none greeting notice answer approval recording } .rank
enum StageSize { stage m l xl } .points .leading; StageScale.{weightedLength,size(forLength:),next(current:text:floor:)}
enum StageEvent; struct StageDecision; StageArbiter.{orderedApprovals, resolve(current:waiting:event:)}
TraceFormatter.{truncate, coalesce(previous:new:)};  MenuPanTargets.{constants, shouldBegin, progress, settlesOpen}
// App
final class StageState { occupant, trace, waiting, localDecisions }      // NoteSession.stage   (WP2 owns, may add properties)
final class MenuState { destination, isOpen, progress; open() close() toggle() go(_:) }   // NoteSession.menu   (WP3 owns)
enum ShellRoute { ...v3 cases kept; openMenu closeMenu go(MenuDestination) peek(String) calendar search(String?) ask(String) }
NoteSession+V4: pendingApprovalsSorted: [PendingItem], unreadOrWaiting: Bool, decide(_ id: String, allow: Bool) async
struct HomeStage: View { init(session:) }   struct EntryPeekDrawer: View { init(session:entryID:) }
struct V4Root: View { init(model:session:) }   struct PageHost: View { init(session:destination:) }
```
Route consumers: `V4Root` (WP3) `.openMenu .closeMenu .go .calendar .search .pairing .memory(day:)`; `HomeStage` (WP2) `.peek .ask .note(jumpTo:)`. **Each consumer calls `session.routeHandled()` only for routes it handles.** Home draws its own top bar (`ShSidebarTrigger(showsDot: session.unreadOrWaiting)`); `PageHost` draws the page top bar.

## 7. HiDesign Sh* (all in `Components/`, `Charts/`, `Motion/`; WP1 owns bodies, signatures frozen)
```swift
ShButton(_ title: String? = nil, icon: LucideIcon? = nil, variant:, size:, shape: .rounded|.pill, loading: Bool = false, action:)
ShButton(variant:size:shape:loading:action:) { label }           // extra overload: custom label (MorphIcon)
ShButtonSize: sm default lg icon iconSm iconLg;  .brand variants still present (WP1 removes)
ShBadge(_ text: String? = nil, icon:, variant:, size: .default|.marker);  ShDot(size: 8, pulsing: false)   // caller adds accessibilityLabel
ShItemGroup(spacing:){ ShItem(variant: .default|.outline|.muted, size: .default|.sm|.xs, action:){ ShItemMedia(.icon(l)|.image(i)|.none); ShItemContent{ ShItemTitle(s); ShItemDescription(s) }; ShItemActions{} } }  + ShItemHeader/Footer/Separator
ShDrawer(isPresented:detents: .mediumLarge|.medium|.large){}  / View.shDrawer(...);  ShDrawerHandle/Header/Footer/Title/Description
ShHoverCard(isPresented:anchor: CGRect){}; View.shHoverAnchor(id:); View.shHoverCard(isPresented:anchorID:content:); ShHoverCardPlacement.frame(...)
View.shAlertDialog(isPresented:title:description:cancel:action: ShAlertAction(title, role:, handler))
ShDropdownMenu(anchor: .trigger|.point(p)){ trigger } content: { ShDropdownMenuItem(icon:title:role:action:) ShDropdownMenuLabel ShDropdownMenuSeparator }; View.shDropdownMenu(isPresented:anchor:content:)
Toaster.show(_ title, kind: ToastKind = .normal, action: (String, @MainActor @Sendable () -> Void)? = nil)
ShSidebarProvider(isOpen:progress:){ ShSidebarInset{page}; ShSidebar{ Header Content Footer Group GroupLabel GroupContent Menu MenuItem MenuButton(icon:title:isActive:action:) MenuBadge(Int) Separator } }
ShSidebarTrigger(label:closeLabel:showsDot:dotLabel:);  ShSheet(side: .left|.right|.top, progress:width:showsScrim:onDismiss:){}
ShInputGroup(radius: ShRadius.Kind = .xl, focused:, minHeight:){ start } field: { ShTextarea(text:placeholder:lines:focus:onSubmit:) } end: { }
ShToggleGroup(selection:items:[(T,String,LucideIcon?)],variant:size:);  ShToggleGroupMulti(selection: Set)
ShCommand(query:placeholder:){ ShCommandGroup(heading:){ ShCommandItem(icon:title:trailing:action:) } ShCommandEmpty ShCommandSeparator }
ShCalendar(selection: Binding<Date?>, markedDays: Set<DateComponents>, onMonth:)      // uses menuPanExclusion
ShField(_ label, description:, orientation:){ control }, ShFieldSet/Group/Label/Description/Error/Separator;  ShInputOTP(value:length:isInvalid:)
ShCollapsible(isOpen:chevron:){ trigger } content: {};  ShAccordion(openIDs:single:){ ShAccordionItem(id:){ trigger } content: {} };  ShDisclosureChevron
ShTable(caption:columns:[ShTableColumn(title:alignment:mono:)]){ ShTableRow([String], selected:) };  ShProgress(value:style: .linear|.ring(diameter:));  ShSpinner();  ShTooltip(s)
ShAvatarGroup(icons:size:max:);  ShSeparator(vertical:label:);  ShEmpty { ShEmptyHeader{ ShEmptyMedia(.icon(l)) ShEmptyTitle ShEmptyDescription } ShEmptyContent{} } (old init kept)
Charts: HiChartTokens.ladder(i), HiChartCard(title:subtitle:source:){}, HiRungBars(rows:unit:), HiHairlineLine(points:highlightWeekday:), HiTickGauge(value:ticks:), HiDotWaffle(parts:), HiHeatCalendar(counts:), HiBarcodeLevel(level:)
Motion.td.{micro quick fast medium slow verySlow stagger, d4..d30, scale96.., blur2/3/8, smoothOut(_) bounce bounceStrong easeInOut morphOpen}
Tokens: Color.sh.sidebar* (8 tokens), ShRadius.Kind
Window-level helpers: ShOverlayRegistry.shared.isAnyPresented; View.menuPanExclusion() + MenuPanExclusions.shared.contains(windowPoint); View.registersOverlay()
```
Icons added (`LucideIcon.`): panelLeft panelLeftClose listTodo checkCheck inbox languages quote bookOpenText externalLink circleX hourglass cloudOff shieldAlert calendarDays chartNoAxesColumn chartLine table2 squarePen (plus existing home, micOff, wifiOff, lockOpen, loaderCircle, stop, arrowUp ...).

## 8. Ownership matrix
Per spec 12.3. WP0-owned and frozen afterwards: everything listed in `requests.md` header, plus `scripts/{shots.sh,lint-copy.sh,gen_v4_catalogs.py}`, `Assets/Icons.xcassets` additions, `ShCard/ShButton/ShOverlay/ShScreen` additive edits (WP1 then owns all of HiDesign Components).
