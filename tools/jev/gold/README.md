# Jev gold set (independent test set)

`gold.jsonl`: 630 rows, 90 per mode, written for the intent decision spec (`docs/design/intent/00-spec.md`, sections 2-4). It is a **test set only**: never train on it, never tune thresholds on it more than once per model, and never let the training generator read it.

Row format:

```json
{"id":"g0001","ctx":{"via":..,"stage":..,"stage_age":..,"last":..,"last_age":..,"agents":..,"att":[..],"ocr":"..","scene":[..],"link":"..","text":".."},
 "mode":"note|remind|recall|chat|task|reply|app","where":null|"phone"|"computer","affirm":null|"yes"|"no"|"other","lang":"zh|en|mixed","note":".."}
```

## How it was built

- Every `text`, `ocr`, `scene` and `link` string was written by hand by the author of this stream (an AI session) from the spec alone. No LLM API was called, `tools/jev` (the training generator), `/data/projs/wt/ml` and `/data/projs/anet-ios-models` were never read, so the set shares no templates with the training data. It is hand-written by one author, not by independent human annotators: label bias of that single author is not removed.
- Source lives in `authoring/m_*.py` (one file per mode, plus `m_pairs.py` for contrast groups and `m_extra.py` for media, voice, typo rows). `authoring/build.py` only does bookkeeping: it fills the metadata defaults (below), trims surplus rows to 90 per mode and the language quota, shuffles with a fixed seed, assigns ids and writes the contrast ids into `note`. Rebuild with `python3 authoring/build.py gold.jsonl` (needs only the standard library, run from this directory).
- Surplus rows are dropped in a fixed order: plain rows first, then rows that only carry a note or are short; contrast-group rows, voice rows, media rows and typo/casual rows are never dropped.
- Metadata defaults (not the text) are filled by a seeded rule: `last`/`last_age` follow the stage (a kept note implies last=note, an agent question implies last=task, ...) or are random; `agents` is random (both 70%, phone 19%, computer 7%, none 4%) except that where=computer / where=phone rows bias towards a matching value; `stage_age` is random weighted to `now`. Contrast groups use fixed defaults (last=none, agents=both, stage_age=now) so only the intended cue differs.
- `via=share` is assigned to 40% of media rows by the same seeded rule, `via=shortcut` to 16 plain short-capture rows. 101 non-reply rows were given a stage that is unrelated to the input (a user who types a note while an approval card is open); these carry `stage occupied but input is unrelated to it` in `note` and are the hard negatives for `reply`.
- Validate: `python3 validate.py gold.jsonl` (all ctx keys in spec order, allowed values, att order and `*N` form, ocr <= 160, link <= 80, reply never with stage=none, where only on task and required there, affirm only on reply and required there). Stats: `python3 stats.py gold.jsonl`.

## Labelling decisions worth knowing

- `lang` is the language of `text`; when `text` is empty it is the language of the OCR (`zh` when there is neither).
- Empty text with media is `note` (spec section 2), including error screenshots with no words.
- `affirm`: `yes` = agreement, consent or a positive acknowledgement (可以, ok, 谢谢, 继续); `no` = refusal, cancellation, negation, request to redo (不行, 停一下, 重做, that's wrong); `other` = everything else, including corrections with new content (不对 是B3 is `other`, bare 不对 is `no`), choices (第二个), and follow-ups (为什么, tell me more).
- Undoing or deleting what was just kept ("撤销", "不用记了", "delete that") is `app`; changing its content ("改成4点", "make it Friday") is `reply`.
- `where`: drafting, summarising, translating, planning, sorting and rewriting text -> `phone`. Anything that sends or books (needs an account), touches files or apps, runs code, installs, converts or compresses media, or does web research -> `computer`. Hard cases are marked in `note` (e.g. summarising a shared link is `phone` on the assumption that the share extension already holds the article text).
- "remind me what X said" is `recall`; "remind me to X" is `remind`. A bare to-self imperative ("交房租", "pay by Dec 4") is `remind`; the same verb as a request to the assistant ("go ahead and send Jess the deck from my laptop", "帮我...") is `task`.

## Distribution (computed by `stats.py`)

| mode | rows | zh | en | mixed | voice | media | stage!=none | short |
|---|---|---|---|---|---|---|---|---|
| note | 90 | 40 | 32 | 18 | 19 | 21 | 23 | 8 |
| remind | 90 | 40 | 32 | 18 | 17 | 15 | 22 | 22 |
| recall | 90 | 40 | 32 | 18 | 20 | 18 | 22 | 11 |
| chat | 90 | 42 | 30 | 18 | 18 | 20 | 22 | 26 |
| task | 90 | 39 | 33 | 18 | 17 | 24 | 22 | 3 |
| reply | 90 | 40 | 32 | 18 | 19 | 12 | 90 | 64 |
| app | 90 | 39 | 33 | 18 | 17 | 13 | 24 | 47 |
| all | 630 | 280 | 224 | 126 | 127 | 123 | 225 | 181 |

- lang: zh 44.4%, en 35.6%, mixed 20.0%. via: typed 69.5%, voice 20.2%, share 7.8%, shortcut 2.5%. Media rows 19.5%, stage != none 35.7%.
- stage: none 405, note 59, answer 41, task_done 38, approval 26, agent_ask 25, chat 19, task_running 17.
- where (task rows): phone 46, computer 44. affirm (reply rows): yes 32, no 23, other 35.
- att kinds: image 59, screenshot 42, link 10, video 6, file 5, audio 1.
- Contrast groups: 103 groups (97 pairs, 3 triples, 3 of four or five rows; 216 rows) in which near-identical words get different labels through the stage (可以 chat vs reply), a prefix word (日记: / 提醒我), the verb (怎么写周报 vs 帮我写周报), the object (总结这段文字 vs 总结桌面上的PDF, phone vs computer), or the same image with different words (3 groups). Each member lists its partners as `contrast: gXXXX,...` in `note`.
- "short" counts inputs of at most 4 CJK characters/words (stats.py heuristic); 181 rows. Typo / casual rows are tagged `typo` / `casual` in `note` (18 rows).

## Known gaps

- One author; no inter-annotator agreement was measured. Boundary rows (marked in `note`) may be argued either way.
- `agents` and `last` are mostly random metadata: the label rarely depends on them in this set, so it does not test whether a model uses them.
- Few audio / file / video attachments (12 rows together); `via=shortcut` is thin (16 rows).
- Real OCR noise (wrong characters, line-break artefacts) is only lightly imitated.
