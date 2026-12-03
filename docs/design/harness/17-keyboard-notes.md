# 17 - Keyboard coordination (fix/keyboard)

Spec: intent 00-spec section 10 (items 1-5). Owner report (13 Pro Max): after a conversation starts, tapping blank does not dismiss the keyboard; the attach `+` menu is covered by the keyboard; the field loses focus after every send.

## Root causes (reproduced in the simulator with the software keyboard before any change)

1. `ShDropdownMenu` placed the menu with the window's safe area only. With the keyboard up the composer sits right above it, so "room below" was true in window coordinates and the menu opened downward **under the keyboard** (both the `+` menu and the long-press send menu: UI test tapped a menu item and hit a keyboard candidate instead).
2. Nothing on the Stage or Trace handled taps; the Stage `ScrollView` does not scroll when the answer is short, so `scrollDismissesKeyboard` alone is not enough; the answer text carries a long-press gesture that swallows taps meant for anything behind it.
3. `HomeComposer.send` always did `focused = false`.

## What changed

- HiDesign: `ShKeyboard` (observable keyboard overlap in window coordinates, `waitUntilHidden`), `ShDropdownPlacement.frame(... keyboard:)` (bottom of the usable area = max(safe area, keyboard top); menus flip up or clamp, never under the keyboard; applies to every `shDropdownMenu`). The menu modifier reads its own geometry with `onGeometryChange` (a PreferenceKey merged frames of nested menus). `ShInputGroup` addons get `zIndex(1)` so a menu on an addon is never drawn under the `UITextView`.
- Composer: `+` with keyboard up = commit marked text, resign, wait for `keyboardDidHide`, open the menu on the whole input group (opens above the composer, not on the typed text); closing without a choice refocuses. The long-press send menu opens above the keyboard through the general placement fix.
- Stage/Trace: `keyboardDismissArea` = a hidden `Button` behind the content (only hit-testable while the field is focused) plus a downward drag; controls on top (citation markers, Trace button) win. `keyboardDismissAlso` on the answer text. Interactive dismiss on scroll.
- Send policy: `HiCore.SendFocusPolicy.keepsKeyboard(mode:wasFocused:)` (pure, 7 modes). On main: ask -> recall (conversational, keep), keep -> note and handOver -> task (dismiss). The intent work passes the decided mode instead.
- Answer dimming (40 %) now only when the draft has text; a focused empty field no longer dims the answer in a conversation.
- IME: unchanged contract. Every dismiss goes through `textHandle.commit()` (unmarkText + publish) before the binding goes false; `ShTextView` still never resigns while `markedTextRange != nil`.

## Tests

- `scripts/mac.sh test app` runs `ANetHiUITests/KeyboardUITests` (XCUITest, real taps, software keyboard): tap blank Stage / Trace, drag down, tap field keeps, `+` menu above and refocus, `+` and tap-blank while composing Pinyin, 1/5 lines geometry (+ and primary above the keyboard and candidate bar), Pinyin candidates, after-send ask keeps / keep dismisses. `KB_LANG`, `KB_TAG`; screenshots to `/tmp/anethi-kb-shots/<tag>/` on the Mac.
- Simulator setup used: "ANetHi IME" (428 pt) and "ANetHi KB mini" (375 pt), hardware keyboard not connected (headless), keyboards en + Pinyin (`defaults write -g AppleKeyboards`; Pinyin id is `zh_Hans-Pinyin@sw=Pinyin-Simplified` without `;hw=`).
- HiDesign: placement-with-keyboard math and `ShKeyboard.overlap`. HiKit: `SendFocusPolicyTests`.
