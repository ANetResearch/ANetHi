# 14 - Home composer IME defect: root cause, fix, regression test

Reported on iPhone 13 Pro Max, iOS 27, Pinyin keyboard: "Chinese cannot be typed to complete even one line" in the Home composer.
Status: root cause CONFIRMED by simulator repro; fix verified in a scratch copy (not applied to the repo). Nothing committed.

## 1. Root cause

`HomeComposer` holds `@FocusState private var focused: Bool` (App/Sources/Home/HomeComposer.swift:12) and passes `$focused` to
`ShTextarea(... focus: $focused)` (HomeComposer.swift:56). `ShTextarea` takes `FocusState<Bool>.Binding?`
(Packages/HiDesign/Sources/HiDesign/Components/ShInputGroup.swift:65) and the wrapped `UITextView` is not a SwiftUI focus target:
**no `.focused($focused)` modifier is ever attached to anything**. SwiftUI therefore keeps `focused == false`, however the
UITextView writes it.

Sequence (all in ShInputGroup.swift):
1. User taps the field. UIKit makes the UITextView first responder; `textViewDidBeginEditing` sets `lastFocus = true` and calls
   `parent.setFocus(true)` (Coordinator, ~line 158). The write into the unattached FocusState does not stick: `focused` stays false
   (observed: `session.isComposerFocused == false` while the UITextView is first responder; the ring and the keyboard padding
   `focused ? 8 : chromeInset` never engage either).
2. First keystroke (any key, Latin or marked Pinyin): `textViewDidChange` writes `parent.text` -> `session.draft` changes ->
   SwiftUI calls `updateUIView`.
3. `updateUIView` (~line 139): `isFocused (false) != c.lastFocus (true)` -> `DispatchQueue.main.async { v.resignFirstResponder() }`.
4. The UITextView resigns: keyboard dismisses, the half-built Pinyin composition is committed as Latin letters (or dropped). The user
   gets one or two keystrokes, never a full line. `focusRequest` (`anethi://note`, Link rows) is also dead for the same reason: it sets `focused = true`,
   which is then not reflected back.

Why Pinyin looks worse than English: the very first `setMarkedText` is the first draft change, so the keyboard dies before any candidate can be
chosen. (English also dies after the first character; the composition just masks less.)

## 2. Suspects: confirmed or refuted

| Suspect | Verdict | Evidence |
|---|---|---|
| Focus binding ping-pong resigning first responder | CONFIRMED, the cause | repro log below; fix makes all assertions pass |
| Marked text written back to binding every keystroke | REFUTED as cause (text, marked range, draft all stayed consistent; `updateUIView` skips while `markedTextRange != nil`). Remaining smell, see 4 | all `tv.text`/`marked`/`draft` assertions held even in the failing build |
| UITextView re-created / identity changes (ZStack, `if`, opacity, glyph change) | REFUTED | `ObjectIdentifier(tv)` identical across 240+ steps, 6 rounds, layout growth 56 -> 152 pt |
| `sizeThatFits` growth at wrap + async `isScrollEnabled` toggle | REFUTED (no loss through 5 lines, 78 chars; toggle only past 5 lines, line ~150) | frame 56 -> 124 -> 152, no text or responder loss |
| `MenuPanInstaller` window pan cancelling candidate-bar touches | REFUTED by code: `touchIsInEditingText` returns false-to-begin for touches in an editing UITextView (MenuPanInstaller.swift, `gestureRecognizerShouldBegin`), and `.menuPanExclusion()` covers the composer. Not reproducible in a UITextInput-level test; on-device candidate-bar touch is in the keyboard window, outside the app window's recognizer | code reading; unverified on glass |
| Stage / arbiter reacting to typing | REFUTED: only `onChange(of: session.draft) { updatePredictedIntent() }` (HomeComposer.swift:75, Composer/IntentPredictor.swift:17), pure state | code reading |
| Other inputs | `ShCommand` (search) and `ShInputOTP` use SwiftUI `TextField` with a correctly attached `.focused($focused)` (ShCommand.swift:20, ShInputOTP.swift:14); `ShInput` uses `TextField` + `.focused`. Not affected. Not driven in the repro (SwiftUI TextField; IME is native) | grep `FocusState`: only HomeComposer is unattached |

## 3. Reproduction (simulator, iOS 27.2, "ANetHi IME" = iPhone 13 Pro Max, ANETHI_REMOTE_DIR=work/anethi-ime)

Harness: `docs/design/harness/14-ime-repro/ImeSelfTest.swift.txt` (rename to `App/Sources/Debug/ImeSelfTest.swift`; DEBUG only; registers scene
`ime-selftest` with one line in `DebugScenes.bootstrap()`, see `fix-and-hook.patch`). It runs against the real HomeComposer and a real
NoteSession (`-HiFixture typical-day`), finds the live UITextView and drives UITextInput like the Pinyin IME:
- A: 6 rounds x 4 words: per key `setMarkedText("ni hao", ...)` growing letter by letter, then `insertText("你好")` (candidate pick).
- B: 10x `setMarkedText("shu ru fa")` -> `setMarkedText("输入法")` -> `unmarkText()`.
- C: one 66-letter single composition across lines, then commit.
- After each step asserts: UITextView identity unchanged, `isFirstResponder`, `tv.text == expected`, `(markedTextRange != nil) == expected`, `session.draft == tv.text`.
Run: `ANETHI_REMOTE_DIR=work/anethi-ime ANETHI_SIM="ANetHi IME" ANETHI_SIM_TYPE="iPhone 13 Pro Max" scripts/mac.sh run-sim`, then
`scripts/mac.sh sh "xcrun simctl launch --console-pty --terminate-running-process 'ANetHi IME' chat.anet.hi -HiScene ime-selftest -HiFixture typical-day -HiLang zh-Hans"` and read `IMETEST` lines (also `tmp/ime-result.txt`).

Before the fix (idle probe is stable, first edit kills focus):
```
IMETEST after becomeFirstResponder first=true composerFocused=false
IMETEST probe idle 0..3 first=true composerFocused=false
IMETEST probe after Latin 'a' first=false composerFocused=false draft="a"
IMETEST probe after re-focus + 'b' first=false composerFocused=false draft="ab"
IMETEST FAIL[A r0 key 'n'] lost first responder ... (every following step)
```
After the fix: `start first=true focused=true`, all probes `first=true composerFocused=true`, A/B/C all pass (text 78 chars, frame 56 -> 152 pt,
identity stable), `after clear first=true`, `PASS`.

Limit: UITextInput calls are synthetic; the real keyboard process is not in the loop (the simulator has no Pinyin candidate bar driving it from here).
The failing mechanism (responder resigned by our own `updateUIView`) does not depend on who calls setMarkedText.

## 4. Minimal fix (patch sketch; full diff in `14-ime-repro/fix-and-hook.patch`)

1. ShInputGroup.swift: `ShTextarea.focus` becomes a plain `Binding<Bool>?` (both the stored property and the `init` parameter).
   (`UIViewRepresentable` cannot take a SwiftUI focus; the UITextView is the source of truth and writes the binding in
   `textViewDidBeginEditing/EndEditing`.)
2. HomeComposer.swift:12: `@FocusState private var focused: Bool` -> `@State private var focused = false`. All call sites
   (`ShInputGroup(focused:)`, `.onChange(of: focused)`, `focused = true/false`, `.padding(.bottom, focused ? ...)`) work unchanged.
3. `updateUIView` hardening (defence in depth): only drive the responder when it actually differs:
   `if isFocused != v.isFirstResponder { DispatchQueue.main.async { ... } }` inside the existing `isFocused != c.lastFocus` branch.
   Never resign because of a stale binding while `v.markedTextRange != nil`.
`V4GalleryScenes.swift:447` uses `ShTextarea(text:placeholder:)` without focus: unaffected.

Follow-ups (not required for the bug, recommended for the harness composer):
- While `markedTextRange != nil`, do not publish the marked string to `session.draft` (the send glyph lights up on raw pinyin
  letters, and `updatePredictedIntent` classifies "nihao"). Publish on commit only; keep a separate `isComposing` bit if the glyph must react.
- `ShTextView.updateUIView` sets `typingAttributes` on every update when unmarked; harmless in tests but compare-before-set.

## 5. Regression tests to add

1. DEBUG scene `ime-selftest` (above) kept in `App/Sources/Debug/`; add to the Mac CI list in scripts so `PASS` is greppable.
2. HiDesign unit test (Swift Testing, UIKit host, runs via `scripts/mac.sh test design`): `ShTextareaIMETests` hosting
   `ShTextarea(text: $s, focus: $f)` (host view with `@State` text/focus) in a `UIWindow` via `UIHostingController`; become first responder,
   run the A/B/C loops on `findTextView()`, assert text, marked state, identity, `isFirstResponder`, and `f == true` after each step.
   A second test: set `f = false` programmatically -> responder resigns; set `f = true` -> becomes first responder.
3. A guard against the original mistake: assert `ShTextarea` has no `FocusState` parameter (the type change in step 1 makes the old call site not compile).

## 6. Riskiest unknowns

- Real Pinyin (and Zhuyin, Kana, Handwriting, dictation) IME behaviour is only simulated at the UITextInput layer; confirm on the 13 Pro Max after the fix with one full line, candidate bar taps, and 9-key.
- Whether iOS 27 additionally calls `textViewDidEndEditing` during candidate selection (the delegate then writes `focused=false`; with a plain Binding that is only cosmetic, with the old code it is another resign path).
- Marked-text publish to `session.draft` (follow-up) alters send-glyph timing; owner UX decision.
- `TextField`-based inputs (search, pair code, settings) were checked by code only, not driven on device.
