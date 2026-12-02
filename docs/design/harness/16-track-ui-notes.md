# 16 - Track UI notes (WP-UI part 1)

Status of spec section 10.1 items 2-8 and the 10.2 P0 rows except "Icon standard rollout" and "Menu parity" (part 2).

## IME self-test recipe (run before each push that touches the composer)

```
export ANETHI_REMOTE_DIR=work/anethi-v4 ANETHI_SIM="ANetHi V4" ANETHI_SIM_TYPE="iPhone 13 Pro Max"
scripts/mac.sh run-sim /tmp/x.png                      # build + install
scripts/mac.sh sh 'xcrun simctl launch --terminate-running-process "ANetHi V4" chat.anet.hi -HiScene ime-selftest -HiLang en; sleep 40; cat "$(xcrun simctl get_app_container "ANetHi V4" chat.anet.hi data)/tmp/ime-result.txt"'
```

Last line must be `PASS`. Scene `ime-selftest-fields` writes `tmp/ime-fields-result.txt` the same way. Scene code: `App/Sources/Debug/ImeSelfTest.swift`, registered from `V4HomeScenes.register()`.
Measured results (iPhone 13 Pro Max 428 pt, iPhone 13 mini 375 pt; 17 pt body): line one holds 21 CJK characters at 428 (need 20) and 18 at 375 (need 17); text field width 300 -> 388 (428) and 247 -> 335 (375) on expansion; same UITextView identity and first responder across collapse -> expand -> collapse.

## Decisions

- Marked text is published to `draft` only on commit (`markedTextRange == nil`) and in `textViewDidEndEditing`. `NoteSession.isComposing` mirrors the state. Because `draft` does not change while composing, `ShTextarea` bumps a private tick so SwiftUI re-measures the height of multi-line marked text; the placeholder is hidden while composing.
- Send while composing: `HomeComposer.send` calls `session.textHandle.commit()` (unmarkText + publish) before reading the draft. Send glyph lights for committed text only.
- Composer expansion uses a custom `Layout` (`ShInputGroupLayout`) that places start / field / end in a fixed subview order, so the UITextView keeps its identity. `ShInputGroup(addon: .blockEnd)`; expanded = focused || !draft.isEmpty || recording. Composer horizontal inset is now `HomeMetrics.chromeInset` (16). Callers no longer add their own bottom padding to the addons (the layout insets 6).
- `ShButton` / `ShButtonStyle` gained `fill: Bool` (maxWidth infinity) for equal-width pairs. `ShProgress.ring` gained `onPrimary` so the hold-to-approve ring is visible on the primary button.
- Chrome dimming removed. Trace hides (opacity 0, no hit testing, hidden from accessibility) for exactly three reasons: recording, an approval occupying the Stage, or a non-empty committed draft.
- Approval: Approve (or Hold to approve) = default, Deny = outline, both lg, equal width. Task-draft notice pair: default + outline. Trace Undo = outline sm.
- Gutter: `HomeMetrics.gutter` renamed `contentInset` (24); new `triggerLeading` = contentInset - 14, used by Home top bar and `PageScaffold`. Drawers use 24. Home and Tasks page trigger glyph measured at the same x (about 24 pt).
- Trace parity: leading 16 pt kind glyph, none for `ask`, `.note` is `pen-line`, `check` only while `keptPulse`. HiCore `TraceGlyph.ask.lucideName` changed from `quote` to `circle-help` (frozen-contract one-liner allowed by spec 10.2; only used by the peek list now).
- Menu trigger: `ShButton(.ghost, .iconSm)` + `MorphIconFrame(size: 20)`; `MorphIconFrame` draws the exact Lucide curves at progress 0 and 1 and takes `weight`; `MorphShape` skips degenerate (point-sized) subpaths, which was the stray dot. Sidebar rows press = `sidebarAccent` via `SidebarRowStyle`. `MorphRestFrameTests` renders each pair of 10.3.4 at 16 and 20 pt and compares pixels with the static icon (pair list is inline in the test; part 2 may move it to `MorphPairs.swift`).

## Other inputs (10.1 item 6)

`ime-selftest-fields` drives `ShInput` x2 and `ShCommand` search (SwiftUI `TextField` + `.focused`) with setMarkedText / insertText loops: all three keep first responder, identity and bind the committed text. Result PASS.

## Not done / deferred in part 1

- Owner's Pinyin test on the 13 Pro Max (10.1 item 8): device checklist item. If typing still fails, read logs with `scripts/mac.sh log-device` (category `ime`) and follow the suspects order in spec 10.1 item 7.

# ICON-STD v1 (final text, WP-UI part 2)

Source of truth in code: `HiDesign/Icons/{IconStroke,MorphPairs,IconStandard}.swift`. Gallery: `-HiScene gallery-icons` (`-HiIconPart roles|morph|catalogue`). Checks: `scripts/lint-icons.sh [--self-test]`, `scripts/check-contrast.py --icons`.

1. Sizes (pt): 12 inline / badge / `ShItemMedia(xs)` (24 box); 16 rows, menus, buttons with a label, chevrons, `iconSm`, `ShItemMedia`; 20 menu trigger, plus, primary round, `iconLg`; 24 empty-state media; 28 hero maximum. 10, 11 and 14 are forbidden (DEBUG `assert` in every icon initialiser; `lint-icons.sh` on literals).
2. Stroke is absolute, never `weight * size / 24`: 12 and 16 -> 1.5, 20 -> 1.75, 24 and up -> 2.0 (`IconStroke.base`). It is snapped to device pixels, `IconStroke.forSize(_:displayScale:) = round(w * scale) / scale` (1.5 pt at @3x becomes 5 px = 1.667 pt). `weight` on `Icon`, `MorphIcon`, `MorphIconFrame` is an optional pt override.
3. Colour: inline and meta icons `mutedForeground`; control icons inherit the variant foreground; primary button `primaryForeground`; active sidebar row `sidebarForeground`, others `mutedForeground`; pressed = container `accent` (`sidebarAccent` in the sidebar), icon unchanged; disabled = the whole control at 0.5; `destructive` only for Forget / Delete rows and AlertDialog actions (never a toast icon: the error toast icon is now `mutedForeground`); `brand` only in `ShDot`; no `opacity` on an icon (lint). List media `ShItemMedia` icons are `mutedForeground`; the table-2 toggles are `mutedForeground`.
4. Morph pairs are a closed list, data in `MorphPairs.all` (20 entries, one-way flagged): plus<->x, mic<->arrow-up, arrow-up<->square, mic<->square, mic<->mic-off, panel-left<->panel-left-close, chevron-down<->chevron-up, chevron-right<->chevron-down, search<->x, copy->check, shield-check<->shield-alert, play<->pause, lock<->lock-open, wifi<->wifi-off, eye<->eye-off, table-2<->chart-no-axes-column, circle-dashed->loader-circle, loader-circle->circle-check, loader-circle->circle-alert, pen-line->check. `MorphIcon` morphs only listed pairs; every other change is the `Icon swap` (150 ms cross-fade, `IconChange.swap`). The task-step icon (`CKStepIcon`) now uses loader-circle / circle-check / circle-alert to stay on the list.
5. Labels: an icon stands alone only as menu trigger, plus, primary round, collapsible chevron, row disclosure chevron, copy / play / pause / refresh / external-link / trash in an `iconSm` ghost inside a titled row, new-note in the sidebar header, calendar-days on Memory; each carries a localised `accessibilityLabel` and a 44 pt hit. Everything that triggers a decision has a text label. Decorative glyphs removed: shield beside "N sources" (source line is now text + chevron), the `quote` glyph for ask (part 1), `check` only during `keptPulse` as the leading kind glyph (the spec rows 10.2 Trace parity and 10.3.5 overlap; the row 10.2 reading was kept).
6. Size replacements done: `ShItemMedia` xs 14 -> 12 in a 24 box; `ShToggleGroup`, `ShInput` 14 -> 16; `HiLiveSlipView` 14 -> 16; task-step icon 14 -> 16; `ShAvatarGroup` default 24 with a fixed 16 pt glyph, one `muted` fill; `ShEmpty` default icon 20 -> 24 in its 40 box; source-line icons deleted.
7. Raster: only the ANet mark and the app icon (and the Agent Network wordmark, template). The menu header no longer shows the raster mark: the template version of `AnetSmile` collapsed to a solid silhouette (viewed), so the header is the word "Hi" plus one `ShDot(size: 6)` (spec allowed "or removed"). `Assets/Icons.xcassets/lucide-*` imagesets deleted (nothing referenced them).
8. Tooling: `lint-icons.sh` (literal sizes, opacity on icons, `Image("...")` allow-list, `Image(systemName:)`, unknown names, morph ternaries outside the list, catalogue = `gen_icons.py` ICONS, lucide-static version = THIRD-PARTY-NOTICES.md) with `--self-test`. `lint-ui.sh` gained: no `onTapGesture` in product UI, no literal animation curves or legacy `Motion.*` tokens outside `Motion/`, and its FocusState-binding rule was fixed (it expanded `$$` to the shell PID and was a no-op; it now checks per file).
9. Tests (`scripts/mac.sh test design`): `IconStrokeTests` (size -> stroke table, pixel snap at 1x/2x/3x, Dynamic Type cap, forbidden sizes), `IconGalleryTests` (role rows only use allowed sizes, every size has a role, destructive only on Forget/Delete rows, catalogue names exist), `MorphRestFrameTests` (every pair of `MorphPairs`, both directions, 16 and 20 pt, pixel-equal to the static icon at 0 and 1; intermediate frames leave no stray dot), `MorphPairListTests` (closed list, one-way flags, unlisted -> swap, reduce-motion never `.morph`).
10. Dynamic Type: `Icon` and `MorphIcon` size 12 / 16 follow `@ScaledMetric(relativeTo: .body)` capped at 1.5x; the stroke follows the base token. Icon-only `ShButton`s add `accessibilityShowsLargeContentViewer`; icons are `accessibilityHidden` by default. Reduced motion: listed pairs swap instantly, others cross-fade, no spring, no rotation (`IconChange.resolve`). Selected vs pressed: pressed = `accent` container; the on state of an icon toggle (`ShToggleGroup` items) is container + `.isSelected`. Contrast: `check-contrast.py --icons` (mutedForeground on background, card, muted, glass; light and dark; min 3.36:1 on light glass).

## Part 2 results

See the report at the end of the session for command output. Implemented here: ICON-STD v1 (above), 10.2 rows "Icon standard rollout", "Menu parity" (Calendar row opens the existing `ShDrawer(ShCalendar)`; Approvals count badge only when > 0, the red dot on that row removed; header mark, see 7), P1 "Kill faux controls" (Memory search = full-width `ShButton(.outline)` with leading search; attachment chip = `Button` with badge + `x` icon and 44 pt hit; "What was sent" = one ghost `sm` button with `mutedForeground` text and the count badge inside), P1 "Recording: one timer" (Stage keeps dot + "Listening"; timer only in the composer; level ticks 2 pt `foreground` 0.5; stop is a filled square via `MorphIcon(fillsStop:)`), P1 "Source line", P1 "Motion cleanup" (lint rule; loops marked `lint-ui:allow`), P1 "Dead v3 removal" (below).

Dead v3 removal, exact scope: deleted `HiAskParts.swift` (its `HiCells` moved into `HiLiveSlipView.swift`), the public `HiSlip` struct (kept `HiSlipChrome`), `HiChip`, the `ShScreen` struct and its UIKit helpers (kept `ShEmpty*`, `spinning`), `Assets/Icons.xcassets/lucide-*`. Kept on purpose: `HiLiveSlipView`, `HiSlipChrome`, `HiStamp` / `HiStampKind` (used by the Share extension `Extensions/Share/ShareSlip.swift` and by `App/Sources/Note/NoteSupport.swift`; both outside WP-UI ownership, see `requests-ui.md`). `panel-right.imageset` did not exist.

Deferred P2 rows: "Settings density" and "Memory page opens on the list" (the latter is flagged as an owner decision in the spec). Reason: both rearrange whole pages (`AppSettingsPage`, `MemoryPage` summary vs list) and the exit gate needs every page re-viewed at 428 and 375 pt; the time went into the icon standard and verification. No functional gap results.
