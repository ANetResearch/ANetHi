# UX v4 cross-WP requests (append-only)

Rule (spec 12.3): a WP that needs a change in another WP's area, or in a WP0-owned frozen file
(`NoteSession`, `SessionTypes`, `DebugScenes.swift`, `HiRootView`, `project.yml`, `Tokens.swift`, `StageOccupant.swift`,
`MenuDestination.swift`, `V4Flag.swift`, `V4Strings.swift`, `NoteSession+V4.swift`, `V4Fixtures.swift`) appends a request
under its own heading and works against the stub. Format: `- [open|done] <date> <what> — <why> (<file>)`.

## From WP0 (to WP1)
- [open] Port the v3 `ComposerField` UITextView bridge (IME / CJK marked text, selection-menu detection) into `ShTextarea`; WP0 ships a plain `TextField(axis: .vertical)` body. (Components/ShInputGroup.swift)
- [open] `ShDropdownMenu` WP0 body uses a native popover; replace with the self-drawn overlay (Menu dropdown 05, origin at touch, `.point` anchor). Keep `ShOverlayRegistry` enter/leave.
- [open] `ShBadge(.default)` is still a capsule and `ShButtonVariant.brand` / `ShBadgeVariant.brand` / `LucideIcon.panelRight` still exist (v3 compiles); remove brand variants per spec, change radius to md.
- [open] `ShButton` custom-label overload (`ShButton(variant:size:shape:action:label:)`) was added for MorphIcon primary buttons; keep it.
- [open] Add `scripts/check-red.py` / `scripts/check-contrast.py` (shots.sh calls them when present); implement `scripts/lint-ui.sh`.
- [open] `scripts/mac.sh test` only runs HiKit tests; add a HiDesign test run (needs an iOS simulator destination via xcodebuild) when HiDesign tests are written.

## From WP0 (to WP2)
- [open] `Home/HomeStage.swift`, `Home/StageState.swift`, `Home/Peek/EntryPeekDrawer.swift` are placeholders: replace bodies, keep signatures. Own `V4Home.xcstrings` (106 keys generated from spec 11.4 + `hero.*`).
- [open] Replace the minimal `StageArbiter.resolve` with spec 5.5 and add tests; `StageScale` / `TraceFormatter` have minimal real implementations to extend.

## From WP0 (to WP3)
- [done] `Menu/V4Root.swift`, `Pages/PageHost.swift`, `Menu/MenuState.swift` are placeholders: replace bodies, keep signatures. Sidebar content is a stub (no logo, no badges, no footer pairing row).
- [done] Window pan: read `ShOverlayRegistry.shared.isAnyPresented` and `MenuPanExclusions.shared.contains(pointInWindow)` in `gestureRecognizerShouldBegin`; `MenuPanTargets` has constants + naive functions to extend/test.

## WP1

## WP2

## WP3

### From WP3 to WP1 (HiDesign)
- [open] Add `ShSwitch(isOn:label:description:)` (shadcn Switch as a view). WP3 uses native `Toggle` + `.toggleStyle(.sh)` in exactly one file (`Pages/SettingsControls.swift`) because `lint-ui.sh` forbids `Toggle(` elsewhere; whitelist that file until `ShSwitch` exists.
- [open] `ShItemMedia` needs a morph variant (e.g. `ShItemMedia(.morph(LucideIcon))`) so task rows can run `circle-dashed -> loader-circle -> circle-check / circle-alert` (spec 9.1 #36). Today the row icon swaps without morphing.
- [open] `ShInputOTP`: expose a way to freeze the shake at a fraction (`-HiPause shake:0.3`), or an `onShake` timeline hook; the scene `pair-error-shake` can only show the settled invalid state.
- [open] `ShTabs` (Tasks Active | Done) should use Tabs sliding 16 timing (250 ms) and a 44 pt hit height per segment; the current pill is 30 pt high.
- [open] `ShDropdownMenu(anchor: .trigger)` on a `ShItem` row currently opens as a native popover. The Memory row long-press menu needs the self-drawn overlay with origin at the touch (`.point`) and `ShOverlayRegistry` enter/leave (WP3 already calls `.shDropdownMenu(isPresented:)` only).
- [open] `ShDrawer` sheets inherit the window's `preferredColorScheme` only through the presenting hierarchy; confirm the drawer content gets `.dynamicTypeSize` overrides from `-HiDynamicType` (WP3 re-applies `.hiLanguage()` inside every drawer).

- [open] `lint-ui.sh`: the `Menu {` rule must be word-bounded (`(^|[^A-Za-z])Menu \{`); `ShSidebarMenu {` and `ShSidebarMenuItem {` are legitimate Sh* and would otherwise match. Whitelist `Pages/SettingsControls.swift` for `Toggle(`.

- [done] `ShSheet`: black backing was applied after `.offset` (stayed on screen). WP3 moved `.background` before `.offset` in ShSheet.swift (one-line fix); keep it when merging WP1.

### From WP3 to WP2 (Home)
- [open] While the hold-to-approve button is pressed, set `session.menu.holdingApprove = true` (and false on release/cancel); `MenuPanInstaller` reads it so the menu pan never starts under a pressed hold (spec 7.3). WP3's Approvals page already does this for its own `HoldToApproveButton`.
- [open] `MenuPanInstaller` treats the Home Stage zone as `y = safeTop + 44 ..< (screenHeight - safeBottom - 16 - 56)` (top bar to composer top at rest) and disables the Stage-wide drag while `session.stage.occupant` is `.recording` or `.approval`. If `HomeStage` has a different idle zone, publish it (e.g. `session.stage.panZone: CGRect?` in window coordinates) and WP3 will read it.
- [open] WP3's Memory rows, Search results and the Approvals page open `EntryPeekDrawer(session:entryID:)` through `MenuState.drawer = .peek(id)` (one shared `ShDrawer` in `V4Root`). `HomeStage` must keep consuming only `.peek .ask .note` routes, and its own Trace-tap Peek must not also be triggered by `-HiDrawer peek:*` handling in `V4Root` (WP3 ignores `peek source sent marker` kinds).
- [open] Search drawer "Ask Hi" sends `session.navigate(.ask(query))` ~450 ms after the drawer closes and the page is Home; `HomeStage` must call `session.ask(...)` for it and `routeHandled()`.

### From WP3 to WP0 / engine owners
- [open] Settings > Developer wants an Ask latency series (spec 10 S3, last 20 asks). `AskRecord` has no duration field; add `answeredAt` (or `latencyMs`) to the record and WP3 will draw `HiHairlineLine`. Until then the DEBUG-only Developer group shows a build-info `ShTable` only.
- [open] A real pairing handshake does not exist (`UnpairedANetClient` is the only client). `PairDrawer` therefore says `Pairing isn't open yet` in Release; DEBUG accepts the code `123456` (demo client) and shows the invalid + shake path for any other code. Replace `PairDrawer.submit()` when the handshake lands.
- [open] `AgentTrust` (App/Sources/Strip/AgentsTab.swift) is still read by `NoteSession.handToAgent`; WP4 must keep it (move it out of `Strip/`) when deleting `Strip/**`. WP3 stores T3 scope and expiry next to it (`agent.t3scope.<name>`, `agent.t3exp.<name>`, HiSharedDefaults).
- [open] `IndexStats`, `ConnectionTest`, `SettingsLedger`, `FasterEntries`, `PermissionCoordinator` (outside `Strip/`) are used by `AppSettingsPage`; keep them at cleanup.
