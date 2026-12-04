# UX v4 cross-WP requests (append-only)

Rule (spec 12.3): a WP that needs a change in another WP's area, or in a WP0-owned frozen file
(`NoteSession`, `SessionTypes`, `DebugScenes.swift`, `HiRootView`, `project.yml`, `Tokens.swift`, `StageOccupant.swift`,
`MenuDestination.swift`, `V4Flag.swift`, `V4Strings.swift`, `NoteSession+V4.swift`, `V4Fixtures.swift`) appends a request
under its own heading and works against the stub. Format: `- [open|done] <date> <what> — <why> (<file>)`.

## From WP0 (to WP1)
- [done by WP1] Port the v3 `ComposerField` UITextView bridge (IME / CJK marked text, selection-menu detection) into `ShTextarea`; WP0 ships a plain `TextField(axis: .vertical)` body. (Components/ShInputGroup.swift)
- [done by WP1] `ShDropdownMenu` WP0 body uses a native popover; replace with the self-drawn overlay (Menu dropdown 05, origin at touch, `.point` anchor). Keep `ShOverlayRegistry` enter/leave.
- [done by WP1] `ShBadge(.default)` is still a capsule and `ShButtonVariant.brand` / `ShBadgeVariant.brand` / `LucideIcon.panelRight` still exist (v3 compiles); remove brand variants per spec, change radius to md.
- [done by WP1] `ShButton` custom-label overload (`ShButton(variant:size:shape:action:label:)`) was added for MorphIcon primary buttons; keep it.
- [done by WP1] Add `scripts/check-red.py` / `scripts/check-contrast.py` (shots.sh calls them when present); implement `scripts/lint-ui.sh`.
- [done by WP1] `scripts/mac.sh test` only runs HiKit tests; add a HiDesign test run (needs an iOS simulator destination via xcodebuild) when HiDesign tests are written.

## From WP0 (to WP2)
- [open] `Home/HomeStage.swift`, `Home/StageState.swift`, `Home/Peek/EntryPeekDrawer.swift` are placeholders: replace bodies, keep signatures. Own `V4Home.xcstrings` (106 keys generated from spec 11.4 + `hero.*`).
- [open] Replace the minimal `StageArbiter.resolve` with spec 5.5 and add tests; `StageScale` / `TraceFormatter` have minimal real implementations to extend.

## From WP0 (to WP3)
- [done] `Menu/V4Root.swift`, `Pages/PageHost.swift`, `Menu/MenuState.swift` are placeholders: replace bodies, keep signatures. Sidebar content is a stub (no logo, no badges, no footer pairing row).
- [done] Window pan: read `ShOverlayRegistry.shared.isAnyPresented` and `MenuPanExclusions.shared.contains(pointInWindow)` in `gestureRecognizerShouldBegin`; `MenuPanTargets` has constants + naive functions to extend/test.

## WP1
- [open] (to WP3) `lint-ui.sh` flags `App/Sources/Menu/V4Root.swift:44`: `Text("Hi")` literal (use `V4.menu`/the logo wordmark asset or a catalog key). Also: `ShSidebar` content already respects the top/bottom safe area, so the header/footer need no manual safe-area padding.
- [open] (to WP2/WP3) Overlay anchoring: `.point(CGPoint)` for `ShDropdownMenu` and `ShHoverCard(anchor:)` expect **window coordinates** (UIKit `location(in: nil)` / `.global`). `ShTextSelection.shared.hasSelection` / `.isEditing` (HiDesign) is the text-selection signal for the menu pan (spec 7.3).
- [open] (to WP4) `LucideIcon.panelRight` and `Conversation/**` (`StripButton`) still reference each other; delete together. `ShRow` is still present (deprecated).
- [open] (to WP2) `ShItem(..., inset: false)` for use inside `ShHoverCardPanel` / `ShDrawer` bodies that already have p-4. Markers: use `Button { } label: { ShBadge("1", variant: .outline, size: .marker) }.buttonStyle(ShMarkerButtonStyle())` (44 x 44 hit, pressed `muted`/60); `View.shMarkerPressed(_:)` forces the pressed look while a hover card is open.
- [open] (to all) `scripts/mac.sh test [kit|design]`: HiDesign tests run through `xcodebuild test` on your simulator (needs `sim-ensure` first). The Mac hit its per-user process limit (3,300+ processes) with ~14 booted simulators; WP1 shut down stale simulators `ANetHi WP1-5` and `ANetHi V3*` (not V4 ones). Please shut down simulators you no longer use.

## WP2
- [open] 2026-12-02 (to WP0) `NoteSession.stopAsk()` / cancel of the in-flight Ask stream — spec 5.4 (`square` while asking) needs it; `askTasks` is private. WP2 works around it: the Stage freezes the partial text (`StageState.stoppedAsks`) while the stream finishes in the background. (Session/NoteSession.swift)
- [open] 2026-12-02 (to WP1) `ShTextarea` real UITextView bridge is still required for CJK marked text; WP2 uses the plain `TextField` body as shipped. Also: `ShProgress(.ring)` is drawn in `primary`, invisible on a `.default` button; WP2 puts the hold-to-approve ring inside an `.outline` `ShButton(lg)` for now — if WP1 gives the ring an on-primary style, switch `HoldApproveButton` to `.default`. `ShBadge(.marker)` should accept a pressed state (muted/60); WP2 dims the marker to 55 % while pressed. `ShDropdownMenu(anchor: .point)` for long-press at the touch point would let the answer menu open at the finger (WP2 uses `.trigger` on the answer block).
- [open] 2026-12-02 (to WP3) the menu pan must not begin while `session.stage.isHolding` (hold-to-approve pressed, spec 7.3) — it is not part of `session.isPagerLocked`. `HomeStage` consumes `.peek`, `.ask`, `.note(jumpTo:)` and clears only those; `V4Root` must leave them in `session.route` for it. Memory rows open `EntryPeekDrawer(session:entryID:)` as the content of their own `ShDrawer`; it also pushes nested drawers on `session.stage` (sources) — only valid inside Home's drawer host, so Memory should not rely on the source/sent links inside the Peek (they open Home's drawer stack).
- [open] 2026-12-02 (to WP1) ShSheet closed-sidebar backing Rectangle is opaque black (x 0..288 black on every Home screenshot): fill it only while progress > 0.01. WP2 screenshots were taken with that one-line patch applied locally (not committed). Also the `ShDropdownMenu` WP0 popover clips its rows when opened near the bottom (answer-actions-menu); the self-drawn overlay should flip/clamp.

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

### From cards-core (doc 31) to the lead
- [open] Spec conflict, resolved in code: 2.4 rule 5 lists `two` as a deny number word, but 6.1 must accept `two chairs by an open window with a small round table` (also the example in 2.2). `two` is left out of `CardGuard.denyNumbers` and of the lexicon's deny list; `one` and every other number word stay. Confirm or tighten.
- [open] 2.4 rule 4 says "about 15k words ... with their inflections" from SCOWL size <= 35; with inflections that list is 39k. `CardLexicon.words` holds the 16.9k base forms (english + american + british words, so `colour` and `grey` pass: a live run was rejected on them) and `CardLexicon.contains` matches inflections by suffix rules (the same rules in `scripts/gen_card_lexicon.py`), so 6.1's 10k-20k size test holds. A short supplement (`cozy`, `teapot`, `windowsill`, `paintbrush`, `sketchbook`, ...) is listed in the generator.
- [open] 2.4 rule 5 cities: a few time-zone cities are everyday nouns (`wake`, `center`, `resolute`, `reunion`, `oral`, `canary`); `CardGuard.placeExceptions` keeps them as ordinary words. Regions use the two-letter ISO codes only (`World`, `Europe` and other numeric areas are not treated as places).
- [open] `HiToolEnv` got a third defaulted field, `cardLanguage` (the title language for task runs, from the kernel's prompt environment), next to `cards` and `redactionOriginals`; `CardPainting` got `isEnabled` (default true) so a run built while the Paint cards switch is off has no `paint_card`.
- [open] Scene `settings-cards` is reached with `-HiScene page-settings -HiScrollTo settings-cards` (cards-core cannot edit the Debug scene registry); `-HiCardKeyDrawer` opens the key drawer.
- [open] The archive gate is a `postBuildScripts` phase with `showEnvVars: false`: a script phase that lists build settings in the log would print `GRAVITEX_API_KEY` (and `DEEPSEEK_API_KEY`). Keep that flag on any future script phase of the app target.
- [open] Pre-existing, outside cards-core: the DeepSeek client's default `URLSession` caches its requests in `Library/Caches/chat.anet.hi/Cache.db` with the `Authorization: Bearer` header (found by the doc 31 key-hygiene check on the simulator; the image key itself appears 0 times there). Set `urlCache = nil` on the chat / provider session configuration (HiLLM `ChatClient`, HiAgent `DeepSeekProvider` / `URLSessionTransport`). The cards background session sets `urlCache = nil` and no cookie storage.
## Cards (doc 31)

### From cards-home to the lead
- [open] `Packages/HiKit/Tests/HiCoreTests/V4ContractTests.swift` `menuDestinationOrder()` pins the WP0 menu order (7 cases, `settings.index == 6`). Doc 31 1.7 adds `MenuDestination.moments` after `memory`, so on the merged branch the test must read `["home", "tasks", "approvals", "memory", "moments", "insights", "agents", "settings"]` and `MenuDestination.settings.index == 7`. The file is in no stream's ownership list, so cards-home did not edit it; `MenuPanTargetsTests` (owned) already pins the new order. Until the lead applies this two-line change, `scripts/mac.sh test kit` reports these 2 issues and nothing else.
- [open] `Motion.td` has no `pulse` / `pulseMin` tokens (doc 31 1.4 names them). cards-home keeps the values next to the wash (`WashTokens.pulse = 1.0`, `WashTokens.pulseMin = 0.5`, the `ShSkeleton` pulse); move them into `Motion/MotionTD.swift` if the Motion owner wants them catalogued.
- [open] 2026-12-04 (to the HiIntent owner, lead to merge) Add a non-logging preset to `IntentRouter` (`Packages/HiKit/Sources/HiIntent/IntentRouter.swift`), e.g. `public func preset(_ choice: ModeChoice, for input: ContextInput)`: set `manual` and `shown` exactly as `choose` does, but skip `log.record` (and no haptic). `choose` writes "the owner corrected the router to chat" into the `CorrectionLog` and `PersonalBias` whenever the prediction is not chat, so presetting through `NoteSession.chooseMode` made every tap on a talk card train the router toward chat (and fired a second selection haptic). Until `preset` lands the talk-card tap only focuses the composer; then add the one line noted in `CardActions.act(.chat)` and restore the mode-word assertion in `CardsUITests.testTalkCardFocusesComposerWithoutCorrection` (it already checks that the correction log is unchanged). Doc 31 1.5 (`.chat` row) should name `preset`, not `chooseMode`.
- [open] 2026-12-04 (to the lead, doc 31 1.7 / 1.2) Moments caps Dynamic Type at `.accessibility1` for the **grid tiles only** (each day's tiles and their titles; day headers and the empty state scale fully): beyond AX1 the 2-line tile titles broke words mid-way. Please amend 1.7 (and the "pictures do not scale" note in 1.2).
- [open] 2026-12-04 (to the lead, owners.txt) cards-home added two unit-test files for its pure helpers (review finding): `Packages/HiDesign/Tests/HiDesignTests/WashTokensTests.swift` (wash numbers, `WashClock`) and `ANetHiTests/HomeShelfTests.swift` (`CardFit` fit rule / hysteresis, `MomentsMetrics`, `HomeMetrics.cardSide`). Neither is in any ownership list (and `ANetHiTests/Card*.swift` is cards-core's glob, hence the name), so `check-owners.sh cards-home` reports exactly these two paths until `cards-home <path>` lines are added.
- [open] 2026-12-04 (to the lead) `-HiCards <variant>` is now the only switch for the fixture card store (no per-scene default), matching cards-core's `CardWiring` check: card screenshots must pass it, e.g. `scripts/shots.sh cards-home cards-home en light -HiFixture typical-day -HiCards fixture` (the scene table in `CardScenes.swift` lists each scene's variant). A `cards-*` scene without it runs on the live store, which is what the 7.3 live-card check wants.
