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

## Not done / deferred in this part

- Owner's Pinyin test on the 13 Pro Max (10.1 item 8): device checklist item. If typing still fails, read logs with `scripts/mac.sh log-device` (category `ime`) and follow the suspects order in spec 10.1 item 7.
- P1/P2 rows (faux controls, recording timer, source line, motion cleanup, dead v3 removal, settings density, memory page) not started in this part.
- Icon standard rollout and Menu parity: part 2.
