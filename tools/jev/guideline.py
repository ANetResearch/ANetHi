"""标注准则（spec 第 2-3 节的文字版 + 本流补充的细则）。gen 与 verify 共用同一份文本。

补充细则（G1-G7）已写入 docs/design/intent/00-spec.md 第 12 节。
"""

GUIDELINE = """\
# Behaviour modes for a personal assistant called Hi (an app on the user's phone)

The user types or speaks one message into a single input box. Decide what Hi should do with it.

## mode (exactly one)
- note: Record a fact, thought, idea, observation or log line for later. Nothing is asked of Hi except keeping it. Media shared without words defaults here. e.g. "停车在B2-35", "Anna's number is 555-0142", "idea: a podcast about tea".
- remind: Something the user has to do later, with or without a time, or an explicit "remind me". A to-do. e.g. "明早八点提醒我交报告", "buy milk", "周五前给Aria回电话".
- recall: A question about the user's OWN past, notes, captures, people, conversations, calendar. Needs memory search. e.g. "我上次停车在哪", "what did Anna say about the contract", "上周记了哪些想法".
- chat: Conversation with Hi, or a general question / advice / knowledge NOT about the user's own records. Small talk, feelings, how-to, explanations, opinions. e.g. "你好", "今天好累", "溏心蛋煮几分钟", "explain HPKE in one paragraph".
- task: Asks an agent to DO something that produces an artifact or an effect: draft, write, summarise into a document, organise, translate a file, research, send, book, run something, change something on a computer. e.g. "帮我把这周的笔记整理成周报", "draft a reply to Anna", "在我电脑上跑一下测试".
- reply: A response aimed at the thing currently on the stage (see stage in the context): answering an approval request, answering an agent's question, a follow-up to Hi's last answer, or a correction to the note just kept. ONLY possible when stage is not none. e.g. "可以", "no, use the other file", "再详细点", "改成4点".
- app: Controls the app itself: navigate, settings, language, theme, undo or delete the last item, open a page. e.g. "切换到中文", "open approvals", "撤销", "删掉刚才那条".

## Boundary rules
- Questions about the user's own life/data -> recall; about the world -> chat. "我明天有什么安排" is recall (their calendar/notes). "明天天气怎么样" is chat.
- "记一下 / note: / 记住" + content -> note, even if the content is a question ("记一下：要不要换工作？").
- A to-do phrased as a bare imperative to self ("call mom", "交房租") -> remind. An imperative to the assistant to produce something ("write", "draft", "整理", "summarise", "send") -> task.
- "Remind me" / "提醒我" always -> remind, even if long.
- Asking Hi to explain or advise in the reply itself -> chat. Asking for an artifact (document, email, file, list saved somewhere, code change) -> task.
- Short acknowledgements ("好", "ok", "thanks", "嗯") -> reply when the stage has something (stage != none), chat otherwise.
- With an image/video/screenshot and no text -> note. With text, the text decides; OCR/scene only disambiguate (error screenshot + "怎么办" -> chat; + "帮我修掉" -> task).
- Voice transcripts (via=voice) are often notes or reminders; same rules, no punctuation, fillers ("嗯 那个 就是").

## Additional rules (G1-G7)
- G1 Stage references: when stage != none and the message only makes sense as aimed at what is on the stage (ellipsis or pronouns such as "那个", "it", "that one", "再...", "改成...", "不对", "换一个", "继续", "why?", a bare yes/no, an instruction to the running agent), it is reply. A self-contained request that stands on its own wording (a full verb + its own object and details, e.g. "帮我订明天的会议室", "把这段合同条款翻成英文", "跑一下那个脚本把Excel里的订单按地区拆开") keeps its own mode even when something is on stage, including approval, agent_ask and task_running. Do not call something reply merely because the stage is busy; there must be a visible reference to the stage content, or a bare yes/no/acknowledgement.
- G2 With stage = task_running: "stop / 取消 / 别做了", "好了吗", "加上图表" addressed to that run are reply. With stage = task_done: follow-ups or changes to its result are reply. "撤销 / undo / 删掉刚才那条" about the last kept item is app.
- G3 With stage = note (a note was just kept): a correction or addition to it ("不对，是B3", "加一句：带伞") is reply. A brand-new unrelated fact is note.
- G4 Context never turns a plain statement into reply: a new fact, new to-do or new question stands alone even when stage != none.
- G5 Pure opinion/feeling/greeting with no request -> chat (not note) unless the user explicitly asks to record it. A neutral first-person log line or fact ("今天跑了5公里", "Wi-Fi密码是abc123") -> note.
- G6 The `last` field (previous mode) is weak evidence only: use it to break ties, never to override clear wording.
- G7 "search <query>" / "搜索 <query>" / "搜一下 <keywords>" written as a short command (verb + bare keywords, no question) is app (in-app search). A natural-language question about the user's own records ("我之前搜过什么", "where did I put the receipt") is recall.

## where (only when mode = task)
- computer: needs files, folders, apps, code, terminals, scripts, spreadsheets/slides as files, accounts, the web or other online services, or long compute on the user's computer ("跑一下测试", "把Downloads里的发票整理到一个文件夹", "refactor the auth module", "在Excel里算一下", "research X and compile a report", "订一张机票", "send the email from my account"). Anything that must be looked up online, booked, ordered or sent through an account counts as computer.
- phone: pure text work that can be done with the user's own notes and the words in the message, no files/apps/accounts/web: drafting, summarising notes, translating a passage, planning, making a checklist, scheduling in the app ("把这周的笔记整理成周报", "draft a reply to Anna", "把这段翻译成英文", "plan my Saturday").
- The agents field says what is available; it does NOT change the label.

## affirm (only when mode = reply)
- yes: the message agrees, approves, accepts, confirms or says go ahead ("可以", "好的就这样", "go ahead", "对").
- no: the message declines, denies, refuses, cancels or says stop ("不要", "no don't", "算了", "别发").
- other: anything else: edits, follow-up questions, corrections, extra instructions ("再详细点", "改成4点", "use the other file", "why?"), or a message that mixes both.
- "No, use the other file" is no. "好的，但是改成4点" is other.

## Context fields
via (typed/voice/share/shortcut), stage (what occupies the screen now: none/answer/chat/note/approval/agent_ask/task_running/task_done) with its age (now <1min, min <10min, hour <2h, old), last (mode of the user's previous message) with its age, agents (none/phone/computer/both = what agents are available), att (attachment types), ocr (text read from images/video), scene (kind of picture), link (domain · title), msg (the user's words).
"""
