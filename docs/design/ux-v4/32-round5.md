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
7. The way back follows rule 2 (review). A send that puts the keyboard away (Keep, Remind, Task, an approval reply) used to collapse
   the composer on its own 350 ms spring while the keyboard moved: `perform` clears the draft one main-actor turn after `focused =
   false`. Recorded (`send/before-428-send-keep-frames.png`, frames 14-30): the mode word floats above a collapsing box that leaves the
   keyboard top. Now the composer holds its two-row shape until the keyboard has landed (`ShKeyboard.waitUntilHidden`), then
   collapses with `Motion.td.layout` (`send/after-*-send-keep-frames.png`: the box rides down intact, lands, then collapses 250 ms
   later). The mode word is hidden while held and through the collapse (it would name the empty field's mode). A recording started
   with the keyboard up grows only once the keyboard is down (`ShKeyboard.isVisible` false on `didHide`). Scene: `-HiScene
   motion-send` (type, send as Keep, 3 cycles); `-HiMotionNoHold 1` replays the old behaviour for "before".
   The collapse needs the main actor after the keyboard's `didHide`; while the send's own work (`perform`: router, store) holds the
   main actor it waits. Measured on the simulator: 250-300 ms after landing on most sends, up to ~700 ms on some (428 first send,
   375 second send, where it came together with the Trace update). The box stays whole and still meanwhile; it never moves on its own
   while the keyboard moves.

Expansion rule (`HomeComposer.expands`, tested in `HomeMotionTests`): two rows when there is something to send or being written:
committed text, marked pinyin text (the full line width for the first composition too: spec harness 10.1 item 5 asks 20 CJK
characters on line one at 428), an attachment (Send is available, so the mode word must say what it will do), a recording with
the keyboard down, or a held send. Focus alone is never an input. This revises harness spec 10.1 item 5 ("expands when focused");
the spec now points here.

Tried and rejected: inset Home by the keyboard notifications in a SwiftUI spring fitted to the keyboard (curve 7 measured as a
critically damped spring, response 0.26 s show / 0.285 s hide). Coherent, but it starts 1-3 app frames after the keyboard and fell up
to 100 pt behind on a loaded simulator. The render-server path has no such lag.

Also touched: the mode word was parked in a zero-width frame while hidden and slid in from there; it now waits, hidden, on the row
it will appear on. The menu rows stayed invisible on the first open when a quick swipe was already past 2 % on the panel's first frame
(`onChange(initial: true)`).

Simulator note for the keyboard UI tests: a fresh simulator has only the system language's keyboard; `KeyboardUITests` expects English,
Pinyin and Emoji (`defaults write -g AppleKeyboards` as on the IME simulator), otherwise its three pinyin cases fail for that reason alone.
With the keyboards set (`ANetHi MOTION` 428 and `ANetHi MOTION mini` 375), all 11 cases pass in en and zh-Hans at both widths,
including the pinyin cases (the composer now grows on the first marked letter: `tests/composer-pinyin-candidates.*.png`).

### b. Swipe right anywhere on Home opens the menu (owner item 3)

The window-level pan (`MenuPanInstaller`, numbers in `MenuPanTargets`) already followed the finger, rubber-banded and settled by
velocity. Why it felt hard:

- **The begin check failed slow swipes.** UIKit asks `gestureRecognizerShouldBegin` once, right after its own ~10 pt hysteresis, with
  the translation since that point (logged: 2-3 pt); the rule then demanded 10 pt in x, so a slow or slightly diagonal swipe failed the
  recognizer for the whole touch. Now the check only reads the direction (x >= 1 pt and |dx| > 1.5 |dy|); vertical drags still never
  begin.
- **Undecided until 10 pt (review).** Reading a direction from 2-3 pt lets finger jitter decide: a vertical scroll of a long answer
  that wiggles sideways just when UIKit asks begins the recognizer, and `.began` used to resign the keyboard and cancel the touch
  targets at once (reproduced with a synthesized path on the old code: the keyboard dropped). Now `.began` does nothing; the drag
  stays undecided until it has travelled `slop` (10 pt) more, then `MenuPanTargets.commitment` decides by that whole travel:
  horizontal-dominant in the menu's direction commits (progress, keyboard resign, touch-target cancel), anything else cancels the
  recognizer with no side effect (logged `reject t=4,-9`). The same applies to a vertical scroll of the open menu's list. A flick
  shorter than 10 pt after UIKit's hysteresis does nothing.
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

Tests: `MenuPanTargetsTests` (begin rule, slow swipe, keyboard-up case, commitment), `MenuSwipeUITests` (mid-Stage, slow diagonal,
top bar, edge, while writing, over the cards (probe asserted, no card tapped), along the Trace row without firing it; swipe left along
a menu row closes and the page probe (`page.destination`, Debug) still says `home`; vertical drag, drag in the edited text, composer,
live selection do not open; a vertical drag with a sideways wiggle at the hysteresis point while writing keeps the keyboard and never
mounts a menu row; the same wiggle followed by a right swipe still opens). The wiggle tests drive a cornered touch path through
XCUIAutomation's event synthesis (`TouchPath`, Objective-C runtime, test target only); XCUITest's public drag is a straight line.

### c. Hi's mark (owner item 4)

The owner saw the smiley nowhere. Where it belongs, following "without thought" and emptiness: **the mark marks Hi speaking.**

- **Stage:** the full mark, 28 pt, left on the text gutter (x 24), 16 pt above the first line of whatever Hi says: the greeting, an empty
  Home, an answer from thinking to done, a notice, a running task. Not above your own voice (recording) or a decision (approval).
  It steps back as you write (with the greeting on focus; for an answer on the first character) and returns after the keyboard settles.
  Static: it never takes part in the occupant swap (no blur, no offset, no transition); showing and hiding fade its container only.
  Over a recording or an approval it is not in the layout at all (review): an invisible 44 pt block there pushed a near-fitting
  approval into scrolling and hid the cards 44 pt sooner. Where it shows it counts for the card shelf's fit rule (clear space).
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

### Review round (round 5 review findings, motion)

Fixed: menu drag undecided until 10 pt (b); send and recording keep the composer's shape while the keyboard moves (a, rule 7);
expansion also for marked text and attachments, spec 10.1 item 5 now points here (a); Hi's mark out of the layout over recording
and approval (c); tests: card probe asserted unconditionally, menu-row swipe asserts the page probe, two wiggle-path tests.

Results (`/data/projs/anet-ios/artifacts/r5/motion/tests/*.summary.json`, xcresult summaries): `MenuSwipeUITests` 14/14 (428 en,
428 zh-Hans, 375 en); `CardsUITests` 17/17 (428, 375; fit and hysteresis included); `KeyboardUITests` 11/11 (en and zh-Hans at 428
and 375); `MenuPanTargetsTests` + `MenuDestinationTests` 23/23; `HomeMotionTests` 5/5. The drift test was also run against the
previous pan code: it failed there ("the keyboard stays"), so it guards the case. Send recordings: `send/` (before/after × 428/375,
60 fps frame sheets).

