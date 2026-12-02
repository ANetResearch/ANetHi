# ANet Hi UX v3 — audit of the v2 "endless note" build

Date: 2026-12-02. Scope: read-only audit of the v2 implementation against the owner's new direction (big conversational text, pi.ai-style, a single clean note page, swipe-left reveals a few tabs and a settings icon, English-first with Chinese switchable). Nothing was modified.

Sources read: `docs/design/ux-v2/00-spec.md` (skimmed), screenshots `artifacts/ux-v2/polish/{typical,first-run}-en-light.png`, `artifacts/ux-v2/merged/{dense-day,index-top}-en-light.png`, and the code listed in each section. Line numbers are from the tree as of this audit.

Short verdict:
- The data layer, capture engines, command hub, privacy and Ask pipeline are presentation-free and stay. Roughly 70% of v2's code by value is engine.
- The presentation layer (the `Note/` view files, `HiDesign/Note/*`, the Note typography roles and `Index/*`) is built around three ideas the owner is rejecting: a 44pt left time rail, boxed "slips" with mono label bars, and a dense chronological log. It should be rebuilt, not tweaked.
- Two things are not presentation and need engine work: (a) UI language is "follow system" in about 30 separate places, so an in-app language switch needs a central mechanism; (b) transcription has no live stream and its locale is tied to the system language.

---

## 1. Inventory of the v2 surface

Layout (all in `App/Sources/Note/NoteScreen.swift` unless noted). There is no NavigationStack or TabView: `HiView` (`App/Sources/HiView.swift:5-16`) just renders `NoteScreen`.

### 1.1 Screen skeleton

| Element | Where | Notes |
|---|---|---|
| NoteScreen root: ZStack of stream + two calendar dropdowns | NoteScreen.swift:34-123 | Owns all sheets, covers, dialogs, photo picker, cold-start anchoring task (52-71). |
| Stream: `ScrollView` > `LazyVStack(pinnedViews: .sectionHeaders)` of day sections | NoteScreen.swift:163-224 | `DaySection.build(store.entries)` is recomputed in `body` on every render (171). |
| Top bar (safeAreaInset top) | NoteScreen.swift:244-263 | `HiNoteHeader` + optional `FilterChips`. |
| Bottom (safeAreaInset bottom) | NoteScreen.swift:289-353 | Jump-to-latest chip, tray, notice, `/` list, composer. |
| Margin rule (vertical line at x=54) | `HiMarginRule` / `.hiMarginRule()` HiDesign/Note/NoteSupport.swift:60-77; applied NoteScreen.swift:199, Index, tray | The v2 "signature". |
| Ruled line above composer | `HiRuledLine` NoteSupport.swift:83; HiComposer.swift:209 | |
| Empty page text | `HiEmptyPage` HiWaveform.swift:28; used NoteScreen.swift:238 | "This page is empty. Say something and I'll keep it." |

### 1.2 Header (`HiNoteHeader`, HiDesign/Note/HiNoteHeader.swift)
- Smile logo, 24pt, brand red (174-187): tap = jump to latest, long-press 0.5s = open Archive (E4).
- `ANET HI` caps mono title (146), swaps to `SEARCH` in search mode.
- `Waiting N` chip when pending > 0 (150-152) -> expands tray.
- Search icon (MorphIcon search/x) (153-155); ellipsis "More" (156) -> `confirmationDialog` with Filter by type / Jump to date / Export today / Open profile (NoteScreen.swift:100-106).
- Two decorative "lower sheet edges" under the header, 3pt tall, 0.5pt border (198-214). Hidden after scroll; header becomes `.bar` material (162-168).
- Filter chips row: All, Voice, Shots, Links, Tasks, Asks, Pinned (NoteScreen.swift:266-286).

### 1.3 Day breaks (`HiDayBreak`, HiDesign/Note/HiDayBreak.swift)
- Dashed rule across the page with centred mono caps `WED 02 DEC . 7 ITEMS v` (399-431); broken at the margin rule x=54.
- Sticky (pinned section header). Tap = open calendar dropdown (today) or expand (folded day).
- Older than 3 days (`HiNote.foldAfterDays`, NoteTokens.swift:233) fold to one line `NOV 28 . 12 . 3 voice 4 shots >`. Summary built in `NoteFormat.daySummary` (App NoteSupport.swift:92-100).
- Calendar dropdown + custom range dropdown (`CalendarDropdown`, NoteCovers.swift:173).

### 1.4 Rows (`EntryRow` NoteRows.swift:17-49; dispatch on `StreamEntry`)

| Row | Where | Visible parts |
|---|---|---|
| Plain line `LineRow` | NoteRows.swift:109-228 (file offsets +50 in cat view; real lines ~59-170 of the lower half) | 16pt Geist text, 6-line clamp + Expand chip, tap = inline edit (>8 lines = E1 full editor), SAVED/NOT SAVED stamp, pin icon, rewrite block "Changed from: ... Revert", Hi annotations, info/"what the model got" blocks. |
| Slip `SlipRow` | NoteRows.swift (`struct SlipRow`) | Margin row + ask question text + `SlipBody` + annotations + notes. Swipeable only for voice/shot/photo/link/file/ask and not while live. Marks seen after 1s on screen (`.task(id: unread)`). |
| STACK cluster `ClusterRow` | NoteRows.swift (`struct ClusterRow`) | `HiSlip(label: STACK)` with up to 4 thumbs; tap expands members. |
| Screenshot summary `SummaryRowView` | NoteRows.swift | One mono line "3 screenshots saved . 2 duplicates merged >". |
| Undo row `UndoRowView` -> `HiUndoRow` | HiUndoRow.swift | 5s countdown "Deleted . Undo". |
| Hidden run `HiddenRowView` | NoteRows.swift | `. . . N hidden` (search). |
| Margin row `HiMarginRow` | HiDesign/Note/HiMarginRow.swift:18-79 | 44pt left rail: HH:mm time (mono 11pt), source icon (Lucide 12), red unread dot. At AX sizes the rail disappears and time/icon go above the content (33-45). |
| Hi annotation `HiMarginNote` | HiMarginNote.swift | Mono 12pt gray note with a 1pt left rule; tap reveals accept/discard/redo. |

Slip chrome (the boxed "card"): `HiSlipChrome` HiSlip.swift:5-60: 1px border, `ShRadius.sm`, 24pt muted label bar in mono caps (`VOICE`, `SHOT`, `LINK`, `ASK`, `TASK`, `APPROVE`, `RESULT`, `FILE`, `DAY NOTE`, `SHOW & TELL`, `STEP 1/3`), stamp box top-right (`DONE`, `FAILED`, `WAITING` inverse), chevron to collapse.

Slip bodies (App/Sources/Note/NoteSlips.swift): `VoiceSlip` 80-144 (play button + fake waveform + 2-line transcript + Expand), `MediaSlip` 148-193 (56pt thumb + text), `LinkSlip` ~206, `TellSlip` ~233 (<=4 keyframes), `FileSlip` ~274, `DayNoteSlip` ~301, `RegistrySlip` ~316 (provider-supplied content), `SlipNotes` ~363, `AskSlip` ~390 (range chip, streamed answer, `[n]` citations, privacy line "Used 2 memories . 2 redacted / Sent to DeepSeek, restored here", "Ask more..."). Ask parts in HiDesign/Note/HiAskParts.swift. Live slip (recording / task / approve / share) `HiLiveSlipView.swift` is a Live Activity preview mock, used by `NoteGallery`.

Command slips (App/Sources/Command): `TaskDraftSlipView` (TaskDraftSlip.swift), `TaskProgressSlipView` (steps with CKStepIcon, TaskProgressSlip.swift), `ApprovalSlipView` (risk cells, Deny / Allow once + menu, `HiHoldToConfirm` for high risk, ApprovalSlip.swift:115), `ResultSlipView` (ResultSlip.swift), `TrustPickerView` (T0-T3), `PendingTrayHost` (tray; `HiHoldToConfirm` line 99). Onboarding slips (`OnboardingSlips.swift`): STEP n/3, SETTING (with Undo), PERMISSION, SETUP.

### 1.5 Tray (待办夹 / "Waiting")
`TrayView` NoteScreen.swift:385-427; real host `PendingTrayHost` (Command/PendingTrayHost.swift:11-60); chrome `HiPendingTray` (HiDesign/Note/HiPendingTray.swift): pinned above the composer, top border, margin rule passes through. Content: approval cards (one expanded, "N more waiting"), clarify rows, `QUEUED` (before pairing: "N to send", never "sent"; after pairing: Review / Send all).

### 1.6 Composer (`HiComposer`, HiDesign/Note/HiComposer.swift, 528 lines)
Modes (119): `idle, typing, recording(locked:), attach, showAndTell, search`.
- Ruled line + 52pt row; left 60pt rail area holds the pulse dot (recording) or search icon (206-231, 324-337).
- Text field (366-388): Geist 16, `axis: .vertical`, 1...6 lines, blinking custom cursor when unfocused (100-113). Prompt "Write, or hold to talk". Return = save (default) or newline per setting (`hiEnterSaves`); keyboard toolbar "Return New line" button (222-230); paste-with-newline hack that saves on a trailing "\n" (519-527).
- Main button (437-461, 471-504): MorphIcon mic <-> arrow-up <-> stop <-> x. Mic gesture is a `DragGesture(minimumDistance: 0)`: tap = start and lock; hold >=280ms = hold-to-talk, release saves; drag left >80pt = cancel; drag up >60pt = lock. Send button is a `Menu` with primaryAction = Save and secondary Ask Hi / Hand to agent (438-445).
- `+` button (416-435) -> attach mode: chips Photo, Screenshot, Show & Tell, Paste, Camera, `More /` (235-247, 290-309).
- Accessory chips (235-273): `Ask Hi` (primary when text ends with ?/？), `Hand to agent` (appears if `NoteFormat.looksLikeCommand`), date parse chip (NSDataDetector, 180ms debounce), paste chip, `Range NOV 24 - 30` scope chip (search).
- Recording field (390-412): clock, 28-bar level meter (`HiLevelMeter`, 50-97, 20fps Canvas), "Slide left to cancel / Slide up to lock". A `transcript` parameter exists (139, 404-406) but `NoteBottom` always passes `""` (NoteScreen.swift:339), so there is no live transcript anywhere.
- Show & Tell field (343-351): "SHOW & TELL 00:12 / Recording the screen . listening too".
- Search mode: same field with scope chip; `Return` = search (`NoteViewModel.searchChanged` NoteViewModel.swift:482).

### 1.7 Slash commands
`/` typed at start of the composer (NoteScreen.swift:311 -> `SlashList` 357-381). Deterministic list from `OnboardingCommands.slashCommands` (App/Sources/Onboarding/OnboardingCommands.swift:34-60): `/settings cloud` (toggle, leaves a SETTING slip), `/settings model`, `/permissions`, `/backup`, `/deleted`, `/archive`. Triggers include hard-coded Chinese strings (`设置 云端提问`, `权限`, `备份`, `最近删除`, `档案`).

### 1.8 E1 / E2 / E4 containers
- E1 `EditorCover` fullScreenCover (NoteCovers.swift:10-47): Cancel / EDIT / Done + ruled line + TextEditor; zoom transition from the row (`ZoomDestination` NoteScreen.swift:146).
- E2 `MediaCover` (NoteCovers.swift:49-127): image with `MagnifyGesture` + drag-to-dismiss + double-tap zoom, `VideoPlayer`, `QuickLookView` for files (129).
- E3 camera `CameraPicker` fullScreenCover (146).
- E4 Archive `IndexView` as a `.sheet` with detents `[.medium, .large]` (NoteScreen.swift:97-99; IndexView.swift): "the back of the note". Sections `ArchiveSection` (OnboardingCommands.swift:4): this phone, cloud answers, advanced (endpoint/key/model/test), privacy (sent today, on-device model, sensitive toggle), permissions, faster entries (`FasterEntries`), agents, display (margin +1, return key, launch), deleted (7 days), about. Searchable ("Find a setting"). Every change is written back to the note as a SETTING slip with Undo via `SettingsLedger` (SettingsLedger.swift:77-110). Route: `HiRoutes.openArchive` posts a notification (OnboardingCommands.swift:13-21) which NoteScreen listens to (96).
- Dialogs: More (NoteScreen.swift:100), Range for Ask (107), Range scope (117).

### 1.9 Gestures and interactions (complete list)

| Gesture | Where | Behavior |
|---|---|---|
| Row horizontal swipe | `HiSwipeRow` HiSwipeRow.swift:16-92, attached to `LineRow` and swipeable `SlipRow` | `DragGesture(minimumDistance: 16)` in `.simultaneousGesture`; direction locked on first crossing (needs |dx| > 1.2x|dy|); right = Delete, left = Pin; commit at 80pt with rubber band past 80, cap 140; haptic on arm. Exposes actions to VoiceOver via `.hiSwipeActions()` (96-117). |
| Long-press row | `EntryRow` NoteRows.swift:33 `.contextMenu { RowMenu }` | Copy, Pin/Unpin, See what the model got, Share, Info, Delete (line), per-kind menus for slips; Expand for clusters. |
| Tap line text | LineRow | inline edit (or E1 if >8 lines) |
| Tap slip label bar | HiSlipChrome | collapse/expand |
| Tap thumb / Tell keyframe | MediaSlip, TellSlip | `openMedia` -> E2 with zoom transition |
| Tap play | VoiceSlip | `InlinePlayer` (NoteSlips.swift:10-44), no sheet |
| Tap logo / long-press logo | HiNoteHeader.swift:179-180 | jump latest / open Archive |
| Tap day break | HiDayBreak | calendar / expand folded day |
| Pull to refresh | NoteScreen.swift:203 | `store.loadEarlier()` |
| Scroll-dismiss keyboard | NoteScreen.swift:200 `.scrollDismissesKeyboard(.interactively)` | |
| Mic hold / slide-left / slide-up | HiComposer.swift:471-504 | see 1.6 |
| Hold to confirm 0.6s | `HiHoldToConfirm` (154 lines) | high-risk approvals |
| Annotation tap | HiMarginNote.swift:43 | accept / discard / redo |
| Dismiss calendar by tapping outside | NoteScreen.swift:39, 43 | |
| Back-tap / Control Center / widgets / share extension / App Intents | `Intents/`, `Extensions/*`, `LiveActivityBridge.swift`, `FasterEntries.swift` | Entry points; unaffected by presentation (but see section 4.5). |

Motion: `Motion.smooth / smoothOut`, `.blurFade`, `hiLand` entrance (HiDesign/Note/NoteSupport.swift:24-55), `MorphIcon`, `PulseDot`, `HiStamp` drop-in; all with Reduce Motion fallbacks.

### 1.10 Typography and layout tokens (Theme/NoteTypography.swift, NoteTokens.swift)
Roles: `note` and `noteStrong` 16pt (line 24/28 zh), `answer` 15, `margin` 12/13 mono, `stamp` 11/12 mono caps tracked, `time` 11 mono. `relativeTo` Dynamic Type, caps: stamp/time `.xxxLarge`, others `.accessibility5` (298). Geometry: rail 44, gutter 16, contentX 60, ruleX 54, rowGap 12, clusterGap 6, labelBar 24, minHit 44.

---

## 2. What is "traditional" in v2 (what the owner is reacting to)

Reference: `typical-en-light.png`, `dense-day-en-light.png`, `first-run-en-light.png`, `index-top-en-light.png`.

1. **Type scale is a normal app scale, not a grand one.** The note text is 16pt (NoteTypography.swift:259) with the Hi voice at 12pt mono and chrome at 11pt. On a 6.7" iPhone 13 Pro Max, that is body-copy size. The screenshots show the conversation as small paragraphs; the owner asked for "big conversational text". Nothing is ever display-sized; there is no tier above 16pt except none at all.
2. **Boxed cards everywhere.** In `typical-en-light.png` the ASK and LINK entries, and in `dense-day-en-light.png` every FILE / TASK / RESULT / APPROVE entry, sits inside a bordered rounded rectangle with a grey mono label bar (`HiSlipChrome`, HiSlip.swift:34-35). Stacked boxes read as a feed of cards or a log viewer, which is exactly "traditional". pi.ai has no boxes: speech is text on the page.
3. **The 44pt left time rail + vertical margin rule.** `HiMarginRow` (HiMarginRow.swift:47-53) spends 60pt of a ~430pt width (14%) on a column of tiny `11:20` timestamps and source icons, with a grey vertical rule at x=54 running the full height (`typical`, `dense-day`, `first-run`). This is a ledger/IDE-gutter pattern. It also steals line width, which is why the large text in the screenshots wraps early ("What did we decide about the quote / last week?").
4. **Dashed day-break rules in caps mono.** `WED 02 DEC . 7 ITEMS v` (`typical`, `dense-day`) is a sticky database-style section header that gives the page the feel of a report. Folded days (`NOV 28 . 12 . 3 voice 4 shots >`) are an index, not a conversation.
5. **Toolbar-style header.** `HiNoteHeader`: red smile + `ANET HI` caps mono + `Waiting 3` chip + search + ellipsis, with decorative lower-sheet edges (see `first-run`). It is a conventional app bar with actions, so the page is never just the page. The "More" ellipsis opens a stock confirmationDialog.
6. **Mono everywhere for Hi.** Hi's voice is 12pt Geist Mono (annotations, privacy line, citations, steps, stamps). Mono in `typical` ("Used 2 memories . 2 redacted", "Ask more...") reads as developer tooling and as small print; Hi is the main character in a pi.ai-style conversation and is currently whispering in footnotes.
7. **Chips and stamps as UI vocabulary.** Outlined chips (Range, Ask Hi, Hand to agent, Expand, Retry, Reassign, Deny/Allow once) and square stamp boxes (`DONE`, `FAILED`, `WAITING`) in `dense-day` are button-heavy form UI. The Allow once + chevron split button is a toolbar control.
8. **Composer is an input form, not a voice-first moment.** Underlined text row with a mic and a plus on the right (`typical`); the `+` expands a row of six outlined chips; mic gestures need explanatory copy ("Slide left to cancel / Slide up to lock"). It is competent but not the pi.ai move of a single large calm affordance.
9. **Density.** `dense-day` shows ~5 entries per screen with a pinned tray and composer eating ~30% of height. A note-like page should breathe: whitespace is the luxury material.
10. **Archive as a long settings list.** `index-top-en-light.png` is a standard grouped settings page (section header, rows, toggle, chevrons) in a medium/large sheet. It is tidy but is exactly the "traditional" iOS Settings. The owner wants a settings icon revealed by swiping, not a scrolling form.
11. **First-run page is mostly empty rail** (`first-run-en-light.png`): a vertical rule, a floating day break mid-screen and one boxed STEP 1/3 card. The page is clean but not confident; no hero text.
12. **Concept clash:** header says `ANET HI` caps-mono; stamps say `SAVED`; slips say `VOICE`. The visible grammar is labels about the data (what type of record), not conversation (who is speaking). The conversation concept ("global conversation, like an interactive note") is expressed only in the filing system.

What is not traditional and should be kept: restraint in colour, Geist, ink-on-white, motion language.

---

## 3. Reusable engine

### 3.1 Safe to keep untouched

| Area | Files | Why safe |
|---|---|---|
| Vault, tables, SQL, records | `Packages/HiKit/Sources/HiCore/Stream/{VaultSQL,VaultTables,Records}.swift`, Vault v2 | Pure data. No UI types. |
| Projection | `Stream/Projection.swift` (350) | Turns records into `StreamEntry`, derives clusters, summaries, day counts, fold rules. Output is value types. |
| `NoteStore` + `NoteStreaming` protocol | `Stream/NoteStore.swift` (801), `NoteStreaming.swift` | `@Observable`, window <=400 rows / 90 days (NoteStore.swift:24-25), `window(around:)`, `loadEarlier/Later`, `submitText`, `ask` -> `AsyncStream<AskEvent>`, delete/undo (7-day), pin, annotations, settings events, enrichment, housekeeping. Takes `askProvider` and `enrichers` closures, so the LLM is injected (AppModel.swift:89-101). |
| Stream models | `Stream/StreamEntry.swift` | `StreamEntry`, `SlipModel`, `NoteLineModel`, payloads, `SourceIcon`, `StampKind` are plain Sendable values. The view layer only maps them (App NoteSupport.swift:25-65). A different presentation can consume exactly the same `entries`. |
| Fixtures | `Stream/FixtureData.swift`, `App/Sources/StreamFixtures.swift` | Reusable for v3 screenshots. |
| Capture engines | `VoiceRecorder` (recording), `ShowAndTell`, `ScreenshotIngestor`, share extension, Intents, `PermissionCoordinator` (Onboarding) | UI-independent callbacks (`onFinished`, `onAnnotate`, `onChange`, `onNotice`, `onError`) wired in AppModel.swift:60-66. |
| Command / approvals | `CommandHub` (HiCore), `ANetClient`, `UnpairedANetClient`, `DemoANetClient`, `CommandSlips.register`, `TaskRecord/ApprovalRecord` states, trust T0-T3 logic | The queued-never-pretend-sent rule lives here: `CommandStrings.texts.queuedNote` (CommandSlips.swift:61-70) and `PendingTrayHost.queuedRow` (PendingTrayHost.swift:~43-55). Only the SwiftUI slip views (`*Slip.swift`, `TrustPickerView`, `CommandKit`) are presentation. |
| Privacy | `PrivacyEngine`, `HiPrivacyModel`, `HiBrain` allowSensitive and detectors, outbound check (HiCore/Privacy.swift) | Behind `askProvider`. Citations and the "Used N . M redacted . Sent to DeepSeek" line come from `AskPayload.used/redacted/blocked/model`. |
| Ask pipeline | `NoteStore.ask` (NoteStore.swift:696-748), `AskEvent`, `HiBrain.askEvents`, `redoAsk` | Persists the question first, streams text, citations, privacy event. `NoteViewModel.ask` (NoteViewModel.swift:230-253) only drives scroll and haptics. |
| Settings | `HiSettings` (Settings.swift), `SettingsLedger` (SettingKey/undo), `Keychain` | Data and logic. Keep, add a `language` and a `speechLocale` key (see 4.4). |
| Live Activity bridge | `LiveActivityBridge.swift` | Independent of the page; `updateTranscript` (56) already exists to receive live text. |
| Design tokens / fonts / motion / icons | `Theme/Tokens.swift`, `Typography.swift`, `Motion/Motion.swift`, `Icons/*`, `Components/Sh*.swift`, bundled Geist | Rule-compliant primitives; extended not replaced. |

### 3.2 Where presentation logic is entangled with data/state (needs untangling)

1. **`NoteViewModel` (677 lines) mixes engine-facing logic and v2-specific view state.** Keep the first group; the second belongs to v2 chrome:
   - Engine-facing and reusable: `send`, `ask`, `handToAgent`, `mic/startVoice/stopVoice/syncCapture`, `plus/paste/addAttachment`, `delete/pin/editText/copy/shareString`, `redoAsk/redoAnnotation`, search/filter/range (`activeRange`, `setRange`, `beginSearch`, `searchChanged`), `pending`, `unreadCount`, `exportToday`, `retryVoice`, `parseChips`/`detectDate`.
   - v2 presentation state: `scrollRequest`, `highlightID`, `farFromBottom`, `scrolled`, `coldAnchoring`, `trayExpanded`, `showCalendar/showCustomRange/showMoreDialog/showRangeDialog/showScopeDialog`, `showFilters`, `expandedClusters/expandedSlips/collapsedSlips`, `infoText/sentVersion`, `editingLineID`, `fresh`, `undoSeconds`, `jump(to:)`/`jumpToDay` (these peek into fold state and clusters, lines 154-200), `debugElapsed/debugLevel`.
   Recommend splitting into `NoteSession` (engine facade) and a thin per-design view model.
2. **`HiComposer` owns behaviour.** Mic gesture state machine (471-504), newline-vs-send hack (519-527), mode transitions and keyboard focus are inside a HiDesign view. v3 needs a new composer but must reuse the `MicGesture` semantics and `NoteViewModel.mic()`. Extract the gesture/mode logic into a testable type.
3. **`HiTextRole` / `HiDayBreak` / `NoteFormat` decide language from `Locale.current`** (NoteTypography.swift:255; HiDayBreak.swift:365; App NoteSupport.swift:77). These are view-time reads of the system locale; they will not follow an in-app switch (see 4.4).
4. **Strings are baked into the data at write time.** Annotations and stamps' text are created in the language of the moment: `CommandStrings.texts` (queued note, result note, failed note), `voice.onAnnotate` strings (VoiceRecorder.swift:179-180, ShowAndTell.swift:40-55), `store.annotate(... nL("Not on ANet yet ..."))` (NoteViewModel.swift:~268), default titles from `Titler` (HiCore/Titler.swift). After a language switch, existing annotations keep the old language. For v3, either store annotation *keys* with args (preferred) or accept that old annotations stay as written and document it.
5. **Day folding, STACK clustering and "showsTime" (rail time vs icon) are computed in the engine for the rail layout** (`SlipModel.showsTime`, `NoteLineModel.showsTime`, `DayBreak.folded`, `ClusterModel`, `SummaryRow`, `HiddenRun`). These are data-side presentation hints. A conversational page may want no day folding in the main view, fewer clusters and no per-row time. Projection's fold/cluster rules should become options on `StreamFilter` or a `StreamStyle` parameter instead of fixed; everything else stays.
6. **`SlipRegistry` / `SlipContentProvider` returns `AnyView` with `ownsChrome`** (SlipRegistry.swift:5-46). The provider protocol binds Command and Onboarding slips to the boxed `HiSlip` chrome. Their content views call `HiSlip(label:...)` directly (e.g. ApprovalSlip.swift, TaskDraftSlip.swift). v3 needs a chrome-agnostic provider (return semantic content, not chrome).
7. **`PendingItem`/`pending` is derived in the VM from stream stamps** in the fixture path (NoteViewModel.swift:623-636) and from `CommandCenter.pending` in the real path (NoteScreen.swift:391-396). Two sources of truth; collapse to the CommandCenter one plus a fixture implementation.
8. **`DaySection.build(store.entries)` is computed inside `NoteStreamView.body`** (NoteScreen.swift:171) so any observation change (including `vm.scrolled` hits via `.environment(vm)` reads) recomputes sections over <=400 entries. See performance in 4.3.
9. **`NoteGallery.swift` (App) and `NoteDebug`/`LiveScript`** are v2 test harnesses tied to `HiLiveSlipView`, `HiComposer`; they'll need re-pointing (tooling only).

---

## 4. Hard constraints for v3

### 4.1 Gesture conflicts

Target: a page-level horizontal swipe (left) reveals tabs and a settings icon. What already competes for horizontal movement or for the same touches:

| Competitor | Where | Risk | Recommendation |
|---|---|---|---|
| Row horizontal swipe (delete/pin) | `HiSwipeRow` (`simultaneousGesture`, 16pt threshold, 1.2x ratio) on every plain line and capture slip | Direct conflict: a left swipe on a row means Pin today, and a left swipe on the page would mean "reveal tabs". Both would fire (simultaneous). | **Drop row swipes** in v3; move Delete/Pin to long-press menu (already exists in `RowMenu`, NoteRows.swift:56-105) and VoiceOver custom actions. A conversation page should have one horizontal gesture: the page. If a row action must stay, require a system-style edge: page-reveal begins only from the right edge region or from non-row areas, which is worse. |
| `ScrollView` vertical pan | NoteScreen.swift:173 | A page-level `DragGesture` competes with the scroll view. Use a horizontal-only recogniser: either a `UIPanGestureRecognizer` subclass that fails when |dy| > |dx| at begin (via `UIGestureRecognizerRepresentable`, iOS 18+), or SwiftUI `ScrollView(.horizontal)` with `scrollTargetBehavior(.paging)` over [tabs panel | note page]. Paging `ScrollView` handles velocity, snapping and vertical-vs-horizontal arbitration natively and keeps the inner vertical scroll working. Prefer this over a custom DragGesture. |
| Keyboard | composer focus, `.scrollDismissesKeyboard(.interactively)` (NoteScreen.swift:200) | Swiping while the keyboard is up must not be eaten; panel reveal should dismiss the keyboard (resign focus on `scrollPhase`/offset change) and the composer must not move with the panel. | Resign first responder at the start of a reveal; keep composer anchored to the note page (not the pager). |
| Text selection (long-press / handles) | `.textSelection(.enabled)` on transcript text (NoteSlips.swift:~119, 169) and TextField selection handles; `.contextMenu` on rows | Horizontal drags on text can start selection loupe/handles; large text means more selectable area. A custom drag on top may break selection. | Use one text selection strategy: either enable selection only in a detail/long-press mode, or use the native paging scroll (cooperates with selection). Avoid `highPriorityGesture`. |
| Mic hold gesture | `DragGesture(minimumDistance: 0)` with left slide = cancel (HiComposer.swift:471-504) | A left drag from the mic is a *cancel*, and a left swipe elsewhere would reveal tabs. Must not co-fire. | Keep the mic gesture owning its region (gesture exclusion), and disable pager scrolling while `mode == .recording`. In a pi-like design, the large mic would likely live near the thumb; ensure its slide-cancel travel (80pt) stays inside the page. |
| System edge gestures | Left-edge swipe = system back (not used: there is no NavigationStack), Control Center from top right, home indicator bottom | Revealing tabs from the *left edge* clashes with nothing now (no back stack) but sheets/covers presented later may gain interactive dismiss from the left edge. Keep the reveal on the *page* not at the edge. | Do not use `NavigationStack` for the tab panel; avoid `.sheet` interactive dismiss clashing (swipe-down vs swipe-left are orthogonal, fine). |
| E2 media covers | `MagnifyGesture` + drag-to-dismiss (NoteCovers.swift:86-92) | Inside a fullScreenCover so they are isolated from the pager. | Fine. |
| Horizontal chip scrollers | `FilterChips`, composer `chipRow` (HiComposer.swift:280) | Nested horizontal scrolls inside a horizontal pager steal swipes. | Remove or replace with vertical/wrapping layouts; v3 should not carry horizontal chip rows near the page-reveal area. |
| Pull to refresh | `.refreshable` loads earlier history | Vertical; fine, but with big conversational text consider replacing with automatic paging. |

Direction semantics to decide with the owner: "swipe left reveals tabs" normally means the note page moves left and a panel appears on the *right* (iOS paging). Many apps reveal on the left (swipe right). Because the owner said left-swipe, the tabs panel sits to the right of the note. Make sure VoiceOver users can reach it with a visible button (settings icon) and an accessibility action (a custom rotor action "Open panel").

### 4.2 Dynamic Type
- Today: every text goes through `hi(.role)` which applies `.dynamicTypeSize(...role.maxSize)` (NoteTypography.swift:323) with `relativeTo` styles; `stamp`/`time` capped at `.xxxLarge`, others to AX5. `@ScaledMetric` spacing per role (313-317).
- AX layouts exist: `HiMarginRow` collapses the rail at AX sizes (HiMarginRow.swift:33-45), `HiDayBreak` becomes 3-line (HiDayBreak.swift:402-413), `HiComposer` removes the rail and cursor (HiComposer.swift:315, 383), and chips stack vertically (276-278).
- v3 constraint: large display text multiplied by AX5 (~3x) can exceed the screen width on single long words and Chinese lines. Define a *display* role with a lower cap (e.g. cap at `.accessibility2` or switch to a smaller steps ladder at AX) and test mixed zh/en strings. Line height for Chinese is hard-coded per role (lineHeight zh 28 vs en 24) and needs recalculation for display sizes.
- Fixed-size hit areas stay 44pt (`HiNote.minHit`). The page-reveal affordance (settings icon) must be a real button at >=44pt for AX.
- Use `ViewThatFits` or `dynamicTypeSize.isAccessibilitySize` branches (the existing pattern) for the composer.

### 4.3 Performance (5000-entry stream)
Current mechanics:
- Engine windows the stream: <=400 rows and <=90 days in memory (`NoteStore.maxWindowRows` / `maxWindowDays`, NoteStore.swift:24-25), `hasMoreBefore/After` + `loadEarlier/Later` triggered by `Color.clear.onAppear` sentinels (NoteScreen.swift:175-177, 191-193). SQL-side aggregated day counts; FTS search (`vault.searchRefs`, limit 60). Thumbnails are ImageIO-downsampled with a 64MB NSCache (App NoteSupport.swift:~134-179). So 5000 entries is not an in-memory problem.
- View side risks: `DaySection.build` runs per `body` evaluation (NoteScreen.swift:171); `NoteStreamView` reads many `vm` properties, so changes (e.g. `highlightID`, `fresh`, `notice`) invalidate the whole list; each row attaches `.contextMenu`, `.hiLand`, `.animation` and `HiSwipeRow` with a `DragGesture` (NoteRows.swift:25-33; HiSwipeRow.swift:40). `TimelineView(.animation(minimumInterval: 0.25))` wraps the whole composer while recording (NoteScreen.swift:324). Cold-start bottom anchoring relies on a 1.5s heuristic (`coldAnchoring`) because `LazyVStack` row heights are estimated (NoteScreen.swift:52-64, 204-206).
- The design for large text increases per-row height variance (long answers at 24-32pt), which makes `LazyVStack` scroll-to-bottom, `scrollTo(id)` and "jump to" less precise. For v3: keep windowing; make row height predictable (truncate long text with an explicit expand), avoid pinned section headers if day breaks become light inline markers, compute sections in the view model (memoised on `entries` change, not in body), and move `contextMenu`/gestures to only the visible/long-press path. If scrolling to the latest message is the primary position (as in chat), consider the `defaultScrollAnchor(.bottom)` plus `scrollPosition(id:)` combo (iOS 17+) and measure with Instruments on a 5000-row fixture (build with `FixtureData`, which already generates large days).
- Recording UI: 20fps Canvas meter plus a live transcript stream at >2Hz needs to bypass the observable stream (use a separate `@Observable` or `TimelineView`) to avoid invalidating the list.

### 4.4 Localization setup (current state and gaps)
Setup:
- Project `project.yml`: `developmentLanguage: en` (6), `CFBundleDevelopmentRegion: en`, `CFBundleLocalizations: [en, zh-Hans]` for app and both extensions (63-64, 103-104, 143-144).
- String Catalogs (all `sourceLanguage: en`, localisations `en` + `zh-Hans` only), counted from the files:

| Catalog | Strings | Used via |
|---|---|---|
| `App/Resources/Localizable.xcstrings` | 192 | `String(localized:)` default table, `L(...)` helper |
| `App/Resources/Note.xcstrings` | 125 | `nL` / `nF` (table "Note", App NoteSupport.swift:11-20) |
| `App/Resources/Command.xcstrings` | 101 | `cL` (table "Command", CommandKit.swift:8) |
| `App/Resources/Onboarding.xcstrings` | 164 | `L` / `LF` (OnboardingStrings.swift) |
| `App/Resources/Core.xcstrings` | 5 | `table: "Core"` in VoiceRecorder, ShowAndTell |
| `App/Resources/AppShortcuts.xcstrings`, `InfoPlist.xcstrings` | 13, 7 | App Intents, permission strings |
| `Packages/HiDesign/.../HiDesign.xcstrings` + `Localizable.xcstrings` | 86 + 1 | `hiL` (`table: "HiDesign", bundle: .module`, HiDesign/Note/NoteSupport.swift:7-9) |
| `Extensions/Share/Localizable.xcstrings`, `Extensions/Widgets/Localizable.xcstrings` | 72, 73 | extension bundles |
| `Packages/HiKit/.../HiCore` (`Titler`, `Privacy`) and `HiLLM` | not catalogued here (`bundle: .module`) | default titles ("Voice", "Photo"), errors |

- Mechanism for language: **only "follow system".** No `.environment(\.locale, ...)`, no `AppleLanguages` override, no `Bundle` swizzle in the app (grepped `App/Sources`, `project.yml`). So if the phone is set to Chinese the whole UI is Chinese even though the owner wants English by default. The screenshots' `-zh` set confirms this pattern.
- Locale reads that bypass catalogs and will not follow any in-app switch: `Locale.current.language` in `HiTextRole.isChinese` (NoteTypography.swift:255), `HiDayBreak.zh` (HiDayBreak.swift:365), `NoteFormat.zh()` (App NoteSupport.swift:77), `NoteGallery.isZh` (NoteGallery.swift:10). Date formatting uses `.formatted(.dateTime...)` (system locale) and `en_US_POSIX` for HH:mm.
- Per-process fixed strings: `String(localized:)` is resolved at call time with the *process* language, so swapping the language without restart needs a bundle approach.
- Chinese trigger words are baked into code: `OnboardingCommands` triggers, `NoteFormat.looksLikeCommand` (Chinese verbs and English verbs), `parseRange` (今天/昨天/上周...). These are input-side and are not UI language; keep (they must stay bilingual regardless of the UI language).
- Speech locale: `Transcriber.transcribe` picks zh-CN first only when the *system preferred language* starts with zh, else en-US (VoiceRecorder.swift:293-300). That ties dictation to system language. The owner speaks mostly Chinese with English technical terms, which needs an independent setting.

Recommended approach for v3 (options, none implemented):
1. Fast and low-risk: make English the app's base (already `sourceLanguage en`), and force it by default through a stored `AppLanguage` setting that is applied at launch by setting `UserDefaults.standard.set(["en"], forKey: "AppleLanguages")` before the first view loads (takes effect on next launch; needs "restart to apply" UI) AND by setting `.environment(\.locale, Locale(identifier:))` on the root for SwiftUI `Text`/format styles. Note `String(localized:)` in non-SwiftUI code ignores the environment locale, so it needs the AppleLanguages route or a small helper `L10n.bundle` (resolve `Bundle(path: lproj)` per table) used by `nL`, `cL`, `L`, `hiL`.
2. Switch live (no restart): route all lookups through a single `L10n` that holds the current `Bundle` for the selected language, and make `HiTextRole.isChinese`, `HiDayBreak.zh`, `NoteFormat.zh()` read from an `@Observable` `AppLanguage` instead of `Locale.current`. Update root with `.id(language)` or `.environment(\.locale)` to force redraw. Estimated ~25-30 call sites plus the four helper functions (`nL`, `nF`, `cL`, `L`/`LF`, `hiL`).
3. Info.plist permission strings (`InfoPlist.xcstrings`), App Shortcuts, Widgets and the Share extension follow the *system* language only (they run in other processes). Decide: extensions share a language via an App Group value (`UserDefaults(suiteName:)`) read by `HiShared`, or accept system language for those surfaces. Live Activity strings are built in the app process (`LiveActivityBridge.swift:125,131`, `String(localized:)` default table) so they will follow the in-app choice only if they use the same helper.
4. Add `zh-Hans` verification tests: the catalogs must stay complete (`en` + `zh-Hans`) for every new v3 string; keep `sourceLanguage en`; write English first as the owner asked.
5. Pseudo-test: a launch argument `-HiLang zh-Hans` (there is already a Debug route system, `-HiRoute`) for screenshots instead of switching simulator language.
6. Add `speechLocale` (auto / zh-CN / en-US, default: zh-CN + en-US mixed strategy) to `HiSettings` (Settings.swift), independent of the UI language.

### 4.5 Extensions share HiDesign
- `Extensions/Widgets/{HiWidgets,HiHomeWidgets,HiLiveActivities}.swift` and `Extensions/Share/{ShareSlip,ShareViewController}.swift` import HiDesign. HiDesign is a local package (Packages/HiDesign/Package.swift: iOS 26, `defaultLocalization: en`, resources processed).
- What they consume (check before deleting or renaming): tokens (`Color.sh.*`, `ShRadius`), `Icon`/`LucideIcon`, the `hi(.role)` typography (stamp / margin), `HiLevelMeter(live: false)` (HiComposer.swift:52-97, explicitly designed for static use in Widgets), `HiSlip`-style chrome in `ShareSlip` and `HiLiveActivities`, `HiLiveSlipView`. If v3 removes `HiSlip`/`HiStamp`/`HiMarginRow`, widgets and the share sheet need an update or a compatibility layer.
- Rules: keep public API stable where extensions use it; do not put app-only types (AppModel, NoteViewModel) in HiDesign; the extensions have their own localization catalogs and run in separate processes so they cannot read the app's language state without an App Group.
- Memory limits: Live Activity and widgets are size/memory constrained; avoid shipping a second display font into extensions (only into the app) unless needed; Geist and Geist Mono are bundled in HiDesign resources and are already linked by extensions.
- Fonts: if the owner's display type is bigger Geist (default), no new asset. If a second face is proposed it must be OFL/permissive and justified; it would be added in HiDesign/Resources/Fonts and registered in `HiDesign.bootstrap()`.

### 4.6 Other constraints worth listing
- Brand red is only: smile logo, recording/LIVE dot, unread dot (`Color.sh.brand`; HiNoteHeader.swift:176; PulseDot; UnreadDot HiMarginRow.swift:81-86). v3 should keep this.
- No emoji, Lucide icons only, no SF Symbols in app UI (check: `Icon`/`MorphIcon` only; `Image(systemName:)` should not appear outside system sheets).
- "Queued never pretend to be sent" (Command): any new "tasks" tab must show QUEUED before pairing with the same truth; `PendingTrayHost` logic must be preserved.
- Reduce Motion fallbacks on all new transitions (the v2 pattern: `reduce ? nil : Motion.x`).
- iPhone 13 Pro Max has a notch (no Dynamic Island): top safe area ~47pt; the design should not depend on Dynamic Island behavior (Live Activity shows in Lock Screen / banner only).
- Accessibility: every swipe action must have a non-gesture equivalent (v2 has `hiSwipeActions`).
- Search, calendar and filters currently live in the header; with "just the page" they need a new home (pull-down at top? a tab in the revealed panel?).
- Mic recording today starts from the composer and writes a file with `AVAudioRecorder` (VoiceRecorder.swift:39, 105); transcription runs after stop via `SpeechAnalyzer.analyzeSequence(from: file)` (293-327). For live text it needs `AVAudioEngine` (input tap) feeding `SpeechAnalyzer` with `SpeechTranscriber` volatile results (`reportingOptions: [.volatileResults]`) while the same buffers are also written to the .m4a, so there is one capture path and no double mic use. Custom vocabulary for "KV Cache", "Agent", etc. via `AnalysisContext`/contextual strings may help the mixed zh/en problem; test before relying on it.

---

## 5. Cost estimate for a presentation-layer rewrite

Sizes are current line counts. "Rewrite" means a new implementation; "adapt" means small edits.

### 5.1 Rewrite (presentation, v2-specific)
| File | Lines | Why |
|---|---|---|
| `App/Sources/Note/NoteScreen.swift` | 427 | New page skeleton (single note + pager + tabs). |
| `App/Sources/Note/NoteRows.swift` | 428 | Rows become big text turns; rail, swipe, cluster and summary rows go. |
| `App/Sources/Note/NoteSlips.swift` | 478 | Slip boxes -> conversational blocks (voice, media, link, tell, file, ask, day note). Keep `InlinePlayer` (1-44). |
| `App/Sources/Note/NoteCovers.swift` | 304 | E1/E2/E3 can mostly stay; calendar dropdown goes or moves to a tab. Adapt rather than rewrite except `CalendarDropdown`. |
| `HiDesign/Note/HiComposer.swift` | 528 | New composer (big mic, live transcript, plus). Reuse mic gesture state machine. |
| `HiDesign/Note/HiNoteHeader.swift` | 98 | Replaced by minimal chrome (settings affordance). |
| `HiDesign/Note/HiMarginRow.swift`, `HiMarginNote.swift`, `HiSlip.swift`, `HiCluster.swift`, `HiDayBreak.swift`, `HiStamp.swift`, `HiPendingTray.swift`, `HiSwipeRow.swift` | 86, 98, 142, 52, 84, 107, 55, 117 (= 741) | The v2 vocabulary. Replace with new components (turn, caption, system line, day marker, pending line). |
| `HiDesign/Theme/NoteTokens.swift`, `NoteTypography.swift` | 32, 101 | New scale (display / title / body / caption), new geometry; remove rail/ruleX. |
| `App/Sources/Index/{IndexView,IndexParts,IndexData}.swift` | 436, 129, 75 | Archive sheet becomes the revealed tab panel / settings page. IndexData (data aggregation) is reusable. |
| `App/Sources/Command/{ApprovalSlip,TaskDraftSlip,TaskProgressSlip,ResultSlip,TrustPickerView,CommandKit}.swift` | 223, 159, 158, 18, 172, 141 | Content logic stays; chrome (`HiSlip`, `CKPanel`, `CKRow`) must change. `CommandGallery.swift` (291) re-pointed. |
| `App/Sources/Onboarding/OnboardingSlips.swift`, `SetupGuide.swift`, `FasterEntries` UI parts | 295, 149, 69 | Slips re-chromed. `PermissionCoordinator`, `SettingsLedger`, `OnboardingCommands` logic stay. |
| `HiDesign/Note/HiAskParts.swift`, `HiUndoRow.swift`, `HiHoldToConfirm.swift`, `HiWaveform.swift`, `HiLiveSlipView.swift` | 136, 57, 154, 41, 105 | Restyle; HiHoldToConfirm and HiLevelMeter largely reusable as behaviour. |

Presentation total: about 5,900 lines affected, of which roughly 3,600 are a true rewrite and 2,300 an adaptation (restyle with same logic).

### 5.2 Adapt (small edits)
- `NoteViewModel.swift` (677): split engine facade and view state (sec 3.2.1); remove calendar/dialog state that moves elsewhere. About 35% touched.
- `App/Sources/NoteSupport.swift` (286): keep `nL/nF`, `NoteFormat`, `ThumbCache`, `NoteThumb`; change `zh()` and the language mechanism; remove `DaySection` if days are no longer sections.
- `SlipRegistry.swift` (46) + `CommandSlips.swift` (79): provider protocol without chrome.
- `AppModel.swift` (220): add language/speech settings, mic/live transcript wiring.
- `Settings.swift`: add `language`, `speechLocale`, drop `marginPlus` if the margin concept goes.
- `ANetHiApp.swift`: language environment and `.id()` refresh.
- `VoiceRecorder.swift` (327): engine-based capture and live transcript, speech locale parameter; `Transcriber` stays as batch fallback and for Show & Tell audio.
- `LiveActivityBridge.swift` (180): already supports `updateTranscript`; wire live text, localize via the central helper.
- `ShowAndTell.swift`: use the same transcriber settings (line ~251).
- `HiCore/Stream/Projection.swift` + `StreamFilter`: optionally make clustering/folding/showsTime configurable (small, additive, keep tests green).
- Catalogs: `Note.xcstrings`, `Command.xcstrings`, `Onboarding.xcstrings`, `HiDesign.xcstrings`, `Localizable.xcstrings`: add/remove keys (only English + zh-Hans needed; remove orphaned v2 keys such as "Waiting N", "STACK", "Show in note").
- Extensions: `ShareSlip.swift`, `HiLiveActivities.swift`, `HiWidgets.swift`, `HiHomeWidgets.swift` for any removed HiDesign component.
- Test targets: `HiDesignTests` and App snapshot/gallery routes (`NoteGallery.swift`, `StreamFixtures.swift`, `OnboardingDebug.swift`, `DebugLaunch.swift`) re-pointed.

### 5.3 Untouched
All of `Packages/HiKit` except optional Projection options; `Vault`; `ScreenshotIngestor`; `Intents/`; `PrivacyEngine`; `HiBrain`; `CommandHub` and `ANetClient`; fonts, `Tokens.swift`, `Motion.swift`, `Icons/*`, `Components/Sh*`.

### 5.4 Rough effort (one engineer, with device verification)
- Design system v3 (type scale, components, tokens): 3-4 days.
- Page skeleton + pager/tabs + gestures (incl. removal of row swipes): 3 days.
- Conversation rendering (lines, voice, media, link, ask with citations and privacy line, tasks/approvals/tray): 6-8 days.
- Composer + mic + live transcription + speech locale setting: 4-5 days (live SpeechAnalyzer streaming and mixed-language quality tests are the risk).
- Language switch (central bundle, locale reads, catalogs, extensions via App Group): 2-3 days.
- Archive/settings as panel: 2 days; accessibility + Dynamic Type + Reduce Motion pass: 2 days; 5000-entry perf pass: 1-2 days; screenshots EN/zh, regression of E1/E2, Command flows: 2 days.
Total about 25-30 working days, front-loaded on presentation; the engine risk is small except speech.

---

## 6. KEEP / CHANGE / DROP summary for designers

### KEEP
- Single-page idea: no NavigationStack, the note is the app; conversation as the model of everything.
- Ink-on-paper restraint: `Color.sh` neutral palette, brand red only for smile logo, recording/LIVE dot, unread dot; no emoji; Lucide only.
- Geist at display size as the default display face; Geist Mono only for tiny technical details (IDs, durations).
- Two voices distinction (you vs Hi), but express it with scale/weight/alignment, not mono-vs-sans.
- Motion language and tokens (`Motion.smooth/smoothOut`, `blurFade`, `hiLand`, MorphIcon, PulseDot, Reduce Motion fallbacks).
- Behavioural truths: save before returning (<50ms), Undo for delete (5s) and 7-day recently deleted, "queued, will send once paired" before pairing, hold-to-confirm for high-risk approvals, privacy line on every cloud answer with citations, SETTING-as-note-entry with Undo.
- Hi annotations as a concept (titles, dates, rewrites with Revert) and the accept/discard/redo choices, restyled.
- Mic gestures: tap to lock, hold to talk, slide to cancel; paste chip; share sheet; `/` deterministic commands (restyle only).
- Local-only memory and the engine as described in section 3.1.

### CHANGE
- Type scale: introduce display (answers, your latest turn) well above 16pt; body 17-20; caption 13 in Geist (not mono); keep mono for micro details.
- Slips: from bordered cards with label bars to open text blocks. Voice, media, link, file become inline "attachments" under the speaker's text; approvals and tasks become short conversational statements with inline actions.
- Time: remove the rail; show time quietly (on long-press, or on day marker, or a faint line under the text).
- Day breaks: lightweight (e.g. a single word or date on its own line), no dashed rules, no folded index.
- Header: no bar; a single settings affordance revealed by the swipe (plus a visible fallback button); search moves into the panel or a pull gesture.
- Composer: the mic and the writing space become the hero; recording shows live text (needs engine work).
- Tray: from a pinned boxed section to an inline "waiting" line near the composer that opens a sheet or sits as the latest message.
- Archive/settings: from a settings form in a sheet to the revealed panel with a few tabs (e.g. Memory, Agents, Settings, Search) and a language switch, English default.
- Localisation: central in-app language, speech locale independent from UI language.
- Gestures: single horizontal gesture owned by the page.

### DROP
- Left time rail and margin rule (x=54), `HiMarginRow`, rail `unread` placement (move unread dot elsewhere).
- `HiSlipChrome`/`HiSlip`/`HiCluster` boxes, mono label bars (`VOICE`, `ASK`, `STEP 1/3`...), stamp boxes as the primary status language.
- `HiSwipeRow` row swipe (delete/pin) and the fake "lower note edges" in the header.
- Dashed day-break rule and folded-day summaries in the main flow; STACK cluster rows (unless usability testing demands grouping).
- Horizontal chip rows (filters, attach chips) in the main surface.
- Stock `confirmationDialog` "More" menu.
- Mono-first annotations as small print.
- `HiLiveSlipView` mocks if Live Activity previews are rebuilt (keep the real Live Activity UI in Extensions).

---

## 7. Open questions for the designers and the owner

1. Where do search, calendar and filters live, now that the page has no header? (Tab in the revealed panel is the likely answer.)
2. Does the revealed panel show *tabs* (Memory / Tasks / Agents / Settings) or only icons plus settings? How wide, and is it a sibling page (paging) or an overlay?
3. Do captured items (screenshots, voice, links) appear as turns of the conversation, or as a gallery tab with a short mention in the conversation?
4. Should the home page show only "today" (like pi.ai's current conversation) with older history reachable on demand? That would remove day-fold complexity and also cap memory.
5. What happens to the pending approvals when the tray is gone: always a latest message at the bottom? Needs a rule that never hides a waiting high-risk approval.
6. Language: ship an in-app switch (live) or "restart to apply"? Which surfaces follow it (extensions, Live Activity)?
7. Transcription: accept batch transcript after recording as the v3 baseline and live text as a follow-up? Confirm with a device test whether contextual vocabulary improves "KV Cache" and "Agent" before promising it.
