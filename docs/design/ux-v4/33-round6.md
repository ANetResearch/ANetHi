# 33 · Round 6

Sections from the round-6 streams (merged by the lead). Owner feedback of 2026-12-06 from the iPhone 18 Pro Max.

## island

Owner item 6: "The Dynamic Island got bigger, bad. Keep it compact. The smiley is clipped at the left edge (move it right); some tasteful
motion on state changes; the black lines in the face disappeared: use the face filled white keeping the full pattern (the island is black).
A rotating step text, but NOT in the compact presentation if it makes the island wider." Owner approval 2026-12-05 for the white face and
motion in the island.

### 1. Why it looked bigger (measured)

Simulator "ANetHi ISLAND" = iPhone 18 Pro Max, iOS 27.2. The real system island is in `xcrun simctl io <sim> screenshot --mask=black` once
the app is in the background (`simctl launch <sim> com.apple.Preferences`). Pill edges measured on the row through the pill centre (3x
screenshots, light Settings behind the black pill, a short PIL script; numbers in pt):

| Island | Width | Height | Left side grows by | Right side grows by |
|---|---|---|---|---|
| no activity (bare) | 94.7 | 36.7 | | |
| plain system-style activity (SF timer symbol + "1:23") | 163.0 | 36.7 | 29.4 | 39.0 |
| before, working (24 pt small dark mark, 16 pt glyph) | 149.0 | 36.7 | 31.0 | 23.4 |
| before, needs attention (red dot + glyph) | 158.7 | 36.7 | 31.0 | 33.0 |
| after, every state (20 pt white face + 2 pt inset, 16 pt glyph) | 146.7 | 36.7 | 29.0 | 23.0 |
| leading mark with an EMPTY trailing region | 149.0 | 36.7 | 31.0 | 23.4 |

Findings:

1. The compact island never grows taller: 36.7 pt in every case (the 24 pt mark did not make it taller).
2. Each side grows by its content plus 7.3 pt, and by at least about 23.4 pt even when that side is empty. On this phone the bare island is
   only 94.7 pt, so ANY compact Live Activity makes it 50 % wider (a system timer: +72 %). Our compact was already narrower than a plain
   system activity; the needs-attention dot added 9.7 pt. That is the part we control and it is now 146.7 pt in every state.
3. The 24 pt mark started 7.3 pt from the pill's end; with an 18.3 pt end radius its top-left corner node sat about 2 pt inside the curve:
   that is the "clipped" smiley. The 20 pt mark 9.3 pt from the end keeps the corner of its box 4.8 pt inside (the drawn corner is rounded about 1 pt further in, so its 5 pt clear space holds).
4. `alertConfiguration` is sent only when the card ENTERS needs attention (`PresenceCoalescer`, tested): that is the only update that
   expands the island (simulator: the alert expands it for about 5 s, then it returns to compact). No other path expands it.
5. Not reproducible here, and the most likely cause of "bigger" on the device: TWO activities at once. A research run the owner starts
   also submits a `BGContinuedProcessingTask` (`HarnessLifecycle.startContinued`), and iOS shows that task's own progress UI next to our
   Live Activity; with two activities the island shows one attached and one detached (minimal) bubble, a visibly larger footprint.
   The simulator refuses the task ("BGTaskScheduler is not available on this platform"), so this needs the device check D1 below. The
   recording activity (Action Button / mic) during a run is the same situation and is legitimate.
6. On the simulator, two activities of the SAME app never split (the system shows one compact); only another app's activity (or the
   system's) does (round 5 note in doc 31).

If D1 confirms the second bubble, the options are product decisions for the owner (not implemented): (a) accept it while the app is in
the background (the system card is the one that keeps the run alive); (b) end our activity while the continued task runs and request it
again when the app is opened (a Live Activity cannot be started from the background, so "completed" and "needs you" would then reach
the owner as a notification instead of the island); (c) stop using the continued task for short runs.

### 2. What changed

- Mark: `AnetSmiley(face: .island)` = the official light face with its full pattern at every size (never the small mark), 20 pt in
  compact and minimal, 28 pt in expanded, compact inset 2 pt (doc 31 4.3). `Shared/AnetSmiley.swift` brand note updated.
- Compact trailing: one 16 pt Lucide glyph, no dot, no text, no number (`PresenceCompactTrailing`). Needs attention is still said by its
  glyph, the red keyline, the alert, and the dot in the expanded and Lock Screen badges.
- Expanded trailing: the state word without the glyph ("Needs attention" was cut to "Needs attenti..." beside a glyph), 4 pt off the edge.
- Motion (doc 31 4.4): the mark nods when the run needs you (anchored at its top it grows 12 % and settles) and bounces when it is done
  (anchored at its tail); scale transitions on the branches of a `switch` over `PresenceMarkBeat`, `Motion.td.bounce(0.5)`; nothing
  else moves it; Reduce Motion: still.
- Step ticker (`PresenceTicker`): expanded island and Lock Screen only; each new step pushes the previous one up and out. Driven by the
  updates the bridge already sends (at most one per 5 s, `PresenceCoalescer`). New: repeated page reads are counted, "Reading page 2"
  (`PresenceStepTally`, key `run.step.fetch.n`, en + zh-Hans); the number is inside the existing `stepLine`, so the payload does not grow.
  A run first seen part-way (adopted after a relaunch) is not numbered rather than numbered wrongly.
- Icon sizes: ICON-STD v1 12 / 16 / 20 / 24 / 28 only, in Shared and Extensions too (the island crashed on 14 pt on 2026-12-05); the island
  uses 16 (glyph) and the badge 16; the comment block of `Shared/PresenceViews.swift` says so.

### 3. Tests and evidence

- `PresenceTests`: island face at 16-28 pt in both schemes is `AnetSmileyLight`; placement table (20 / 28, `.island`); `theCompactIslandStaysSmall`
  (mark + clear space fit 36.7 pt, corner 5 pt inside the end radius, no wider than the old 24 pt mark, 16 pt glyph);
  `theCompactIslandShowsNoText` (source guard: no `Text(`, ticker, badge, dot, step or progress in the compact / minimal closures);
  `theMarkMovesOnlyWhenItNeedsYouOrIsDone`; `presenceViewsUseNoEnumID` (section 5).
- `PresenceWiringTests`: `theTickerCountsThePagesARunReads` (tally, words, mapper), `theCardNumbersThePagesOfAResearchRun` (bridge).
- Screenshots and recordings: `artifacts/r6/island/` (index in its README).

### 4. Device checks (iPhone 18 Pro Max, lead)

- D1 (cause): start "帮我调研一下康冠科技，形成一份报告", go to the Home Screen within 2 s, screenshot the island at 5 s and 30 s. Count the
  shapes: one pill = ours only; pill + separate circle (or a progress ring) = the system's continued-processing UI is the second
  activity. Long-press each to see whose it is.
- D2 (size): with only our activity, the compact pill should be as wide as with a Clock timer running, or narrower; the white face sits
  clear of the left end; no dot in compact even when it needs you.
- D3 (motion): trigger an approval (a task that needs your OK): the island expands once (the alert), and in compact the mark nods once;
  when the task completes the mark bounces once. Nothing moves in between. Settings > Accessibility > Motion > Reduce Motion: no movement.
- D4 (ticker): long-press the island during a research run: the step line changes "Searching the web" -> "Reading page 1" -> "Reading
  page 2" -> "Writing the report", pushed upward; same on the Lock Screen; Chinese after switching Hi to 中文.
- D5 (flicker): during a long run the mark must not dim on every step update (see section 5).

### 5. What the simulator taught about Live Activity motion

Measured by recording the real island (`simctl io recordVideo`, 15 fps) through scripted updates and tracking the mark's pixels:

1. An enum `.id(state)` (it was on the state glyph and the badge since round 2) makes the system cross-fade that view on EVERY update,
   even when its value did not change: the white mark, with such an id, dipped to grey for about 0.3 s at each step update. The same view
   with no id, with a String id, with `.transition(.identity)`, `.contentTransition(.identity)` or a bare `.animation(_:value:)` did not.
   So: no enum ids in Live Activity views (`presenceViewsUseNoEnumID`), the mark's motion hangs on `switch` branches, the ticker on
   `.id(text)` (a String).
2. The system stops drawing a transition a few frames before its end and keeps that frame until the next update. An offset transition
   left the mark 0.5-1.1 pt off its place, a fade left it grey or doubled, a grow-in from smaller left it 3 % small (a spring was no
   better than a fixed curve). A shrink-in from 112 % ends at most about 1.5 % large, which cannot be seen: that is the shape used.
3. Two activities of one app never split the simulator island; `BGContinuedProcessingTask` cannot run on the simulator. Both are D1.

