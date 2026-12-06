# 33 · Round 6 (owner feedback 2026-12-06)

## history

Stream `history`, branch `p6/history`. Owner items 4 (the research report stays huge on Home and cannot be collapsed) and 5 (scrolling up
on Home shows nothing; it should reveal the past like Telegram). Evidence: `/data/projs/anet-ios/artifacts/r6/history/`.

### 5. The past above the present

**Shape.** Home's Stage scroll view now holds two things in one `LazyVStack`: the history (oldest day at the top) and, last, the present
block (Hi's mark + the one Stage occupant) with a minimum height of the whole Stage zone. So at rest the viewport is exactly the present:
the greeting, an answer, a run, empty paper; nothing of the past is in view and A2 (one thing + one Trace line) holds on the first screen.
Scrolling up (finger moves down) slides the present down and the past comes in from above, newest just above the present. Telegram's
order, no inversion trick: the scroll view is anchored to the bottom (`defaultScrollAnchor(.bottom)`, all roles), so a page arriving above
or a row measuring taller than its estimate changes content above the viewport and never moves what is on screen.

**Rows, no bubbles.** Bubbles say "two parties in a chat"; Hi is mostly a notebook that answers sometimes, and boxes on prose are against
A6 and the emptiness concept. A row is plain text on paper with the 24 pt gutter of the Stage: the owner's words in Geist 14 muted (small,
grey: they wrote it, they know it), Hi's words in Geist 16 foreground (normal text: an answer, a run's result, a report's title), one meta
line in 13 muted with a 12 pt Lucide glyph only where there are no words (a photo, a link, a file, a reminder's tag `To-do · Fri 09:00`,
a task's end: `Done on your computer`, `Didn't finish`). Clipped to 3 lines (owner) / 4 lines (Hi); the Peek has the rest. The whole row is
one ghost `ShButton` (44 pt target, pressed tint), so it is a real control for VoiceOver ("You: ... . Hi: ...").

**Days.** `LazyVStack(pinnedViews: .sectionHeaders)`: one section per day, its header a `ShBadge(.secondary)` chip at the gutter (Today,
Yesterday, `Mon 30 Nov`, with the year when not this year). The chip of the day on screen sticks to the top of the Stage while that
day scrolls. The top fade (2.4) is off while history is in view (it would fade the sticky chip); the card shelf steps aside too (it
belongs to the present: `CardShelf(away:)`).

**What is in it (nothing new is stored).** `HistoryFeed` (HiCore) reads the vault: memories (typed notes, voice, photos, screenshots, links,
files, Hi's documents and kept results), asks (question + answer) and tasks sent to the computer; deleted rows and the internal `hrun_`
tasks are not history. The app adds what the vault does not hold: the local agent's runs from its journal (`LocalAgent.Environment.archive`,
newest 500, plus the runs in memory, with their results and report) and this launch's chat turns (chat answers are never stored, a kept
one is a memory: the run / chat row replaces its `mem_<id>` copy). Whatever is on the Stage now or queued behind it is left out
(`StageState.presentIDs`): the present is not repeated above itself; it joins the history when it leaves the Stage.

**Paging.** A page is the newest 60 rows older than a cursor, merged over the three tables (each gives its newest 61, so the merged first
60 are exact). A page never splits one moment: rows within 1 ms of the edge are read whole (a memory's time comes from its JSON, the
window from the REAL column; they may differ by an ulp), the next page starts 1 ms below. Reads run off the main actor. The first page
loads with Home; the next one when the viewport's top is within two screens of the loaded top. Runs older than the loaded vault time wait
for their page (a run from last month never shows above yesterday's notes). The newest page is read again (debounced 350 ms) when the
stream, the runs or the chat change; a row forgotten from its Peek leaves at once (`revalidate`).

**Opening.** A row opens what it is: a note, voice, photo, link, ask or task in its Peek (`stage.open(.peek(entryID:))`); a document
note (a run's report) also through that Peek entry point, so the docs stream's Markdown / HTML viewer applies there without changes here; a
run or a chat turn (no stream entry) in a new drawer `HomeDrawer.record(id:)` (the words, Hi's text in full while in memory, Open for the
report, Copy).

**Back.** A small outline `arrow-down` button (`history.now`, "Back to now") shows at the Stage's bottom right once the owner is more
than half a Stage up; a send, a new occupant or the composer's "bottom" scroll request bring the present back too.

**Gestures.** Vertical drags scroll; the window-level menu pan still only commits on a horizontal-dominant drag (round 5), so a right swipe
over the history opens the menu (`HistoryUITests.testRightSwipeOverHistoryOpensTheMenu`). While writing, dragging the Stage down by 24 pt
puts the keyboard away (spec 10 item 1; the scroll now moves, so this is read from the scroll phase and offset, besides the existing
blank-area gesture). Keyboard avoidance is SwiftUI's own as before: the zone shrinks, the bottom anchor keeps the present glued above the
composer.

### 4. A finished result folds after it has been read

Which results fold (`StageState.foldableID`, `ResultFold.folds`): a finished run that saved its report (always), a finished run with a long
result, a finished long answer (ask or chat). Long = weighted length > 260 (`StageScale`: where an answer reaches its smallest sizes) or
6 lines. Short results do not fold: there is nothing to put away.

They are shown large once. They fold, to one row (`FoldedResult`: glyph, title (the report's title, the task, or the question) and
Open), when the owner has read them. The rules are pure and tested (`HiCore/Stage/ResultFold.swift`, `ResultFoldTests`):

| The owner... | Folds |
|---|---|
| taps **Fold** (ghost button with `chevron-down` after Copy on a run; under a long answer) | now, `Motion.td.layout` |
| **swipes down** on the result (when it fits the Stage and the keyboard is down) | now; the drag is the fold's (the scroll is disabled for that one state), the next swipe scrolls into the history |
| taps **Open** (the report's Peek) | when the drawer is closed and the Stage is back in view, never behind the drawer |
| scrolls up past it into the history (a third of the Stage) | at once if it fits the Stage (the present block keeps the zone's height: nothing moves); a taller result when they come back to rest at the bottom |
| leaves Hi after it was on screen for 2 s and comes back | on return; a result that finished while Hi was in the background was never seen and stays large |
| sends something | it leaves the Stage altogether (as before, `userSent`), into the history |

Folded, Open opens the report's Peek (run with a report), the ask's Peek, or the record drawer (run without report, chat answer). The
Peek shows the whole answer (`AnswerStage(onStage: false)` never folds).

A swipe down folds only a result that fits the Stage. A result taller than the Stage must scroll to be read, and a downward drag is
that scroll; it folds by the control (always in view at the bottom, next to Copy) or by the read rule (scrolling up past it into the
history, then coming back). Tried in thought and rejected: a swipe that folds a tall result would make its first lines unreadable
without Open; clipping tall results to the Stage would undo round 5's long-answer reading.

### Performance (1000+ items)

Simulator `ANetHi HIST` (iPhone 18 Pro, iOS 27.2, Debug build, a Mac shared by six streams), fixture `large` (5000 items over 120 days):

- `HistoryUITests.testScrollFramePacing` (the app's own display-link meter, `-HiFrameMeter 1`): 15 fast flings up from the present
  to the oldest day, loading all 84 pages on the way: 1543 frames while moving, 61 over 1.5 x the frame interval (4 %), worst 89 ms
  (a page arriving). `items=5001 days=121`.
- `testScrollPerformance` (`XCTOSSignpostMetric.scrollingAndDecelerationMetric`, 3 x 4 flings): drag + deceleration 2.683 s, RSD 0.009 %
  (the simulator does not report hitch ratios).
- At rest only the first page is read (60 rows); a page is read off the main actor (three indexed `ORDER BY time DESC LIMIT 61` queries).

### Tests

- HiKit (`scripts/mac.sh test kit`): `HistoryFeedTests` (1203 rows paged back exactly once and in order, one moment never split across
  pages, deleted / internal rows out, `since`, who said what, timeline grouping, extras waiting for their page, kept copies not repeated),
  `ResultFoldTests` (what folds; shown is not read; Open folds on return; scrolling away folds at once only when nothing moves;
  returning later folds only what was seen; fold / unfold). All kit suites pass.
- App (`scripts/mac.sh test app`): `HomeHistoryTests` (which occupant folds, signals only reach the Stage's result, the present is left
  out, runs and chat turns as rows, day chip labels). 280 tests pass.
- UI (`HistoryUITests`, 12): at rest only the present; scroll up shows rows and a sticky chip, back to now; older pages load; a row opens
  its Peek; a right swipe over the history opens the menu; frame pacing; scroll metric; Fold control and Open; swipe-down fold then the
  next swipe scrolls; Open folds on return; a tall result folds after reading past it.
  Regression: `KeyboardUITests` 11, `MenuSwipeUITests` 14, `CardsUITests` 17. All 54 pass in en and in zh-Hans (simulator `ANetHi HIST`,
  402 pt, English + Pinyin + Emoji keyboards). zh-Hans frame meter: 1456 frames, 45 hitches (3 %), worst 67 ms.

### Evidence

`/data/projs/anet-ios/artifacts/r6/history/`: `tests/` (UI test screenshots: rest, scrolled, sticky chip, older days, Peek, report large,
report folded, tall result folded; en and zh-Hans), `shots/rest-en.png`, `history-scroll.mp4` + `history-scroll-sheet.png` (45 s: scrolling
up through the past on the 5000-item fixture, sticky chips, back to now; the report shown large, folded, opened), `frames.txt` (meter).

### Device checks (iPhone 18 Pro Max)

1. Home at rest after a few days of use: only the present (greeting / last answer) and the Trace line; no row of the past visible.
2. Drag the Stage down slowly: the past slides in above, newest first; the date chip of the day on screen sticks at the top on a band of
   paper; keep flinging: older days keep coming without blank gaps or jumps; the arrow-down button bottom right returns to now.
3. Tap a past note / question / photo: its Peek opens. Tap a past research task: the drawer with your words, the result, Open (report).
4. While scrolled up, swipe right: the menu opens. While writing, drag the Stage down: the keyboard goes away, the draft stays.
5. Run "帮我调研一下康冠科技，形成一份报告": when done the result is large with Open / Copy / 收起. Tap 收起: one row, title + 打开.
   Repeat: swipe down on the result (if it fits) folds it; or tap 打开, read the report, close it: back on Home it is one row; or lock
   the phone after reading and come back: one row. Send anything: it leaves the Stage and is the newest row of the history.

### Open

- The history re-reads only its newest page by itself; an older row deleted elsewhere (Memory page) stays until Home is rebuilt or it is
  opened from the history (then it leaves).
- Chat answers are in the history for the current launch only (they are never stored; Keep stores one).
- Runs older than the newest 500 in the journal are not shown.
