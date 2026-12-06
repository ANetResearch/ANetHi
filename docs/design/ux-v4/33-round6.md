# UX v4 · Round 6 (2026-12-06)

## photo

Owner item 3: "Taking a photo just kept it without understanding. Hi should understand the image and ask what the owner wants to do with it."
Binding rule from it: a photo or screenshot sent without words is never silently kept. Contract in `docs/design/intent/00-spec.md` §7.1.

### The moment

One thing at a time, little text. The photo arrives in the composer as before (a quiet `Photo` badge). Within about half a second (the
on-device analysis that already ran for the router, now also reading barcodes / QR codes, a document outline and a face count) the Stage
asks:

```
A receipt                                  <- what Hi saw, one muted line, or nothing
What should I do with this?                <- the question, Stage size
( Keep as a document ) ( Ask about it ) ( Remind me )
```

zh-Hans: 一张小票 / 这张要做什么？/ 存为文档 · 问问这张 · 提醒我.

- The seen line proves understanding without describing the photo: a link's host, "A receipt", "A document", the first line of text in
  quotes, "3 people" (a count, never who), "Food" / "A place" / "An object". When nothing was found it is absent and the question stands alone.
- The answers come from what was found (table in §7.1): a link offers Open the link; a receipt or document Keep as a document; text Keep
  the text; nothing Keep it. Every set has exactly one way to keep, and Ask about it. Never more than three. They are quiet outline pills
  that wrap at 375 pt; none is styled as the default, because the owner, not Hi, decides.
- The composer stays as it was, open for any answer. With only the photo the primary button is the mic (say it), and the mode word steps
  back, because Send would have nothing to decide on. Typing brings Send and the mode word back; the word now judges the words with the
  photo's text and scene as context. Speaking answers the question: the transcript goes through the router with the photo.
- Ask about it puts the cursor in the composer with Chat chosen; Remind me writes "Remind me" and chooses Remind, so the owner says when.
  The keeping answers act at once, through the router (the Trace line, Change and undo are the usual ones).
- Nothing is lost. The question stays while its photo is in the draft, through typing; a recording or an approval may take the Stage,
  the question waits behind it and comes back. Removing the badge removes the question. Leaving the app without answering keeps the
  photo (and any words typed), and on return a single toast says "Kept the photo you left" / "你留下的照片已记下".
- No cloud vision. The image never leaves the phone; a chosen answer sends only the recognised text and scene words, as before.

### Why not keep it and ask afterwards

Keep-then-ask leaves a note the owner did not choose and a question about something already done; the round 5 owner test showed exactly
that feeling ("just kept it"). Asking first costs one tap for the plain keep and gives every other intent a direct path.

### Implementation

- `HiIntent/PhotoQuestion.swift`: `PhotoQuestion.asks`, `PhotoFindings`, `suggestions(for:)`, `seen(_:)`, link safety (http/https only,
  a lone domain-like line counts as a link, a paragraph with a link is text). Pure; `PhotoQuestionTests` (16 cases).
- `MediaAnalyzer`: barcodes, document outline, face count in the same parallel pass, same 1.5 s limit.
- `StageNotice.Kind.question` + `QuestionStage` (generic: detail, title, wrapping answers). No new `StageOccupant` case and no change to
  `StageState`; the question is a notice to the arbiter (waits behind recording / approval, demoted by a send).
- `NoteSession+PhotoQuestion.swift`: `photoQuestion`, `awaitsWords`, `updatePhotoQuestion` (from `refreshModeWord`), the answers
  (`StageDriver.answerPhoto`), keep-on-leave in a background task (expiration handler is an explicit `@Sendable` closure that asserts
  the main actor), the Stage sync.
- Voice: `routeDictation` sends the transcript with the photo while the question stands (minimal change, marked "Round 6").

### Tests and evidence

- Unit: `PhotoQuestionTests` (suggestion mapping, seen line, link safety, thresholds, several photos, media context).
- UI (IntentUITests, en and zh-Hans): `testImageWithoutWordsAsksWhatToDo` (replaces `testImageWithoutWordsDefaultsToKeep`),
  `testPhotoQuestionFollowsWhatWasFound` (text screenshot, photo of an object, QR code, receipt; real Vision on fixtures in
  `App/UITests/Fixtures/`), `testTypedAnswerGoesWithThePhoto`, `testLeavingWithoutAnsweringKeepsThePhoto`.
- Screenshots: `artifacts/r6/photo/{en428,zh428,en375,zh375}/` (`photo-<kind>.<lang>.<width>.png`; 428 = iPhone 13 Pro Max sim, 375 = iPhone 13 mini sim).
- Results: HiIntentTests 183/183; IntentUITests en 19/19 at 428; photo tests zh-Hans at 428 and en / zh-Hans at 375 pass.
