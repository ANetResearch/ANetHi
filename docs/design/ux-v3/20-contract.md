# UX v3 WP0 contract (read before starting WP1 / WP2 / WP3)

Source of truth for design: `00-spec.md`. This file is the code contract created by WP0. WP1/2/3 may not edit WP0-owned files (list at the end); additive requests go to the WP0 owner.

## 1. Build, test, screenshots
- `export ANETHI_REMOTE_DIR=work/anethi-<wp> ANETHI_SIM="ANetHi <WP>" ANETHI_SIM_TYPE="iPhone 13 Pro Max"`; `scripts/mac.sh sim-ensure`; then `test` (HiKit tests), `build-sim`, `run-sim`, `check-device`.
- `scripts/shots.sh <wp> <scene> [en|zh-Hans] [light|dark] [extra launch args]` -> `artifacts/ux-v3/<wp>/<scene>.<en|zh>.<mode>.png` (waits for the `tmp/hi-ready` marker written by `DebugScenes`). Install the app first with `run-sim`.
- Lints: `scripts/lint-containers.sh` (spec 1.4 whitelist), `scripts/lint-copy.sh` (hero length, P9 "sent", Locale.current / SF Symbol / emoji / AppleLanguages bans, catalog completeness). Run both before commit.
- `-HiV3 0` shows the v2 `NoteScreen`; default ON in DEBUG, OFF in Release until cleanup.

## 2. Language (HiCore `AppLanguage.swift`)
- `AppLanguage { en, zhHans }` (`lproj`, `locale`, `displayName`, `other`, `isChinese`). `LanguageStore.current` (App Group `ui.language`, default `.en`). `LanguageModel.shared` (`current` is observable, `set(_:)`, `refresh()`); `.appLanguageChanged` notification. `Bundle.hi` / `Bundle.hi(for:)`, `Locale.hi`, `Bundle.resetLanguageCache()`. `HiSharedDefaults.store` (App Group defaults; `useForTesting`).
- Helpers rerouted (read `LanguageModel.shared.current`, so any view calling them in `body` re-renders on a switch): `nL/nF`, `cL`, `L/LF`, `hiL`, all `String(localized:)` in App/HiCore/HiLLM (not Extensions: WP3), `NoteFormat.zh()`, `HiTextRole.isChinese`, `HiDayBreak`.
- SwiftUI root: `.hiLanguage()` (HiDesign) = environment locale + `LanguageModel`. Applied in `ANetHiApp` and must be on `HiRootView`/extension roots. Never `.id(language)`, never write `AppleLanguages`.
- New code: dates `.formatted(... .locale(.hi))`; strings via `V3` (below); no `Locale.current`.
- `SpeechLanguage { zhCN, enUS }`: `current`, `stored`, `mode (.auto/.manual)`, `choice (.auto/.zh/.en, .next)`, `setManual(_:)`, `apply(_:)`, `bootstrapIfNeeded()` (called in `ANetHiApp.init`), `inferInitial()`, `infer(keyboards:systemLanguages:preferred:)`, `locale`, `chipGlyph`, `toggled`. `Transcriber` already reads it.

## 3. Strings
`V3.thread(key)`, `V3.composer(key)`, `V3.strip(key)`, `V3.text(key, table)`, `V3.format(key, table, args...)`, `V3.render(GreetingPolicy.Greeting)`. Tables: `App/Resources/V3Thread.xcstrings` (WP1), `V3Composer.xcstrings` (WP2), `V3Strip.xcstrings` (WP3); 214 spec keys pre-seeded with en + zh-Hans (`scripts/gen_v3_catalogs.py`, one-shot; do not re-run). Every WP may READ every table, edits only its own. Count args are `%lld` (pass `Int`); `appr.high` uses positional specifiers. Deviations from the spec text: `set.speech.auto` uses a middle dot; menu/a11y keys split by use (`menu.*`, `a11y.hi/you/voice/waiting` -> V3Thread; `a11y.stop/mic/plus/sendas*` -> V3Composer; `back.now` stays in V3Strip).

## 4. HiDesign `Conversation/Core` (WP0)
- `ConversationTokens`: spacing, sizes, `Ink` levels, `inkMaxDark`, `ink(_:dark:highContrast:)`, `sideMargin(_:)`, `flattensAging(_:)`; `View.conversationPaper()` (paper without `.background(`).
- `ConversationRole` (display, hero/heroM/heroS, hi/hiOld, you/youOld, live, composer, action, caption, cite, day, mono, digest); `ConversationRole.forHero(HeroStep)`, `.hiTurn(age:)`, `.youTurn(age:)`. `ConversationTypography.spec/size/lineHeight/uiFont`. Ordering clamp: hero, heroM >= hi x 1.12; heroS floored at hi (decision: spec table 22 < hi 24 contradicts the invariant; flip `heroSFloorsAtHi`). zh cascade to PingFangSC. Views: `.conversationText(role, ink:)`, `.conversationFont(role)` (caption/day/mono use `mutedForeground`; Bold Text -> Medium).
- `HeroStep.of(String, AppLanguage)` lives in HiCore (testable).
- `TextAction(title, secondary:, action:)`, `HoldWord(title, onAssistive:, onConfirm:)` (600 ms hairline fill, rigid haptics, VO default action = `onAssistive`, use a confirm alert), `PulseDotAdapter`.
- `ConversationMotion`: `Moment` (M1..M16), `animation(_:reduceMotion:)`, `transition(_:reduceMotion:)`, `stagger(wordCount:)`, `perform`, `.conversationAnimation(_:value:)`, `ConversationHaptics`. `Motion.lift` added. Use `@Environment(\.conversationReduceMotion)` (system OR `-HiReduceMotion`); `accessibilityReduceMotion` cannot be overridden.
- `panel-right` icon: `LucideIcon.panelRight` (`Icon(.panelRight)`).
- Lint rule: in `Conversation/**` and `App/Sources/{Thread,Composer,Strip}` no `.background(`, `RoundedRectangle`, `.clipShape(`, `Capsule(`, `Circle()` except in `FramedThumb.swift`, `MicButton.swift`, `WaitingLine.swift`.

## 5. HiCore `GreetingPolicy`, `MicGesture`
- `GreetingPolicy.decide(Context) -> Decision (.none(Reason) | .greet(Greeting))`, `recordGreeting`, `recordUnsolicited`, `load()/save()`. Rules: one per cold open / >30 min away; none within 30 min of the last; never the previous text (silent `noFreshText` instead); question forms only after 3 statements and once per 4; "silent for 90 s" interpreted as: no greeting within 90 s of ANY unsolicited Hi line (call `recordUnsolicited` for tips/setup); capture entries, quiet greeting, busy, high-risk waiting (the bar is the first sentence) -> none. `Greeting { key, args, captionKey, action(.none/.review/.pairNow/.switchToChinese), isQuestion, isFirstRun }`; keys are V3Thread keys. Never stored as a memory.
- `MicGesture` (struct, HiCore): `handle(Input) -> [Effect]`; `state`, `isListening`, `isRecording`, `isLocked`, `showsStop`, `showsDiscardDone`, `disablesPager`, `holdThreshold = 0.28`. Inputs: touchDown/touchUp/touchCancelled/holdTimer/donePressed/discardPressed/interrupted/startFailed/externalStop. Effects: warmUp, startRecording(locked:), stopAndSave(offerUndo:), discardRecording, cancelWarmUp, haptic. (The v2 enum was renamed `HiMicGesture`.)

## 6. `NoteSession` (App/Sources/Session, `@MainActor @Observable`)
Created by `HiRootView` (`NoteSession(model:)`, or fixture via `DebugScenes.session(for:)`). WP1 `ConversationPage(session:)`, WP2 `ComposerZone(session:)`, WP3 `StripView(session:onSelect:)`, `TabPageHost(session:destination:)` receive it.
- Wiring: `model`, `store`, `isFixture`, `thread: ThreadState` (WP1 fills), `composer: ComposerState` (WP2), `shell: ShellState` (WP3), `player: InlinePlayer`, `now`, `calendar`. Extensions in WP files may add methods; stored state goes in the three state classes.
- Stream: `entries`, `hasMoreBefore/After`, `isLoaded`, `start() async` (idempotent), `loadEarlier()`, `loadLater()`, `entry(_:)`, `fullText(_:)`, `markSeen(_:)`, `refreshToday()`, `scrollRequest`, `requestScroll(_:anchor:animated:)`, `highlightID`, `pulse(_:)`, `jumpToLatest()`, `jumpToDay(_:)`, `jump(to:)`, `search(_:range:limit:) async -> [MemoryHit]`, `parseRange(_:)`, `stats() -> Stats(keptToday, memories)`.
- Composer state: `draft`, `intent: SendIntent (.keep/.ask/.handOver, labelKey)`, `intentIsManual`, `attachments: [PendingAttachment]`, `isComposerFocused`, `isAttachMenuOpen`, `focusRequest`, `trimmedDraft`, `canSend`, `attachLimitReached`, `requestFocus()`, `selectIntent(_:)`, `clearDraft()`, `addAttachment`, `removeAttachment`.
- Sending: `send(_ intent: SendIntent? = nil) async -> SendReceipt?` (clears draft first, persists, restores draft + `notice = .saveFailed` on failure), `ask(_:range:)`, `redoAsk(_:)`, `handToAgent(_:)`, `handToAgent(fromEntry:)`.
- Capture (MicGesture.swift): `mic`, `capture: CaptureState (.idle/.pressing/.recording(locked:)/.showAndTell)`, `isListening`, `isPagerLocked`, `recordingLevel`, `recordingStartedAt`, `recordingElapsed(at:)`, `micTouchDown()`, `micTouchUp()`, `micTouchCancelled()`, `micDone()`, `micDiscard()`, `voiceUndo: VoiceUndo?`, `undoVoice()`, `warmUpHandler` / `cancelWarmUpHandler` (WP2 hooks `LiveSpeech.prepare`), `attach(_ AttachVerb)`, `paste() -> PasteOutcome`, `addPickedImage(_:title:)`, `pickerRequest: PickerRequest?` + `pickerHandled()`, `toggleSpeechLanguage()`, `speechLanguage`. Engine interruptions, AppModel notices/errors and the `anethi://note` focus token are observed internally.
- Turn actions: `copy(_:)`, `shareString(_:)`, `delete(_:)` (engine Undo row), `undoDelete(_:)`, `pin(_:_:)`, `editText(_:to:)`, `toggleInfo(_:)` / `infoText`, `showSent(_:text:)` / `sentVersion`, `retryVoice(_:)`, `retrySave(_:)`.
- Waiting: `pending` (CommandCenter; fixtures derive from the stream), `waiting`, `highRiskWaiting`, `queued`, `unreadCount`, `showsStripDot`, `hub: CommandHub?`, `isPaired`.
- Greeting/language: `greeting` (render with `V3.render`), `evaluateGreeting(trigger:)`, `sceneChanged(_:)`, `noteCaptureEntry()`, `quietGreeting` (App Group `ui.quietGreeting`), `language`, `setLanguage(_:)`.
- Bus: `route: ShellRoute?` + `navigate(_:)` (WP1/2 send; WP3 `HiRootView` consumes and calls `routeHandled()`); `ShellRoute { openStrip, closeStrip, tab(StripDestination), pairing, note(jumpTo:), memory(day:) }`; `notice: SessionNotice?` + `say(_:)` (keys, language-live: saveFailed, nothingToPaste, micDenied, cameraUnavailable, voiceStartFailed, noSpace, text).

## 7. Stubs (signatures are frozen)
```
struct HiRootView: View            { init(model: AppModel, session: NoteSession? = nil) }                     // WP3
struct StripPager<Note: View, Strip: View>: View { init(isOpen: Binding<Bool>, isLocked: Bool = false, @ViewBuilder note: () -> Note, @ViewBuilder strip: () -> Strip) } // WP3
struct ConversationPage: View      { init(session: NoteSession) }                                              // WP1, embeds ComposerZone
struct ComposerZone: View          { init(session: NoteSession) }                                              // WP2
struct StripView: View             { init(session: NoteSession, onSelect: @escaping (StripDestination) -> Void) } // WP3
struct TabPageHost: View           { init(session: NoteSession, destination: Binding<StripDestination?>) }    // WP3
```
`HiRootView` obligations: `.hiLanguage()`, `.v3DebugHooks(session:)`, `session.sceneChanged`, consume `session.route`, `scrollDisabled` when `session.isPagerLocked`, `.task { await session.start() }`.

## 8. DebugScenes (DEBUG)
`DebugScenes.register(name:handler:)` with `handler: @MainActor (NoteSession) async -> Void`; each WP implements `V3ThreadScenes.register()` / `V3ComposerScenes.register()` / `V3StripScenes.register()` (already called by `bootstrap()`). Scenes run after `session.start()`; ready marker 0.7 s later. Parsed args in `DebugScenes.launch` (fixture, scene, language, appearance, dynamicType, reduceMotion, clock, greeting, paired, liveScript, pause, stripOpen, tab, tapReveal); `DebugScenes.pauseFraction("send-lift")`; `-HiFixture` names map through `StreamFixtures.named` (WP1 owns; `dense-day`, `six-months`, `waiting-*`, `unpaired`, `paired-demo` currently reuse `everyState`/`large`). Without `-HiLang` scene launches force English.

## 9. Slip content
The v2 `SlipRegistry` stays for v2. Only WP1 replaces provider content (chrome-agnostic `SlipContent.swift`); WP2/WP3 do not register slip content.

## 10. Ownership after WP0
WP0-only: `Conversation/Core/**`, `HiCore/{AppLanguage,SpeechLanguage}.swift`, `HiCore/Conversation/**`, `Session/**`, `Debug/DebugScenes.swift`, `DebugLaunch.swift`, `ANetHiApp.swift` language/debug lines, `HiView.swift`, `project.yml`, lint/shots scripts, `docs/.../20-contract.md`. WP1: Thread, V3ThreadScenes, V3Thread catalog, `StreamFixtures.named`. WP2: Composer, V3ComposerScenes, V3Composer catalog. WP3: Shell (not `V3Flag`), Strip, V3StripScenes, V3Strip catalog, extensions, `Localizable/InfoPlist/AppShortcuts` catalogs.

## 11. Known gaps
v2 views still format dates with the system locale (`.formatted(date:time:)`); Extensions' direct `String(localized:)` (ShareSlip) and extension catalogs follow WP3; HiDesign unit tests for the typography clamp are not run by `mac.sh test` (HiKit only).
