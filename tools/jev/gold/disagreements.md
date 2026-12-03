# Gold review: blind second annotation

Process: `make_blind.py` wrote `blind.jsonl` (id + ctx only). The reviewer (a second AI session, no access to labels, no LLM API) labelled all 630 rows into `review.jsonl` from spec sections 2-4 alone, and committed it before opening `gold.jsonl`. `reviewed.py` applies the decisions below and writes `gold.reviewed.jsonl`. Same caveat as the original: both annotators are AI sessions, so this measures guideline clarity, not human agreement.

## Agreement

- mode: 614/630 agree = **0.9746**, Cohen's kappa = **0.9704**
- where (task rows both labelled task, 86): 85/86 = 0.988, kappa 0.977
- affirm (reply rows both labelled reply, 89): 88/89 = 0.989, kappa 0.983

| mode | gold rows | reviewer agrees | agreement (recall of gold label) | reviewer rows with this mode | precision vs gold |
|---|---|---|---|---|---|
| note | 90 | 84 | 0.933 | 87 | 0.966 |
| remind | 90 | 88 | 0.978 | 93 | 0.946 |
| recall | 90 | 88 | 0.978 | 88 | 1.000 |
| chat | 90 | 89 | 0.989 | 94 | 0.947 |
| task | 90 | 86 | 0.956 | 87 | 0.989 |
| reply | 90 | 89 | 0.989 | 89 | 1.000 |
| app | 90 | 90 | 1.000 | 92 | 0.978 |
| all | 630 | 614 | 0.975 | 630 | 0.975 |

Mode confusions (gold -> reviewer): note->remind x4, task->chat x3, note->chat x2, recall->app x2, remind->task x1, reply->note x1, remind->note x1, chat->note x1, task->remind x1

## Decisions

18 disagreements (16 on mode, 2 on where/affirm): keep 5, take reviewer 1, drop 12. Final set: 618 rows.

| id | text | ctx | original | review | decision | reason |
|---|---|---|---|---|---|---|
| g0059 | trying to figure out if I should go freelance | none | note | chat | drop | Unprefixed self-deliberation (note: thought vs chat: feelings/advice); guideline does not decide. See 12.1 (a). |
| g0075 | meeting with Aria on Friday | none | note | remind | drop | Calendar event stated with no user action and no reminder cue: note (fact) or remind (to-do) both defensible. See 12.1 (b). |
| g0089 | book flights for March | task_done/now | remind | task/computer | drop | 'book' is a task verb but a bare imperative with no 'help me' is a to-self to-do (buy milk). Guideline lists both. See 12.1 (c). |
| g0106 | this is the error | answer/hour +screenshot ocr=Traceback (most recent call  via=share | reply/other | note | keep | Stage is an answer (1 h old): 'this is the error' with the screenshot clarifies the question just answered, so reply (guideline: reply = follow-up to Hi's last answer). Reviewer missed the stage. |
| g0119 | translate this into Chinese: see you at 3 | none | task/phone | chat | keep | Imperative production verb to the assistant (translate) -> task by the section 2 rule; policy falls back to chat below the task threshold. See 12.1 (e). |
| g0123 | 把这几张票据汇总成一张表 | answer/hour +image*3 ocr=滴滴 48.60 / 海底捞 336.00 / 地铁 6 via=share | task/phone | task/phone | take | where: summarising/sorting text into a table is phone by the section 3 definition; no file or spreadsheet app is requested (OCR text is already on the phone). |
| g0136 | my todos | none | recall | app | drop | Bare noun phrase 'my todos': open the page (app) or list them (recall); no question, no 'open'. See 12.1 (d). |
| g0137 | 我的待办 | none | recall | app | drop | Same as g0136. |
| g0152 | tomorrow | task_done/now +screenshot ocr=Your package will arrive tom | remind | note | drop | Single word 'tomorrow' plus a delivery screenshot: gold flags it hard; note and remind both fit. See 12.1 (b). |
| g0157 | 把这段翻译成English: 我们两周后发布beta | none | task/phone | chat | keep | Same as g0119. |
| g0339 | 有点想辞职 | none | chat | note | drop | Bare feeling without a cue word: guideline says feelings are chat, thoughts are note. See 12.1 (a). |
| g0346 | translate this paragraph into Chinese: we will ship the beta in two weeks | none | task/phone | chat | keep | Same as g0119. |
| g0363 | thinking about whether to take the job at the startup | none | note | chat | drop | Same pattern as g0059; contrast partner g0614 is an explicit question so that one stays chat. |
| g0424 | 房租每月1号交 | none | note | remind | drop | Standing rule 'rent on the 1st' with no imperative verb: fact vs recurring to-do. See 12.1 (b). |
| g0503 | Friday和Aria开会 | none | note | remind | drop | Same as g0075. |
| g0505 | 周五和Aria开会 | none | note | remind | drop | Same as g0075. |
| g0561 | call Dana's number and leave the message about Friday | none | task/computer | remind | drop | Gold already flags it hard: 'call X and leave a message' is a to-self call or a request for the computer to call. See 12.1 (c). |
| g0565 | haha nice | chat/min | reply/yes | reply/other | keep | affirm: 'haha nice' is a positive acknowledgement -> yes (README: yes = positive acknowledgement). Reviewer read it as laughter only. |

## Final set (`gold.reviewed.jsonl`)

note 84, remind 88, recall 88, chat 89, task 89, reply 90, app 90, total 618.

Agreement is high (kappa about 0.97) but this is the expected ceiling for two AI annotators sharing one guideline; the disagreements cluster in four places, listed in spec section 12.1. Drops are deliberate: a test row two careful annotators read differently should not decide a model's score.
