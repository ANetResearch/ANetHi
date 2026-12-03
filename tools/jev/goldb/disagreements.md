# GOLD-B disagreements and review

Second independent hand-authored gold set for the Jev intent model (spec `docs/design/intent/00-spec.md` sections 2-4, 12.1). 420 rows authored by hand (no LLM API, no generated data read), then a second labelling pass over `blind.jsonl` (id + ctx only), then adjudication.

## Honest limits of the second pass

The blind pass was done by the same model that authored the rows, in the same session. It saw only `blind.jsonl` (ids reshuffled, labels, language tag and notes withheld) and its labels were committed (`blind_labels.txt`) before any comparison, but the author's labels were still in its context. **The agreement below is therefore an upper bound and says little about label quality**; a real second annotator would disagree more. This is why the agreement is 100% on mode where the phase-1 gold review (two annotators who were not the author) found 97.5%. What the pass did add: a re-read of every row against the guideline, which turned up the four ambiguous rows dropped below and one wrong `where` label.

## Agreement (author vs blind pass, before adjudication)

| head | rows compared | agreement | Cohen's kappa |
|---|---|---|---|
| mode | 420 | 100.00% | 1.0000 |
| where | 60 | 98.33% | 0.9650 |
| affirm | 60 | 100.00% | 1.0000 |

`where` is compared on rows both passes called `task` (60); `affirm` on rows both called `reply` (60).

Mode disagreements: 0. where/affirm disagreements: 1.

## Disagreements and adjudication

No mode disagreements.

- b0372 where: author `phone` vs blind `computer` : '帮我回她 说收到了'. Adjudication: blind said computer, author said phone. 'Reply to her' inside a messaging thread is a send from an account: 12.1/section 3 where=computer (sending, accounts). Author label overruled.

## Rows dropped as genuinely ambiguous

- b0039 (`task`) '帮我给Anna回一封关于合同的邮件' stage=none. 'reply to Anna with an email about the contract': draft (phone) or send (computer) is not decidable from the words; not a mode problem but the where label is arbitrary.
- b0068 (`task`) 'go ahead and send the draft to Dana' stage=task_done. task_done + 'go ahead and send the draft to Dana': 12.1(c) says 'go ahead and' addresses the assistant (task, computer) but G2 says follow-ups to a finished task's result are reply. Both readings are defensible.
- b0158 (`chat`) '这周是不是排得太满了' stage=none. calendar screenshot + 'is this week too packed?': opinion about the user's own schedule is chat (opinion) and recall ('what's my schedule' is recall); section 2 does not decide.
- b0186 (`task`) '把上面这些整理成表格' stage=answer. answer + 'put the above into a table': G1 wants a visible reference to the stage content for reply and a self-contained verb+object for task; 'the above' is both. Same text is task or reply depending on taste.

## Agreed by both passes but arguable (kept)

- b0170 '嗯': bare 嗯 on an answer: both passes said reply/yes; 12.1(f) lists neutral reactions as other, so affirm could be other.
- b0233 '嗯嗯': 嗯嗯 on a chat answer: same affirm question as b0170.
- b0245 '撤回': 撤回 with an answer on the stage: both passes said app (undo); a user could mean 'cancel the answer stream', which 8.4 treats the same way, so the label is harmless but not unique.
- b0336 '这个热量高吗': image + 'is this high in calories?' with an answer on the stage: read as chat about the image; 'this' could also point at Hi's last answer (reply).

## Mode confusion in the second pass (rows: author, columns: blind)

| author \ blind | note | remind | recall | chat | task | reply | app |
|---|---|---|---|---|---|---|---|
| note | 66 | 0 | 0 | 0 | 0 | 0 | 0 |
| remind | 0 | 58 | 0 | 0 | 0 | 0 | 0 |
| recall | 0 | 0 | 58 | 0 | 0 | 0 | 0 |
| chat | 0 | 0 | 0 | 60 | 0 | 0 | 0 |
| task | 0 | 0 | 0 | 0 | 60 | 0 | 0 |
| reply | 0 | 0 | 0 | 0 | 0 | 60 | 0 |
| app | 0 | 0 | 0 | 0 | 0 | 0 | 58 |

## goldb.reviewed.jsonl (416 rows)

modes: note 66, remind 58, recall 58, chat 59, task 57, reply 60, app 58

lang: zh 45.2%, en 35.8%, mixed 19.0%

voice 21.2%, media 20.0%, stage != none 35.3%

task where: computer 36, phone 21; reply affirm: yes 15, no 12, other 33

Contrast groups (rows tagged `P:key` in `note`: same words or same attachment with a different mode) and very short inputs are counted by `validate.py`.

## How the set was built

- Rows are written by hand in `src/rows_*.py` (`R(mode, text, ...)`); `build_goldb.py` only fills the context fields the author left open (agents, last, ages) from a seeded prior, orders `att`, tags the language and assigns shuffled ids.
- A third of the rows have a busy stage; replies need a visible reference to the stage content (G1), and self-contained requests while the stage is busy keep their own mode.
- Media rows come in groups with the same attachment and different words (note / chat / task / recall / remind) so the text, not the picture, has to decide.
- Guideline points deliberately exercised: 12.1(a) cue-less feelings are chat and `记一下：` + doubt is note; (b) events without an action verb are note; (c) bare imperatives are remind and `帮我 / can you` makes them task; (d) bare page names are app and questions about contents are recall; (e) production verbs on inline text are task/phone and 'what does this mean' is chat; (f) short reactions are reply only with a stage.

