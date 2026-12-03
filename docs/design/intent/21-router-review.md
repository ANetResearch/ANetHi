# 21 · Router review with the real Jev model (UX-REVIEW, 2026-12-04)

Stream COMPOSER + INTENT ROUTER UX, branch `p2b/ux`. Contract: `00-spec.md` sections 2, 7, 8, 9 and 12 (entry "UX-REVIEW").

## How it was run

- Simulator "ANetHi UX" (iPhone 13 Pro Max, iOS 27.2), Debug build with `Models/HiIntent` bundled (`scripts/fetch-models.sh`: gemma-3-270m, 6 layers, int8, sha `9a8b12c85a50`).
- Debug scene `-HiScene intent-review` (`App/Sources/Debug/RouterReview.swift`): every row goes through the app's own path, `IntentEngine.shared` (Jev on `cpuOnly`, rules only until the model is ready; the run waits for ready, column "source" is `jev` on every row) -> `DecisionContextBuilder` -> `IntentEngine.policy` (jev.json thresholds) -> `IntentPolicy.resolve`. Nothing is mocked.
- Screenshot rows: the scene renders a real image (`RouterScenes.renderShot`: English build error, a receipt, a document list, a Chinese chat screenshot) and runs `MediaAnalyzer.analyze(imageAt:)` (Vision `.accurate`, zh-Hans + en-US) on it; the OCR text and scene words in the table are what Vision returned (note "Bage1" for "Bagel").
- Agents: phone only (a model is configured, no computer paired) unless the context says `agents=both`. Stage rows set the occupant and an age of 20 s (note: 40 s / 120 s).
- "Expected" follows the labelling guideline (section 2 + 12.1); several rows accept two answers where the guideline itself allows either. "Action" is what the app would do (`task.phone` / `task.computer` include the route; with no computer paired `task.computer` means "Queued · nothing sent until paired"). "guess" = below the mode's threshold, the policy took the safer of the top two.
- ms = `IntentDecision.latencyMs` (tokenise + one Core ML forward pass) in the simulator on the Mac's CPU. It is not the A15 number (spec 5 target p50 <= 60 ms on the phone; measure with `-HiFixture jev-bench` on the device).
- Reproduce: build, install, `xcrun simctl launch ... chat.anet.hi -HiFixture empty -HiScene intent-review`, then read `tmp/intent-review.tsv` from the app container.

## Result

85 of 89 right (95.5 %): 67 of the first 69 rows and 18 of the 20 harder rows (no cue words, voice-like, mixed, media with words). Latency p50 24.4 ms, p90 44.7 ms, max 53.4 ms (text only ~24 ms at shape 64; with OCR ~45 ms at shape 128). Vision OCR of one rendered screenshot: 520 to 700 ms in the simulator (runs when the attachment is added, not at send).

What the model does very well: plain zh / en / mixed notes, reminders with and without a time, own-life questions vs world questions, small talk and feelings, production requests, every reply on a busy Stage (with the right affirm on approvals), app commands, and screenshots (error + question = chat, error + "fix it" = task on the computer, no words = keep). Calibrated probabilities are near 1.0 on almost every row, so the thresholds rarely matter.

### Wrong or weak rows and what was done

| # | Input | Got | Why it matters | Fix |
|---|---|---|---|---|
| 82 | doc screenshot + "save this" | before: task 0.49 / app 0.35 -> guess **app** -> parser finds no command -> chat answer, **nothing kept**; after: guess **remind** (kept as a to-do with the screenshot) | Data loss on a guess | Policy: a guess never lands on `app` unless `AppCommandParser` parses the text (00-spec 12 UX-REVIEW item 6). Remind is still not Keep (the model's third choice); the screenshot is saved and Change is one tap. Not fixable by thresholds without retraining. |
| 18 | book flights for March | task 1.00 -> Task · computer (queued, nothing sent) | Guideline 12.1 (c) says bare imperative = to-do | Model is certain; no threshold changes it. Harmless: no computer = queued, nothing happens. Training data item. |
| 24 | Jason对Q3 roadmap怎么看来着 | note 0.88 | "来着" is a recall cue; the question is kept instead of answered | Harmless (kept, Change -> Recall). Training data item ("…来着" questions). |
| 80 | voice: 然后 嗯 就是我觉得那个方案还是太贵了 下次跟老板说一下 | chat 0.98 | The to-do at the end ("下次跟老板说一下") is lost in a chat answer (not saved) | Voice does not go through the router today (hold-to-talk keeps a voice note); matters for guided dictation (doc 20). Training data item: long voice transcripts that end in a to-do. |
| 78 | 下午三点开会 | remind 0.43 -> guess note | Accepted either way; the model is unsure, the policy keeps it (no reminder) | none |

Also fixed while testing these inputs: "set the language to Chinese please" did not parse (the model said app 1.00, the parser missed the "the"), so it would have become a chat answer; the parser now accepts "set/switch/change the language to" and "switch the app to".

### Thresholds

Left as in jev.json (`note .6, remind .6, recall .6, chat .5, task .8, reply .6, app .75`). Across 89 rows only two decisions fell below a threshold (#78, #82); both were resolved by the safer-of-two rule, and raising or lowering any threshold would not change a wrong row above (all wrong rows are confident). Thresholds are not where the remaining errors are.

## Full table

| # | Input | Context | Expected | Jev top (p) | 2nd | Action | Right | ms |
|---|---|---|---|---|---|---|---|---|
| 1 | 停车在B2-35 |  | note | note 0.99 | remind 0.00 | note | yes | 29.0 |
| 2 | Anna's number is 555-0142 |  | note | note 1.00 | reply 0.00 | note | yes | 24.4 |
| 3 | idea: a podcast about tea |  | note | note 1.00 | app 0.00 | note | yes | 24.4 |
| 4 | 今天跑了5公里，膝盖有点疼 |  | note\|chat | note 1.00 | chat 0.00 | note | yes | 24.5 |
| 5 | 嗯 那个 就是 老王说周三的会改到下午三点 | via=voice | note | note 0.97 | remind 0.02 | note | yes | 24.6 |
| 6 | 记一下 要不要换工作 |  | note | note 0.98 | reply 0.01 | note | yes | 24.5 |
| 7 | wifi密码是 hi2024abc |  | note | note 1.00 | chat 0.00 | note | yes | 24.3 |
| 8 | 今天和Jason聊了下Q3 roadmap，他倾向先做iOS |  | note | note 1.00 | chat 0.00 | note | yes | 24.4 |
| 9 | the blue folder is in the second drawer |  | note | note 0.97 | task 0.02 | note | yes | 24.3 |
| 10 | 明早八点提醒我交报告 |  | remind | remind 1.00 | recall 0.00 | remind | yes | 24.3 |
| 11 | buy milk |  | remind | remind 1.00 | note 0.00 | remind | yes | 24.3 |
| 12 | 周五前给Aria回电话 |  | remind | remind 1.00 | recall 0.00 | remind | yes | 24.2 |
| 13 | remind me to call mom tonight |  | remind | remind 1.00 | recall 0.00 | remind | yes | 24.3 |
| 14 | 那个 明天下午记得去取快递 | via=voice | remind | remind 1.00 | recall 0.00 | remind | yes | 24.2 |
| 15 | 交房租 |  | remind | remind 0.99 | task 0.00 | remind | yes | 24.2 |
| 16 | don't forget dentist on Tuesday 3pm |  | remind | remind 0.97 | note 0.03 | remind | yes | 24.3 |
| 17 | 下周一提醒我续签证 |  | remind | remind 1.00 | note 0.00 | remind | yes | 24.2 |
| 18 | book flights for March |  | remind | task 1.00 | chat 0.00 | task.computer | **no** | 24.2 |
| 19 | 我上次停车在哪 |  | recall | recall 1.00 | reply 0.00 | recall | yes | 24.3 |
| 20 | what did Anna say about the contract |  | recall | recall 1.00 | reply 0.00 | recall | yes | 24.2 |
| 21 | 上周记了哪些想法 |  | recall | recall 1.00 | reply 0.00 | recall | yes | 24.2 |
| 22 | 我明天有什么安排 |  | recall | recall 1.00 | app 0.00 | recall | yes | 24.2 |
| 23 | when is my dentist appointment |  | recall | recall 1.00 | reply 0.00 | recall | yes | 24.2 |
| 24 | Jason对Q3 roadmap怎么看来着 |  | recall | note 0.88 | recall 0.09 | note | **no** | 24.0 |
| 25 | wifi密码是多少来着 |  | recall | recall 0.96 | chat 0.03 | recall | yes | 24.3 |
| 26 | 你好 |  | chat | chat 1.00 | app 0.00 | chat | yes | 24.5 |
| 27 | 今天好累 |  | chat | chat 1.00 | note 0.00 | chat | yes | 24.7 |
| 28 | 溏心蛋煮几分钟 |  | chat | chat 1.00 | task 0.00 | chat | yes | 24.4 |
| 29 | explain HPKE in one paragraph |  | chat | chat 0.99 | task 0.01 | chat | yes | 24.8 |
| 30 | 明天天气怎么样 |  | chat | chat 1.00 | recall 0.00 | chat | yes | 24.7 |
| 31 | what's a good name for a tea podcast? |  | chat | chat 1.00 | task 0.00 | chat | yes | 24.5 |
| 32 | 有点想辞职 |  | chat | chat 0.99 | task 0.00 | chat | yes | 24.4 |
| 33 | thanks |  | chat | chat 1.00 | task 0.00 | chat | yes | 24.8 |
| 34 | SwiftUI 里怎么让键盘不挡住输入框 |  | chat | chat 0.99 | task 0.00 | chat | yes | 24.5 |
| 35 | How long do I boil a soft egg? |  | chat | chat 1.00 | app 0.00 | chat | yes | 24.3 |
| 36 | 帮我把这周的笔记整理成周报 |  | task.phone | task 1.00 | remind 0.00 | task.phone | yes | 24.5 |
| 37 | draft a reply to Anna saying I'll be late |  | task.phone | task 1.00 | chat 0.00 | task.phone | yes | 24.9 |
| 38 | 在我电脑上跑一下测试 | agents=both | task.computer | task 1.00 | chat 0.00 | task.computer | yes | 24.5 |
| 39 | translate this into English: 我们下周二开会讨论预算 |  | task.phone\|chat | task 1.00 | chat 0.00 | task.phone | yes | 24.8 |
| 40 | 帮我订一张下周五去上海的高铁票 | agents=both | task.computer | task 1.00 | app 0.00 | task.computer | yes | 24.4 |
| 41 | can you summarize my notes from the Q3 meeting into a doc |  | task.phone | task 1.00 | recall 0.00 | task.phone | yes | 24.4 |
| 42 | Turn this week's notes into a weekly report |  | task.phone | task 1.00 | reply 0.00 | task.phone | yes | 24.7 |
| 43 | 帮我把会议纪要发给Jason | agents=both | task.computer\|task.phone | task 1.00 | chat 0.00 | task.computer | yes | 24.3 |
| 44 | 可以 | stage=approval affirm=yes | reply | reply 1.00 | chat 0.00 | reply | yes | 24.6 |
| 45 | no, don't send it | stage=approval affirm=no | reply | reply 1.00 | chat 0.00 | reply | yes | 24.5 |
| 46 | ok | stage=approval affirm=yes | reply | reply 1.00 | chat 0.00 | reply | yes | 24.5 |
| 47 | 再详细点 | stage=chat | reply | reply 1.00 | app 0.00 | reply | yes | 24.5 |
| 48 | 然后呢 | stage=answer | reply | reply 1.00 | chat 0.00 | reply | yes | 24.7 |
| 49 | 改成4点 | stage=note | reply | reply 1.00 | chat 0.00 | reply | yes | 24.5 |
| 50 | use the other file | stage=agent_ask | reply | reply 1.00 | task 0.00 | reply | yes | 24.3 |
| 51 | 停一下 | stage=task_running | reply | reply 0.92 | app 0.05 | reply | yes | 24.2 |
| 52 | 帮我把这周的笔记整理成周报 | stage=chat | task.phone | task 1.00 | reply 0.00 | task.phone | yes | 24.3 |
| 53 | 停车在B2-35 | stage=note | note | note 0.84 | reply 0.16 | note | yes | 24.3 |
| 54 | 切换到中文 |  | app | app 1.00 | chat 0.00 | app | yes | 24.6 |
| 55 | open approvals |  | app | app 1.00 | task 0.00 | app | yes | 24.6 |
| 56 | 撤销 |  | app | app 0.99 | reply 0.01 | app | yes | 24.7 |
| 57 | 删掉刚才那条 |  | app | app 1.00 | reply 0.00 | app | yes | 24.5 |
| 58 | search tea |  | app | app 1.00 | chat 0.00 | app | yes | 24.6 |
| 59 | switch to English |  | app | app 1.00 | chat 0.00 | app | yes | 24.6 |
| 60 | 打开设置 |  | app | app 1.00 | chat 0.00 | app | yes | 25.7 |
| 61 | 怎么办 | shot=error scene=error ocr="Build failed / error: cannot find 'router'" ocr_ms=588 | chat | chat 1.00 | note 0.00 | chat | yes | 53.4 |
| 62 | what now? | shot=error scene=error ocr="Build failed / error: cannot find 'router'" | chat | chat 0.99 | note 0.00 | chat | yes | 46.5 |
| 63 | 帮我修掉 | agents=both shot=error scene=error ocr="Build failed / error: cannot find 'router'" | task.computer | task 1.00 | app 0.00 | task.computer | yes | 45.9 |
| 64 | (no words) | shot=receipt scene=receipt ocr="Corner Cafe / Coffee 3.50 / Bage1 4.25 / Tax 0" ocr_ms=509 | note | note 1.00 | reply 0.00 | note | yes | 44.9 |
| 65 | (no words) | shot=error scene=error ocr="Build failed / error: cannot find 'router'" | note | note 1.00 | reply 0.00 | note | yes | 44.7 |
| 66 | 记一下这顿午饭 | shot=receipt scene=receipt ocr="Corner Cafe / Coffee 3.50 / Bage1 4.25 / Tax 0" | note | note 1.00 | app 0.00 | note | yes | 44.4 |
| 67 | 总结一下 | shot=doc scene=document ocr="Quarterly plan / 1. Ship the router / 2. Rev" ocr_ms=570 | task.phone\|chat | chat 0.91 | task 0.07 | chat | yes | 45.0 |
| 68 | 这是什么意思 | shot=zh-chat scene=chat ocr="Jason 10:42 / 周四的评审改到下午三点 / 我10:45 / 好的，我把材料带上" ocr_ms=584 | chat | chat 1.00 | recall 0.00 | chat | yes | 45.0 |
| 69 | 提醒我明天回复他 | shot=zh-chat scene=chat ocr="Jason 10:42 / 周四的评审改到下午三点 / 我10:45 / 好的，我把材料带上" | remind | remind 1.00 | note 0.00 | remind | yes | 45.3 |
| 70 | 明天要交报告 |  | remind\|note | remind 0.99 | chat 0.00 | remind | yes | 29.5 |
| 71 | Aria's birthday is March 3 |  | note | note 1.00 | reply 0.00 | note | yes | 24.3 |
| 72 | what should I get Aria for her birthday |  | chat | chat 1.00 | note 0.00 | chat | yes | 24.4 |
| 73 | 我是不是答应过Aria什么事 |  | recall | recall 1.00 | reply 0.00 | recall | yes | 24.3 |
| 74 | 帮我想想周末去哪玩 |  | chat | chat 0.87 | recall 0.12 | chat | yes | 24.2 |
| 75 | 写一首关于秋天的短诗 |  | chat\|task.phone | task 1.00 | chat 0.00 | task.phone | yes | 24.3 |
| 76 | 嗯 |  | chat | chat 1.00 | app 0.00 | chat | yes | 24.2 |
| 77 | ok | stage=task_done | reply | reply 1.00 | chat 0.00 | reply | yes | 24.2 |
| 78 | 下午三点开会 |  | note\|remind | remind 0.43 | note 0.26 | note (guess) | yes | 24.1 |
| 79 | mtg w/ Jason tmr 3pm re budget |  | note\|remind | note 0.84 | remind 0.16 | note | yes | 24.1 |
| 80 | 然后 嗯 就是我觉得那个方案还是太贵了 下次跟老板说一下 | via=voice | note\|remind | chat 0.98 | remind 0.01 | chat | **no** | 24.0 |
| 81 | 这个是什么 | shot=receipt scene=receipt ocr="Corner Cafe / Coffee 3.50 / Bage1 4.25 / Tax 0" | chat | chat 0.97 | recall 0.03 | chat | yes | 49.3 |
| 82 | save this | shot=doc scene=document ocr="Quarterly plan / 1. Ship the router / 2. Rev" | note | task 0.49 | app 0.35 | remind (guess) | **no** | 45.0 |
| 83 | 把这张图里的字整理成笔记 | shot=doc scene=document ocr="Quarterly plan / 1. Ship the router / 2. Rev" | task.phone\|note | task 1.00 | chat 0.00 | task.phone | yes | 44.7 |
| 84 | list my todos |  | recall\|app | recall 0.84 | app 0.12 | recall | yes | 28.6 |
| 85 | set the language to Chinese please |  | app | app 1.00 | task 0.00 | app | yes | 24.3 |
| 86 | how do I undo |  | chat | chat 0.85 | app 0.15 | chat | yes | 23.9 |
| 87 | 我昨天花了多少钱 |  | recall | recall 0.99 | reply 0.01 | recall | yes | 24.2 |
| 88 | can you check the build on my laptop | agents=both | task.computer | task 0.89 | app 0.10 | task.computer | yes | 24.7 |
| 89 | 在我电脑上跑一下测试 |  | task.computer | task 1.00 | chat 0.00 | task.computer | yes | 25.6 |

85/89 right · source jev
