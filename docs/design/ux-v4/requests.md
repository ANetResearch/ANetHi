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
- [open] `Menu/V4Root.swift`, `Pages/PageHost.swift`, `Menu/MenuState.swift` are placeholders: replace bodies, keep signatures. Sidebar content is a stub (no logo, no badges, no footer pairing row).
- [open] Window pan: read `ShOverlayRegistry.shared.isAnyPresented` and `MenuPanExclusions.shared.contains(pointInWindow)` in `gestureRecognizerShouldBegin`; `MenuPanTargets` has constants + naive functions to extend/test.

## WP1

## WP2

## WP3
