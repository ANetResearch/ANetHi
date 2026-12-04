# 32 · Round 5 (owner feedback 2026-12-04)

Each stream writes its own section; keep edits inside yours.

## Motion (stream "motion": owner items 2, 3, 4)

Branch `p5/motion`. Evidence: `/data/projs/anet-ios/artifacts/r5/motion/` (60 fps simulator recordings, frame sheets, screenshots).

### a. The composer follows the keyboard (owner item 2)

**What was wrong (measured, not guessed).** Recordings of a timed focus / blur (`-HiScene motion-focus`, 428 pt) were cut into
60 fps frames; a script read the keyboard top and the first Stage text row in every frame (`before-428.mp4`, `before-428-*-frames.png`).

| | focus | blur |
|---|---|---|
| before | Stage jumped 15 pt one frame before the keyboard moved, then drifted 32 pt against the keyboard while it moved; the composer box and the mode word were drawn at their END position at once, ~300 pt above the field that was still travelling with the keyboard ("ghost box"). | Stage jumped 40 pt one frame before the keyboard started down, then settled 40 pt after it stopped. |
| after | distance Stage text to keyboard top changes smoothly and monotonically from rest to end (347 -> 316 pt at 428, 382 -> 350 pt at 375), from the first frame the keyboard moves; no ghost. | same, no early jump (`after-428-*-frames.png`, `after-375-*-frames.png`). |

Causes: (1) the composer changed shape (pill -> two rows) on the focus flag, one transaction before the keyboard moved, with a
250 ms animation of its own inside `ShInputGroup`; (2) the 8 pt gap above the keyboard was keyed on focus too; (3) the focus ring
faded with a SwiftUI animation: a layer under a SwiftUI animation is not carried by the keyboard's animation and lands at its end
position at once; (4) the Trace row collapsed to 0 when the trace cleared on blur (an empty `ZStack` ignored its min height).

Rules now (`HomeStage`, `HomeComposer`, `ShInputGroup`):

1. Home rides SwiftUI's own keyboard avoidance. It moves existing layers on the keyboard's exact curve in the render server.
2. Nothing the keyboard moves changes shape in that transaction. **Focus = move; first character = grow.** The pill goes up with the
   keyboard unchanged; it grows to two rows (mode word, Send) when the first character or a recording arrives, with the native
   `.smooth` spring (`Motion.td.layout`, 350 ms, no bounce) while the keyboard is still. One thing at a time: there is nothing to
   send, so nothing to name, before the first character. The placeholder leaves with the first character without a cross-fade.
3. Nothing the keyboard moves runs a SwiftUI animation of its own at focus time: the focus ring switches instantly.
4. The one keyboard-driven change, the 8 pt gap, is derived from Home's own geometry (`HomeMetrics.keyboardUp`) inside the keyboard's
   transaction, never from the focus flag.
5. The Trace row keeps its 44 pt when empty.
6. What fades IN on the Stage when the keyboard goes down (greeting, Hi's mark) waits `HomeMetrics.keyboardSettle` (300 ms):
   the Stage's scroll view is still growing then and clipped the top of the fading greeting at 375 pt.

Tried and rejected: inset Home by the keyboard notifications in a SwiftUI spring fitted to the keyboard (curve 7 measured as a
critically damped spring, response 0.26 s show / 0.285 s hide). Coherent, but it starts 1-3 app frames after the keyboard and fell up
to 100 pt behind on a loaded simulator. The render-server path has no such lag.

Also touched: the mode word was parked in a zero-width frame while hidden and slid in from there; it now waits, hidden, on the row
it will appear on. The menu rows stayed invisible on the first open when a quick swipe was already past 2 % on the panel's first frame
(`onChange(initial: true)`).

Simulator note for the keyboard UI tests: a fresh simulator has only the system language's keyboard; `KeyboardUITests` expects English,
Pinyin and Emoji (`defaults write -g AppleKeyboards` as on the IME simulator), otherwise its three pinyin cases fail for that reason alone.

### b. Swipe right anywhere on Home opens the menu (owner item 3)

The window-level pan (`MenuPanInstaller`, numbers in `MenuPanTargets`) already followed the finger, rubber-banded and settled by
velocity. Why it felt hard:

- **The begin check failed slow swipes.** UIKit asks `gestureRecognizerShouldBegin` once, right after its own hysteresis (logged: as
  early as 2 pt of movement); the rule then demanded 10 pt in x, so a slow or slightly diagonal swipe failed the recognizer for the whole
  touch. Now the check only reads the direction (x >= 1 pt and |dx| > 1.5 |dy|); vertical drags still never begin.
- **The drag did not own the finger.** The window pan runs simultaneously with everything, so a button under the start point still
  fired on lift: a left swipe along a menu row closed the menu and opened that page; a right swipe along the Trace row opened its Peek
  (and the menu did not open). Once the drag begins it now cancels the recognizers under the finger below the window (scroll views
  keep their pan; the one that mattered was the scroll view's delayed-touches recognizer). Debug builds log every begin decision
  (`category == "menupan"`).
- **Writing blocked it.** Keyboard up / composer focused blocked opening, also from the edge. Now a right swipe opens the menu while
  writing too, and the keyboard goes down (the draft stays). Still blocked: a live text selection, IME composition (resigning would
  commit raw pinyin), a drag that starts inside the text being edited, recording, hold-to-approve, any overlay.
- **The area.** All of Home now (top bar included); the composer keeps its exclusion (only the 28 pt edge works over it); a child that
  scrolls sideways claims a sideways drag first (generic check for any horizontally scrollable `UIScrollView` under the finger; the
  card shelf does not scroll, so a swipe that starts on a card opens the menu and does not tap the card).

Tests: `MenuPanTargetsTests` (begin rule, slow swipe, keyboard-up case), `MenuSwipeUITests` (mid-Stage, slow diagonal, top bar,
edge, while writing, over the cards, along the Trace row without firing it; swipe left along a menu row closes without navigating;
vertical drag, drag in the edited text, composer, live selection do not open).

### c. Hi's mark (owner item 4)

The owner saw the smiley nowhere. Where it belongs, following "without thought" and emptiness: **the mark marks Hi speaking.**

- **Stage:** the full mark, 28 pt, left on the text gutter (x 24), 16 pt above the first line of whatever Hi says: the greeting, an empty
  Home, an answer from thinking to done, a notice, a running task. Not above your own voice (recording) or a decision (approval).
  It steps back as you write (with the greeting on focus; for an answer on the first character) and returns after the keyboard settles.
  Static: it never takes part in the occupant swap (no blur, no offset, no transition); showing and hiding fade its container only.
  "Alive" while thinking / working comes from the line under it (shimmer, step line), never from the mark.
- **Menu header:** the mark (28 pt) before `Hi`, replacing the text-only brand (10.3.7 removed the red dot there because red means
  "waiting for you"; the smiley's red ring is the brand, not a dot or badge, so the rule holds).
- Faces: `AnetSmiley(face: .auto)`: light face on light paper, dark face in Dark Mode; 28 > 24 so never the small dark-only mark.
  Clear space >= 7 pt on every side (gutter 24, 16 to the text, empty paper above and right). Decorative for VoiceOver.

Screenshots: `shots/` (first run, greeting, thinking, run, answer, cards, menu × en / zh-Hans × light / dark × 428 / 375).

### Device checks for the lead (iPhone 18 Pro Max, 120 Hz)

1. Home with an answer: tap the composer. The pill rides up glued to the keyboard top in one movement; nothing (box, ring, mode word)
   arrives early or late; no jump before the keyboard starts. Tap blank Stage: it rides down the same way.
2. Type one letter: the pill grows upward to two rows (mode word appears bottom-left); the placeholder is gone at once.
3. Greeting: focus fades the greeting and the mark as they move; blur brings them back after the keyboard has landed, not clipped.
4. Swipe right slowly from the middle of the Stage, from the top bar, over a card (no card opens), and while the keyboard is up (it
   goes down, the draft stays). Vertical scroll of a long answer never opens the menu; a drag inside the text being edited moves the
   cursor, not the menu.
5. Hi's mark above the greeting, a thinking answer and a running task, light and dark; in the menu header beside `Hi`.
