# 00 · On-device intent decision (Jev) + keyboard + agent visibility

Status: contract for the 2026-12-03 work. Owner request (verbatim summary): plain conversation currently goes straight into memory; add a fast, **offline** decision step that chooses between keeping, conversing, starting a task and the other behaviour modes, using a very small model in the app built the Jev way (references: github.com/sabeel111/OpenSourceJev, github.com/nishtahir/build-your-own-jev, cloned read-only at /data/projs/anet-ref/). Images and video get an offline zh/en OCR pass whose text joins the user's current context before the decision. Then do the action. Also: fix keyboard behaviour once a conversation starts (tap-outside to dismiss, the attach button/menu hidden by the keyboard), and make the local agent and ANet visible and usable.

Everything in this file is a contract between work packages (WP). If a WP needs to change a contract, it writes the change into section 12 of this file in its own commit, with the reason.

## 1. What Jev is, and what we take from it

Jev ("System One" decision model) turns a small causal LM into a typed classifier:

1. Serialize the state into a prompt that ends where the answer token would go.
2. One forward pass; read the **next-token logits only at the candidate tokens** (one token per option). Output is always one of the options: no generation, no JSON, no parse errors.
3. Train **only the LM head** on a frozen backbone (build-your-own-jev `finetune-lm-head.py`): the head rows of the candidate tokens become a linear probe on the last hidden state, initialised from the pretrained rows.
4. Fit one scalar **temperature** per decision on a held-out split with LBFGS on log T (`calibrate-lm-head.py`), so probabilities mean what they say (ECE reported before and after).
5. Decision primitives (OpenSourceJev): `Choice` (categorical), `Noul` (calibrated boolean), `Score`. We use Choice heads only.

What we change for a phone:

- **Several heads read one forward pass.** One prompt, one last hidden state, three small heads (section 3). Each head is still initialised from the LM-head rows of its candidate tokens and temperature-calibrated on its own.
- **Small backbone, cut and pruned.** Backbone, layer cut (early exit with the final norm applied) and vocabulary pruning are chosen by a measured bake-off (section 6), not guessed. The exported model carries only the backbone layers used and the head rows, never the full vocabulary head.
- **Jev+ variant allowed** (LoRA on the backbone plus head) only if the bake-off shows a clear gain over the pure Jev head at the same size; the report must show both.

## 2. Behaviour modes (the `mode` head)

Seven modes. Labels are lowercase ASCII and are the exact strings used in data, JSON and Swift.

| mode | Meaning (label guideline) | Typical zh / en | Action in the app |
|---|---|---|---|
| `note` | Record a fact, thought, idea, observation or log line for later. Nothing is asked of Hi except keeping it. Media shared without words defaults here. | 停车在B2-35 / Anna's number is 555-0142 / idea: a podcast about tea | Save to memory (existing Keep path). |
| `remind` | Something the user has to do later, with or without a time, or an explicit "remind me". A to-do. | 明早八点提醒我交报告 / buy milk / 周五前给Aria回电话 | Save as a to-do note; if a time is parsed, schedule a local notification. |
| `recall` | A question about the user's **own** past, notes, captures, people, conversations. Needs memory search. | 我上次停车在哪 / what did Anna say about the contract / 上周记了哪些想法 | Existing Ask (memory retrieval + citations). |
| `chat` | Conversation with Hi, or a general question / advice / knowledge not about the user's own records. Small talk, feelings, how-to, explanations, opinions. | 你好 / 今天好累 / 溏心蛋煮几分钟 / explain HPKE in one paragraph | Conversational answer, **not saved to memory**. A quiet Keep is offered after the answer. |
| `task` | Asks an agent to **do** something that produces an artifact or an effect: draft, write, summarise into a document, organise, translate a file, research, send, book, run something, change something on a computer. | 帮我把这周的笔记整理成周报 / draft a reply to Anna / 在我电脑上跑一下测试 | Start an agent run: on the phone (local pi kernel) or on the paired computer over ANet (`where` head). |
| `reply` | A response aimed at the thing currently on the stage: answering an approval request, answering an agent's question, a follow-up to Hi's last answer, or a correction to the note just kept. Only possible when `stage` is not `none`. | 可以 / no, use the other file / 再详细点 / 改成4点 | Routed to the stage occupant (section 8.3). |
| `app` | Controls the app itself: navigate, settings, language, theme, undo or delete the last item, open a page. | 切换到中文 / open approvals / 撤销 / 删掉刚才那条 | Deterministic command parser; no match -> `chat` with a hint. |

Boundary rules for labelling (the generator, the gold set and reviewers all use these):

- Questions about the user's own life/data -> `recall`; about the world -> `chat`. "我明天有什么安排" is `recall` (their calendar/notes). "明天天气怎么样" is `chat`.
- "记一下 / note: / 记住" + content -> `note`, even if the content is a question ("记一下：要不要换工作？").
- A to-do phrased as a bare imperative to self ("call mom", "交房租") -> `remind`. An imperative to the assistant to produce something ("write", "draft", "整理", "summarise", "send") -> `task`.
- "Remind me" always -> `remind`, even if long.
- Asking Hi to explain or advise in the reply itself -> `chat`. Asking for an artifact (document, email, file, list saved somewhere, code change) -> `task`.
- Short acknowledgements ("好", "ok", "thanks", "嗯") -> `reply` when the stage has something, `chat` otherwise.
- With an image/video/screenshot and no text -> `note` (the training label; it stays). In the app (round 6, §7.1) a photo or screenshot without words is never routed at all: Hi asks what to do, and only an explicit Keep keeps it. Video, audio, files and links without words are still kept. With text, the text decides; OCR/scene only disambiguate (error screenshot + "怎么办" -> `chat`; + "帮我修掉" -> `task`).
- Voice transcripts (via=voice) are often notes or reminders; same rules, no punctuation, fillers ("嗯 那个 就是").

## 3. Secondary heads

| head | labels | Trained on | Used when |
|---|---|---|---|
| `where` | `phone`, `computer` | `task` examples only (masked otherwise) | mode = task. `computer` = needs files, apps, code, terminals, accounts or long compute on the user's computer; `phone` = can be done with the user's notes, text, web-free drafting, summarising, translating, scheduling. |
| `affirm` | `yes`, `no`, `other` | `reply` examples only (masked otherwise) | mode = reply and the stage is an approval or a yes/no agent question. Used **only to pre-select**; natural language never approves on its own (section 8.3). |

## 4. Inputs: `DecisionContext`

One JSON object, identical in Python (training) and Swift (runtime). Field order below is the serialization order.

| key | type | values | Notes |
|---|---|---|---|
| `via` | string | `typed`, `voice`, `share`, `shortcut` | How the text arrived. |
| `stage` | string | `none`, `answer`, `chat`, `note`, `approval`, `agent_ask`, `task_running`, `task_done` | What occupies the Stage when the user sends. `note` = a note kept in the last few minutes still shown; `agent_ask` = an agent asked the user a question. |
| `stage_age` | string | `now` (< 60 s), `min` (< 10 min), `hour` (< 2 h), `old` | Ignored (`old`) when stage = none. |
| `last` | string | `none` or one of the 7 modes | Mode of the user's previous send. |
| `last_age` | string | same buckets | |
| `agents` | string | `none`, `phone`, `computer`, `both` | `phone` = local agent can run; `computer` = an ANet computer is paired. |
| `att` | [string] | items `image`, `screenshot`, `video`, `link`, `file`, `audio`, each optionally `*N` for N > 1 | Sorted in this order. |
| `ocr` | string | | OCR text of images / video keyframes, whitespace collapsed, first 160 Unicode scalars. |
| `scene` | [string] | up to 3 of `document`, `receipt`, `chat`, `code`, `error`, `person`, `food`, `place`, `product`, `other` | From Vision classification + OCR heuristics (section 7). |
| `link` | string | `domain · title`, first 80 scalars | |
| `text` | string | | The user's words (IME committed). |

### 4.1 Serialization (`body`)

Exactly these lines, `\n`-separated, no trailing newline. Lengths are in **Unicode scalars** (Swift `unicodeScalars.count`, Python `len(str)`).

```
via=<via> stage=<stage>/<stage_age> last=<last>/<last_age> agents=<agents>
att=<a1>,<a2> ocr="<ocr>" scene=<s1>,<s2>
link=<link>
msg=<text>
```

- Line 2 is omitted when `att`, `ocr` and `scene` are all empty; inside line 2 each of the three parts is omitted when empty (single spaces between the parts that remain).
- Line 3 is omitted when `link` is empty.
- When stage = `none` write `stage=none` (no age); when last = `none` write `last=none`.
- Text normalisation for `text`, `ocr`, `link`: Unicode NFC; `\r\n`, `\r`, `\n` -> ` / `; tabs -> space; runs of spaces collapse to one; trim. In `ocr`, `"` -> `'`.
- `text` longer than 240 scalars -> first 180 + `…` + last 59.
- The model-specific wrapper (`prefix` + body + `suffix`, chat template and the final cue) lives in `jev.json` (section 5), not in code.

A shared fixture `Packages/HiKit/Tests/HiIntentTests/Fixtures/serialize-golden.jsonl` (`{"ctx":{…},"body":"…"}`, at least 40 cases covering every rule above, including CJK, emoji, combining marks, long text, empty text with media) is produced by the Python serializer and must pass in Swift byte-for-byte.

## 5. Model package (what the app loads)

Directory `Models/HiIntent/` (gitignored, fetched by `scripts/fetch-models.sh`, synced to the Mac by `scripts/mac.sh sync`, copied into the app bundle when present; the app falls back to rules when it is missing):

- `HiIntent.mlpackage` — mlprogram, iOS 18 target, FLOAT16 compute. Inputs `input_ids` Int32 `[1, L]` and `attention_mask` Int32 `[1, L]` with L in an enumerated set (default `[64, 128, 256]`), **left padded**. Outputs raw logits per head: `mode` `[1,7]`, `where` `[1,2]`, `affirm` `[1,3]` (label order as in jev.json).
- `tokenizer.json` (pruned) and whatever small tables the Swift tokenizer needs (id remap, merges).
- `jev.json`:

```json
{
  "version": 1,
  "backbone": "<hf id>@<revision>", "layers_used": 0, "quant": "int8|int4b32|fp16",
  "prefix": "…", "suffix": "…", "pad_id": 0, "shapes": [64, 128, 256],
  "heads": [
    {"name": "mode",   "labels": ["note","remind","recall","chat","task","reply","app"], "temperature": 1.0},
    {"name": "where",  "labels": ["phone","computer"], "temperature": 1.0},
    {"name": "affirm", "labels": ["yes","no","other"], "temperature": 1.0}
  ],
  "thresholds": {"note": 0.6, "remind": 0.6, "recall": 0.6, "chat": 0.5, "task": 0.8, "reply": 0.6, "app": 0.75},
  "metrics": {"val_macro_f1": 0, "gold_macro_f1": 0, "ece_after": 0},
  "sha256": {"HiIntent.mlpackage": "…", "tokenizer.json": "…"},
  "functions": {"64": "L64", "128": "L128", "256": "L256"}
}
```

- `functions` is optional. When present the package is multi-function (one static-shape function per entry of `shapes`, weights shared) and `JevDecider` loads one `MLModel` per function via `MLModelConfiguration.functionName`. It removes the GPU shape-switch penalty but costs about +120 MB resident per function on CPU, so the app ships the single enumerated-shape package without `functions` (MODEL-V2 report section 0.1).
- Shipped (2026-12-04): c10 retrained, int8, 91.3 MB; Core ML CPU on Mac: val 0.987, gold 0.929, gold-B 0.959 macro-F1, about 5 ms; RSS +212 MB over the bare process; CPU and ANE give the same decisions. Previous c6 kept as `anet-ios-models/HiIntent-gemma3-c6`.

Targets: package ≤ 130 MB (int8, ANE friendly) or ≤ 80 MB (int4, GPU/CPU); gold macro-F1 ≥ 0.90 on `mode`; ECE ≤ 0.05 after calibration; Mac p50 ≤ 15 ms at L=128; iPhone 13 Pro Max (A15) p50 ≤ 60 ms measured on the device (section 10).

## 6. Training pipeline (`tools/jev/`, runs on cmax)

- Host: **cmax** (ssh alias `cmax`). Work dir `/data60T/anethi-jev` (the root disk is full, never write under `/root` beyond tiny files). GPU: **only `CUDA_VISIBLE_DEVICES=1`**; GPU 0 belongs to someone else's long-running job, never touch it. Do not use dmax GPUs. HF cache `HF_HOME=/data60T/anethi-jev/hf`.
- Python env: a venv under the work dir (uv or venv + pip). torch, transformers, peft, coremltools (convert only on Linux; predict on the Mac).
- Data never contains anything from the user. Synthetic data is generated on the Linux dev box (Ink93) with DeepSeek (key in `~/.config/anethi/secrets.env`, never copied anywhere, never printed), then copied to cmax.
- Steps (each a script, each idempotent, outputs under `/data60T/anethi-jev/runs/<name>/` with a `report.md`):
  1. `gen.py` — generator (Ink93): per mode x language (zh / en / mixed) x via x stage x media, with explicit hard-negative and boundary prompts from section 2; ~3,500 per mode before filtering; contexts sampled from a realistic prior, not uniform.
  2. `verify.py` — independent relabel with a stronger model and the section 2 guideline; keep rows where generator label = verifier label; log disagreement rate per mode; dedupe (normalised text + context).
  3. `split.py` — train / val (val 10%, stratified). The gold set (`data/gold/`) is authored separately (WP-GOLD) and is never used for training or model selection — only for the final report.
  4. `bakeoff.py` — backbones (at least Qwen3-0.6B and Gemma-3-270M; Qwen3-1.7B as the upper bound teacher) x layer cut x {Jev head, Jev+ LoRA}; cache frozen hidden states; table of val macro-F1, per-class F1, params, estimated int8/int4 size.
  5. `train.py` + `calibrate.py` — final model, heads, temperatures (LBFGS on log T, ECE before/after, reliability table as in build-your-own-jev).
  6. `prune_vocab.py` — keep set = tokens seen in all data + all CJK and ASCII pieces of length ≤ 3 + specials; the pruned tokenizer is used for training **and** runtime (no train/runtime mismatch).
  7. `export.py` — Core ML conversion (hand-written forward if tracing fails, as in docs/research/61), int8 and int4 variants, `jev.json`, goldens for Swift: `golden-tokens.jsonl` (body -> ids), `golden-logits.jsonl` (ctx -> head probabilities, 64 rows).
  8. Mac check (`ssh mac`): coremltools predict vs torch on 500 val rows (argmax agreement, max prob diff), latency CPU/ANE/GPU at each shape.

## 7. Media signals (offline OCR)

- OCR: Apple Vision `RecognizeTextRequest`, `.accurate`, languages zh-Hans + en-US, language correction on. On device, offline, adds 0 MB. (The app already uses it in `ScreenshotIngestor`; reuse.) PaddleOCR mobile is the fallback only if Vision quality is measured as insufficient.
- Scene: `ClassifyImageRequest` top labels mapped to the section 4 scene vocabulary through a fixed table, plus OCR heuristics: `code` (≥ 3 lines with code punctuation), `error` (error / exception / failed / 错误 / 失败 / 异常 / traceback), `chat` (≥ 3 short lines with times or names: message screenshots).
- Video: sample up to 6 keyframes (first, last, evenly spaced, skip near-duplicates by OCR text), OCR each, join unique lines, first 160 scalars.
- Budget: ≤ 400 ms per image on A15; video ≤ 1.5 s total; runs when the attachment is added (not at send), result cached on the attachment.
- Images also read (round 6, same pass, in parallel, all on device): barcodes / QR codes (`DetectBarcodesRequest`, payloads, at most 3), a document outline (`DetectDocumentSegmentationRequest`, confidence ≥ 0.6, ≥ 15 % of the frame), and faces **as a count only** (`DetectFaceRectanglesRequest`; never landmarks, never identified, nothing stored). `MediaSignals.codes / faces / document`. Barcode payloads go into the text media context (`code: …`); faces and the outline do not.

### 7.1 A photo without words: Hi asks (round 6, owner item 3)

The owner took a photo and Hi "just kept it without understanding". Now:

1. A photo or screenshot in the draft with no words (`PhotoQuestion.asks`) is not sendable: the primary button is the mic, the mode word steps back. Nothing is routed, so nothing is silently kept.
2. As soon as it is understood (the analysis above, ≤ 1.5 s after it is attached) the Stage asks one question, "What should I do with this?" / "这张要做什么？" (a `StageNotice` of kind `question`), with at most one short line of what was seen above it and 2-3 answers under it (`PhotoQuestion.suggestions`, pure, `PhotoQuestionTests`):

| found (first match wins) | seen line | answers |
|---|---|---|
| an http(s) link: a QR / barcode payload, or text that is only a link | A link · host | Open the link · Keep it · Ask about it |
| a receipt (OCR heuristic or label), or a photographed document (outline or label, with text) | A receipt / A document | Keep as a document · Ask about it · Remind me |
| text: a screenshot with any line; a photo with 2 lines (≥ 8 letters) or ≥ 12 letters; a non-link barcode | “first line” | Keep the text · Ask about it · Remind me |
| nothing of the above | N people / Food / A place / An object / nothing | Keep it · Ask about it |

   Only http and https links are ever opened (a QR code can carry `tel:`, app schemes or Wi-Fi keys; those are text). A screenshot is never "a document" (its frame is a page), but a receipt screenshot is a receipt.
3. Answers. Keep it / Keep the text / Keep as a document / Open the link send at once through the router with a hand-picked Keep (Trace, Change and undo as for any send): the photo, plus the recognised text (Keep the text) or the link (Open the link, which also opens it); Keep as a document adds a Receipt / Document tag. Ask about it opens the keyboard with Chat chosen (`router.preset`, not a correction); Remind me writes "Remind me" in the composer with Remind chosen, for the owner to say when.
4. Any other answer, typed or spoken, goes through the router with the photo attached (its OCR, scene and codes as context, never the raw image). While the question stands, what is said with the mic is the answer (`routeDictation` sends it with the photo; one utterance leaves one thing).
5. The question stays while its photo is in the draft (through typing; if a recording or an approval takes the Stage it waits behind them) and leaves when the photo is sent, answered or removed. Words typed before the photo was understood decide as before (no question).
6. Leaving the app with the question unanswered keeps the photo (with any words typed) inside a background task, and on return Hi says so once: "Kept the photo you left" / "你留下的照片已记下".
7. No cloud vision: nothing about the image leaves the phone except the text context a chosen answer sends, as before.

## 8. Decision policy and actions

### 8.1 Decider

`protocol IntentDecider: Sendable { func decide(_ ctx: DecisionContext) async -> IntentDecision }`. `IntentDecision` has, per head, labels with calibrated probabilities, plus `source` (`jev` / `rules`) and latency. Implementations: `JevDecider` (Core ML), `RulesDecider` (fast fallback, extends today's `IntentRules`; used while the model loads, when it is missing, or when inference fails).

### 8.2 Policy (`IntentPolicy`, pure, unit-tested)

1. Personal bias (8.5) is added to the `mode` logits before softmax.
2. Hard context constraints: `reply` is impossible when stage = none (renormalise). `where = computer` is impossible when no computer is paired (or the pairing is not active, `CommandHub.isPaired` false): the task runs on the phone **at once** whenever the local agent can run (route `phoneUnpaired`; no threshold on the `where` head, round 5), else it is queued for pairing (existing "queued, will send once paired" copy). A manual Task · computer is honoured and queued, never re-routed. Round 5 (owner, 2026-12-04): "帮我调研一下康冠科技，形成一份报告" came out task p 0.999, where = computer p 0.99; the old rule (phone only when p(phone) >= 0.2) queued it and nothing ran, so nothing appeared on the Stage or in the Dynamic Island.
3. If p(top) ≥ threshold(top) act on top. Otherwise act on the **safer** of the top two by the order `recall, chat, note, remind, reply, app, task` (nothing irreversible on a guess). A `task` is never started below its threshold.
4. Manual choice always wins (the mode word, section 9).

### 8.3 Actions

| mode | Action |
|---|---|
| note | `store.submitText` (today's Keep). Attachments allowed. |
| remind | Keep as to-do; if a time is found (`NSDataDetector` date + the existing range parser) schedule a local notification; the stage line says when. |
| recall | `session.ask` (memory retrieval + citations). With attachments: OCR text + scene go in as text context, never the raw image. |
| chat | New conversational answer path: same model client and privacy redaction, no memory retrieval unless the model asks, recent chat turns as context, **no note written**. The answer offers a quiet Keep. |
| task | `where = phone` (route `phone` or `phoneUnpaired`) -> submit to the local pi kernel (`HarnessInput(origin: .user, …)`) and show the run on the Stage; `where = computer` with a paired computer -> existing ANet hand-over (`handToAgent`); no computer and no local agent -> draft queued for pairing. When the route is `phoneUnpaired` the mode menu lists both Task · phone and Task · computer. |
| reply | approval -> bring the approval to focus with Approve or Deny pre-selected from `affirm`; the user still taps (Face ID rules unchanged). agent_ask -> send the text as the answer to that run. answer/chat -> follow-up in the same thread. note -> amend the note just kept (edit text, keep the id). |
| app | Command parser for: language zh/en, open page (memory, tasks, approvals, agents, settings, insights, calendar), undo last, delete last kept, search <q>. No match -> chat with the hint. |

### 8.4 After the send

The Trace/Stage shows what happened in words ("Kept", "Reminder at 8:00", "Asking your notes", "Working on it on this phone", "On this phone · no computer paired" for `phoneUnpaired`, "Sent to <computer>") and, for 5 seconds, a small `Change` button (same pattern as today's voice Undo) that opens the mode menu and re-routes: undo the previous action when reversible (delete the kept note, cancel the answer stream, cancel a task that has not taken an effect) then run the chosen mode.

### 8.5 Corrections and personal bias

Every manual change of the mode word before send and every `Change` after send appends `{body, predicted, chosen, at}` to `intent-corrections.jsonl` in Application Support (never leaves the phone, excluded from backups). Bias per mode: `b[chosen] += 0.1`, `b[predicted] -= 0.1`, clamp to [-1, 1], multiply all by 0.98 per day. Settings > Privacy has "Reset intent learning".

## 9. Composer UI

- Expanded composer bottom row: `[+]  <mode word>  …  [primary]`. The mode word is a ghost `ShButton(.sm)` in muted foreground: `Keep / 记下`, `Remind / 提醒`, `Recall / 回忆`, `Chat / 聊聊`, `Task · phone / 任务 · 本机`, `Task · computer / 任务 · 电脑`, `Reply / 回复`, `App / 操作`. It updates 250 ms after typing pauses (rules instantly, Jev when ready) with a `MorphIcon`-free text cross-fade (transitions.dev quick). Tapping it opens `ShDropdownMenu` (upward) listing the modes in probability order, each with its lucide icon; choosing sets a manual intent.
- Collapsed pill unchanged. Long-press on send keeps working (it is the same menu).
- One-time first-run line on an empty Home: "Type anything. Hi keeps it, answers it, or gets it done." / 「随便写。Hi 会决定记下、回答，还是去办。」 Disappears after the first send.
- No emoji, ICON-STD v1 sizes and strokes, red only for "waiting for you", copy in the xcstrings tables (lint-copy).

## 10. Keyboard (main branch, also merged into the harness branch)

1. Tapping any empty area of the Stage or Trace dismisses the keyboard (and only that: the tap does not also trigger the thing under it). Dragging down on the Stage dismisses interactively.
2. Tapping `+` while the keyboard is up: dismiss the keyboard first, then open the attach menu **above** the composer. No menu item may ever sit under the keyboard. If the menu closes without a choice, focus returns to the field.
3. `+`, the mode word and the primary button stay visible above the keyboard in every state: English, Pinyin with the candidate bar, 1 to 5 lines, Dynamic Type up to accessibility1, both 375 and 428 pt widths.
4. After send: keep the keyboard up when the mode is chat, recall or reply and the field was focused (a conversation continues); dismiss otherwise.
5. With the keyboard up the Stage still shows the newest answer text bottom-anchored and scrollable.
6. Evidence: simulator screenshots with the software keyboard (hardware keyboard disconnected) for each item at 375 and 428, zh and en, plus the existing IME self-test passing.

## 11. Local agent and ANet visibility

Today the on-phone pi kernel only runs tasks that arrive from the computer over ANet; nothing in the UI starts a local run, and the Agents page does not say what each agent can do. Requirements:

- The local agent is available whenever the model client is configured, independent of the "Reach this phone from my computer" switch (that switch is only about the ANet node).
- `task` + `where = phone` from the composer starts a local run. The Stage shows a run card: the task in the user's words, one live step line ("Searching your notes", "Drafting", tool names humanised), inline approvals (existing approval occupant), the result text with Keep and Copy, and Stop. The run keeps going in the background through the existing harness (journal, park/resume, BGContinuedProcessingTask where possible).
- Agents page: two clear sections, "On this phone" (local agent, what it can do in one line, recent runs, default trust) and "Your computers" (ANet: pairing state, last seen, Pair button). One sentence each on what happens when you give it a task.
- Tasks page lists local runs and ANet tasks together, each marked phone/computer.
- Every agent action that waits for the user appears in Approvals and on the Stage; red only for waiting.

## 12. Contract changes

(Append here: date, WP, change, reason.)

### 2026-12-03 · DECISION-CORE (branch jev/core) · serializer decisions, §4.1

The spec text left these points open. They are now fixed and encoded in `Packages/HiKit/Tests/HiIntentTests/Fixtures/serialize-golden.jsonl` (65 cases; generated by the independent Python reference `Tests/HiIntentTests/GoldenGenerator/gen_serialize_golden.py`). The Python training-side serializer must reproduce the fixture byte for byte.

1. **Normalisation order** for `text`, `ocr`, `link`: NFC; then trim both ends of the characters U+0020, TAB, CR, LF, U+00A0, U+3000 (so a trailing newline does not leave a dangling ` /`); then `\r\n` / `\r` / `\n` -> ` / `; then TAB, U+00A0, U+3000 -> U+0020; then runs of U+0020 collapse to one. Nothing else is touched (VT, FF, U+2028, U+0085 and other controls stay as they are). Consequences: `a\n\nb` -> `a / / b`; `a \n b` -> `a / b`.
2. **Quotes**: only `ocr` replaces U+0022 `"` with `'` (after the steps above); curly quotes are untouched; `text` and `link` keep `"`.
3. **Truncation happens after normalisation, by Unicode scalars, with no re-trim and no re-normalisation** (a cut may leave a trailing space inside `ocr="..."`, a dangling ZWJ, or a lone combining mark; that is intended and fixed by the fixture). `ocr`: first 160. `link`: first 80. `text`: if more than 240 scalars -> first 180 + U+2026 + last 59 (exactly 240).
4. **Empty after normalisation** (whitespace-only `ocr` or `link`) counts as empty and the part/line is omitted. `msg=` is always present, with an empty text it is the bare `msg=`.
5. **`att`** input list is canonicalised before writing: items are `kind` or `kind*N`; same kinds are summed; items with an unknown kind or `N < 1` or a non-integer `N` are dropped; output in vocabulary order (`image, screenshot, video, link, file, audio`), `*N` only when N > 1. **`scene`**: only vocabulary items, deduplicated keeping first occurrence, at most 3.
6. **stage / last** ages are ignored (not written) when the value is `none`.
7. **Age buckets** (`AgeBucket.from(seconds:)`): negative -> `now`; `< 60` now; `< 600` min; `< 7200` hour; else old.
8. **Swift naming** (no wire change): the `where` head is `TaskPlace` in Swift (keyword clash); `stage = none` is `StageKind.empty` and `agents = none` is `AgentAvailability.unavailable` (raw values stay `"none"`); JSON key `last` is `"none"` or a mode and is `IntentMode?` in Swift.
9. **Byte-for-byte** in Swift means comparing `utf8` arrays, not `String ==` (Swift `==` uses canonical equivalence and would hide NFC differences).

### 2026-12-03 · DECISION-CORE · policy and parsers

- `IntentPolicy` result carries `route` for `task`: `phone`, `computer`, `queuedForPairing`, `unavailable`. Rule for a model preference of `computer` with no paired computer: go to the phone only if the phone agent is available AND `p(phone) >= 0.2` (`phoneFallbackMin`), else queue for pairing. A preference of `phone` with no local agent goes to the paired computer, and with neither it is `unavailable` (the app should say the model client is not set up). A manual `Task · computer` is never rerouted to the phone (it is queued).
- A manual `reply` while `stage = none` has no target and is resolved as `chat` (the only exception to "manual always wins"); the menu should not list it then.
- `affirm` is pre-selected only for `reply` on `approval` / `agent_ask` and only when `yes` or `no` has `p >= 0.6` (`affirmPreselectMin`).
- Personal bias is applied as `ln p + b` (identical to adding it to the logits then softmax, so the Core ML export does not need to expose raw logits). The bias is not stored separately: it is replayed from `intent-corrections.jsonl` (decay `0.98^days`, continuous, applied between records and up to now).
- `ReminderTime`: hand-written zh + en parser is the main path (NSDataDetector cannot take an injected "now"); NSDataDetector is only a fallback for English month-name phrases. `whenKey` = `yyyy-MM-dd'T'HH:mm` (timed) or `yyyy-MM-dd` (date only, due time = 09:00, or now + 1 h when today and 09:00 has passed), in the calendar's time zone. Period words without a clock use 09:00 morning, 12:00 noon, 15:00 afternoon, 18:00 dusk, 20:00 evening/tonight.

### 2026-12-03 · DATA (jev/ml) · serialisation and labelling clarifications

1. Serialisation (4.1) made byte-exact for the cases the text left open (implemented in `tools/jev/serialize.py`, the reference for the Swift port):
   - Normalisation order: NFC, then `\r\n`/`\r`/`\n` -> ` / `, then tab -> space, then runs of U+0020 collapse, then trim. Collapse and trim apply to **U+0020 only** (U+00A0, U+3000 and other Unicode whitespace are kept as they are; do not use `trimmingCharacters(in: .whitespaces)`). A leading or trailing newline therefore becomes a leading `/ ` or trailing ` /`.
   - Truncation happens after normalisation. `text`: first 180 + `…` (U+2026) + last 59 scalars when longer than 240. `ocr` (after the `"` -> `'` replacement) and `link`: hard cut to the first 160 / 80 scalars, no ellipsis and no re-trim (a trailing space left by the cut stays).
   - `msg=` is always present, empty when there is no text. `att` items are sorted by the fixed type order (stable); duplicates of one kind are not merged by the serializer (the caller sends one item per kind with `*N`, N >= 2, never `*1`). `scene` keeps the given order and only the first 3 are written. When stage is `none` (last `none`), its age is not written whatever value the caller passes; training data always uses age `old` then.
2. Label guideline additions (G1-G7 in `tools/jev/guideline.py`, used by the generator and the verifier; the gold set should follow the same reading or flag disagreement):
   - G1/G4: `reply` needs a visible reference to the stage content (pronoun, ellipsis, correction, bare yes/no/acknowledgement); a self-contained request with its own verb + object keeps its own mode even when the stage is busy.
   - G2: stop / cancel / status / extra instruction aimed at a running task, and follow-ups to a finished task's result, are `reply`; undo / delete the last kept item stays `app`.
   - G3: correction or addition to the note just kept is `reply`; an unrelated new fact is `note`.
   - G5: pure opinion, feeling or greeting without a record cue is `chat`, not `note`.
   - G7: `search <keywords>` as a short command is `app` (in-app search); a natural question about the user's own records is `recall`.
   - `where`: anything that needs files, apps, accounts, the web or other online services (research, booking, ordering, sending from an account) is `computer`; `phone` is pure text work from the user's own notes and the words in the message.
   - `affirm` is content-based and applies to every `reply` row (yes = agree/approve/accept, no = decline/refuse/cancel/stop, other = edits, follow-ups, corrections, mixed); the app only uses it when the stage is an approval or a yes/no agent question.


### 2026-12-03 · RUNTIME (branch jev/runtime) · tokenizer, loader, bundling

1. **Fixed wrapper ids, no special-token parsing of user text.** The model input is `prefix_ids + body_ids + suffix_ids` from jev.json; the body is tokenised alone (`GemmaBPETokenizer.encode`, `parseSpecial: false`), so a literal `<end_of_turn>` typed by the user is ordinary text. `parseSpecial: true` exists only to prove that the `prefix` / `suffix` strings in jev.json encode to the fixed ids (test `prefixAndSuffixStringsMatchFixedIDs`).
2. **Truncation is the jev.json rule**, not "cut from the left of the body": keep the first 64 body tokens plus the last `max_len - |prefix| - |suffix| - 64` (= 171) tokens, so the result is exactly 256 tokens. (The training pipeline used this rule; the goldens cover it.)
3. **Tokenizer parsing.** `tokenizer.json` is read with a small byte-exact JSON reader (`MiniJSON`), not `JSONSerialization` or `[String: _]` dictionaries: Swift `String` equality is canonical equivalence and would merge vocabulary entries such as U+F900 / U+8C48 or `e` + U+0301 / U+00E9. Vocabulary keys are UTF-8 byte arrays.
4. **Compute units.** Default `cpuOnly` (Mac: p50 7 ms with mixed shapes; `cpuAndGPU` measured 85 ms p50 with the enumerated shapes on the same Mac, `cpuAndNeuralEngine` has a 12 s first compile and was the slowest in the TRAIN report). The device choice is made from the `-HiFixture jev-bench` screen on the phone, not guessed.
5. **Compile once.** `HiIntent.mlpackage` is copied verbatim into the bundle (folder reference `HiIntent/`), compiled on first launch to `Caches/HiIntent/<sha16>-<os>.mlmodelc` (excluded from backup), older entries deleted; a cache entry that fails to load is rebuilt once.
6. **Serializers: resolved by MODEL-V2 (2026-12-03).** `tools/jev/serialize.py` now follows `DecisionSerializer` byte for byte (`tests/test_serialize.py::test_matches_swift_golden`, 65 cases), the shipped c10 was retrained on rows re-serialised that way, and `serializerMatchesGoldenBodies` has no known-issue marker. Report: `tools/jev/runs/final-v2/report.md`.

### 12.1 2026-12-03 · GOLD-REVIEW · labelling guideline clarifications

Reason: a blind second pass over the 630 gold rows (`tools/jev/gold/disagreements.md`) gave mode agreement 97.5% (kappa 0.970). The 16 mode disagreements cluster in five places where sections 2-3 do not decide. These clarifications apply to the generator prompts, the verifier and any future gold rows; the 12 rows they could not settle were dropped from `gold.reviewed.jsonl`.

(a) Unprefixed self-deliberation or feelings ("trying to figure out if I should go freelance", "有点想辞职", "thinking about whether to take the job"): section 2 says both "thought -> note" and "feelings -> chat". Rule: with no cue word, a feeling, a doubt or a decision in progress is `chat` (Hi may respond); `note` needs an explicit cue (记一下 / note: / 日记:) or a plain fact or observation. Training data must not mix the two without a cue.

(b) Events and standing rules stated without a user action ("meeting with Aria on Friday", "房租每月1号交", "tomorrow" + a delivery screenshot): `note`, unless there is a reminder cue (提醒我 / 别忘了 / remind me / don't forget) or an action verb aimed at the user (call, buy, 交, send, 取), which makes it `remind`.

(c) Bare action imperatives are to-self `remind` by default, including verbs the assistant could also do ("book flights for March", "call Dana and leave the message"). They are `task` only with an address to the assistant: 帮我 / for me / can you / please / go ahead and, or an object that only the assistant can act on ("on my laptop", "from my laptop").

(d) A bare noun phrase naming an app page or a list ("my todos", "我的待办", "审批") is `app` (open it); a question about its contents ("what are my todos", "我的待办有哪些") is `recall`. Generators should avoid the bare "my todos" form without the verb or question, as it is genuinely ambiguous.

(e) Production verbs aimed at the assistant on inline text ("translate this paragraph into Chinese: ...", "总结这段文字：...") are `task`, `where = phone` (the policy in 8.2 falls back to chat below the task threshold, so the cost of the label being wrong is a normal answer). "How do I..." / "什么意思" / "explain" about the same text is `chat`.

(f) Stage `chat` / `answer`: a short reaction that depends on Hi's last turn (嗯嗯, haha nice, 然后呢, 再详细点, ok) is `reply`. `affirm` for it: `yes` for a positive acknowledgement (ok, thanks, haha nice), `other` for a neutral reaction (哈哈, 然后呢). Without a stage the same words are `chat`.

### 2026-12-03 · AGENT-UX · task contract and run card (spec 11)

Public API in `App/Sources/Session/NoteSession+Task.swift` (the router calls only these):

- `enum TaskPlace: String { case phone, computer }`
- `@discardableResult func startTask(_ text: String, place: TaskPlace, context: String? = nil) -> String?` returns the task id, or nil when it could not start. `.phone` -> `LocalAgent.start` (`HarnessInput(origin: .user, trustCap: min(2, owner default for "This phone"), tainted: context != nil)`; returns nil with no model configured or empty text). `.computer` -> drafts an ANet task through `CommandHub.draftTask` (the existing Send/Edit notice; unpaired -> honest "queued" copy); nil when there is no hub (fixtures). `context` is attachment text: for the phone it is appended after the user's words, labelled as data, clipped to 4000 characters, and marks the run tainted.
- `func cancelTask(_ id: String) async -> Bool`: true when stopped before any effect. Local ids start with `loc_`. A local run counts as having had an effect once a tool outside `HiToolSet.effectFreeTools` started. A computer task is withdrawn (true) while draft or queued; once sent it is cancelled but returns false.
- `var localAgentAvailable: Bool` (a model is configured; independent of the ANet switch), `var computerPaired: Bool`.
- Reply routing for an agent question: `answerRun(_ id:, _ text:) async -> Bool`; `LocalAgent.asking` is the run waiting on a question. Today `NoteSession.send` already treats the next plain send as the answer; the router's `reply` mode should call `answerRun` instead and remove that shortcut.
- Stage: new occupant `StageOccupant.run(StageRun)` (rank 3, same as an answer), events `StageEvent.runUpdated` and `.runCleared`. An active run is not displaced by `userSent`; approvals and recording take the Stage and the run returns after them.
- `AgentTrust.level(for:)` now returns T1 when the owner never set a level (it returned T0).

### 2026-12-03 · ROUTER-APP (branch p2/router) · wiring the decision core into the app (spec 7, 8, 9, 10.4)

- **One source of truth.** `HiCore/Conversation/IntentRules.swift`, `HiCore/Composer/SendFocusPolicy.swift` and the App's `SendIntent` / `IntentPredictor` are gone. `HiIntent` owns the modes, `RulesDecider`, `IntentPolicy` and `SendFocusPolicy`-equivalent behaviour lives in `IntentRouter` + `HomeComposer.send(_:)`. The three-intent send menu (Keep / Ask / Task) no longer exists; the long-press menu and the mode-word menu share one list (`Shown.choices` / `IntentRouter.changeChoices`: the 7 modes in probability order, `Reply` only when the Stage has something to reply to, `Task` as two rows "Task · phone" / "Task · computer").
- **New types in HiIntent:** `DecisionContextBuilder` (pure, from `ContextInput`), `StageMapper.snapshot(occupant:since:lastKept:now:)`, `MediaSignals` / `MediaOCR` / `SceneMapper`, `IntentRouter` (`@MainActor @Observable`, depends only on the `IntentEnvironment` protocol). The App implements the environment in `SessionIntentEnvironment` (`App/Sources/Intent/NoteSession+Intent.swift`).
- **`NoteStore.submit(_:attachments:) -> [String]`** returns the ids of the entries written (a text plus each attachment); `submitText` is a wrapper. Undo of a kept note deletes exactly those ids.
- **`HiBrain.chatEvents(turns:message:context:)`**: the conversational path. Same `RedactionSession` and outbound verification as Ask, no retrieval, up to 6 recent chat turns (6000 chars) as context. `askEvents` gained `attachmentText:` (OCR / scene text, never raw images).
- **Chat answers are not memory.** A chat turn lives in `ChatThread` (in memory only, last few turns) and on the Stage as an answer with id prefix `chat_`. The footer reads "Not saved" with a quiet `Keep` button; Keep writes the answer as an `agentResult` entry (question + answer) and the footer becomes "Kept".
- **Reply** never auto-approves: with an approval on the Stage `Reply` brings it to focus with Approve or Deny preselected from the `affirm` head (the `ApprovalPreselect` only changes which button has the default style). Reply to an agent question calls `answerRun`; to a chat / answer is a follow-up in the same thread; right after a Keep (within 600 s) it appends a line to that note (same id, `amendNote`, undo restores the old text).
- **Reminders.** `ReminderScheduling` (`SystemReminderScheduler` asks for notification permission the first time a time is found). Notification title "Reminder", body = the note text (first 120 characters). Denied permission is said in the Trace line ("Kept for … · notifications are off"); the to-do is kept either way. Cancelling = removing the pending request `chat.anet.hi.reminder.<note id>`.
- **Trace line.** `TraceGlyph` gained `.remind`, `.chat`, `.command`. The line after a send is a Trace row (`IntentCopy.trace(for:)`, id `intent:<uuid>`), replaced by the next send. A `Change` button sits at its end for 5 s; it opens the same mode list. Undo order: delete the kept note(s) / cancel the pending reminder / cancel the answer stream / `cancelTask` (only when it returns true) / restore amended text, then run the chosen mode.
- **Corrections.** `CorrectionLog` file: `Application Support/intent-corrections.jsonl`, excluded from backup. A manual choice that differs from the displayed prediction, and every Change, is logged. `PersonalBias` is rebuilt from it and passed to `IntentPolicy`. Settings > Privacy > "Reset intent learning" deletes the log and zeroes the bias.
- **Media.** `MediaAnalyzer` runs when an attachment is added (cached per attachment id, cancelled on removal), off the main thread, limits 1.5 s per image / 3 s per video; video = up to 6 keyframes, tolerance 1 s, de-duplicated by OCR text. OCR config is shared with `ScreenshotIngestor` (`.accurate`, zh-Hans + en-US, language correction).
- **First run.** The empty Home line is "Type anything. Hi keeps it, answers it, or gets it done." until the first send (`ui.firstSendDone`).
- **IME.** Nothing new: the mode word reads committed `draft` only; opening the menu does not commit marked text; send commits first.
- **Debug scene `intent`** (`RouterScenes.swift`, DEBUG only) installs the fake local agent, a scripted chat provider and a fixture reminder scheduler; OCR / scene classification stay real.

### 2026-12-03 · PUSH-CLIENT (branch p2/pushc) · push, default hub, extension, entitlements

Cross-stream facts other work packages must know (details in `docs/design/harness/18-push-and-continuation.md` section 10):

- `project.yml`: the app now has `aps-environment` (`$(APS_ENVIRONMENT)`: development in Debug, production in Release), `keychain-access-groups` (first entry stays the app's own `$(AppIdentifierPrefix)chat.anet.hi`, so existing node keys remain readable; second `...chat.anet.hi.shared` for the extension), `UIBackgroundModes += remote-notification`, Info.plist key `HiKeychainGroup`, a new target `ANetHiNotify` (`chat.anet.hi.notify`, Notification Service Extension) and package products `ANetWire` + `ANetNotify` for the app. A merge that rewrites these blocks must keep them. `scripts/lint-bg.sh` now allows `remote-notification` as the one mode added besides fetch and processing; `scripts/check-deps.sh` gained rule 7 and the Notify clause of rule 6 (the extension may import `ANetNotify` and nothing else of ANetKit).
- `HubDefaults` (HiCore): the default hub is `https://hub.agentnetwork.org.cn`. Release: switching the node on configures it when no hub is set. DEBUG: only with `-HiDefaultHub <url>` / `HI_DEFAULT_HUB`, so a test run never registers an identity at the production hub. `HubDrawer` and the bare-AID pairing use it as the starting value; a configured hub or an invite always wins.
- `HarnessParts.push` (new optional field), `HarnessRuntime.init(afterWake:)` (new defaulted parameter), `HarnessSettings.pushWake` (default off: opt-in, "Wake this phone when messages arrive", Background drawer). Topics: always `wake`; plus `alert` when `HarnessSettings.remind` is on (the relay then sends one visible push that also carries `content-available`, so reminders never cost the wake; changed 2026-12-03 in p2b/push, design 18 section 10.3).
- New public API: `ANetWire.PushAuth` / `PushAction`, `ANetNode.signPush` / `identityTip` / `pushClockRaise`, `NodeController` forwards them, module `ANetNotify`. `ANetNodeControl` (frozen) is untouched.
- (p2b/push, 2026-12-03) The app's `UNUserNotificationCenterDelegate` is `ANetHiAppDelegate`: a relay push in the foreground is not shown and starts a wake; a reminder (`chat.anet.hi.reminder.*`) IS shown in the foreground; the harness's `chat.anet.hi.notify.*` notices are not. Another stream that adds notification categories or actions must extend `ForegroundNotice`, not install a second delegate. Push tokens may be up to 512 hex characters (relay and app).


### 2026-12-04 · UX-REVIEW (branch p2b/ux) · composer, menus, reply, policy (spec 8.2, 8.3, 8.4, 9, 10.4)

Found by running the phase-2 code end to end in the simulator (screenshots `artifacts/ux/`, real Jev model, `docs/design/intent/21-router-review.md`).

1. **Menu order is fixed, not by probability** (changes §9 "listing the modes in probability order"). Reason: the order changed on every pause in typing, so no row had a place the finger could learn, and in an upward menu the likeliest row sat farthest from the thumb. Order: Keep, Remind, Recall, Chat, Task · phone, Task · computer (both only when both agents exist; otherwise the one the policy would use), Reply (only with a Stage occupant), App. The current mode carries a check (`ShDropdownMenuItem(checked:)`). Same list in the mode-word menu, the long-press send menu and the Change menu (there the check marks the mode that ran). `IntentRouter.menuOrder`.
2. **Menus open above the whole composer.** The mode-word and long-press send menus hung on their buttons and, opening upward with the keyboard up, covered the line being typed. All three composer menus now hang on the input group (`shDropdownMenu(align:alignOffset:)`, shadcn `align` / `alignOffset`): `+` and the mode word at the start (the mode menu starts at the mode word), send at the end. UI test: no `mode.*` row intersects the text view or the keyboard.
3. **Mode word affordance.** A 16 pt chevron after the word (up while closed, the menu opens upward; down while open, the listed morph pair). The word still cross-fades on change; nothing else moves.
4. **Change stays while its menu is open** (changes §8.4 "for 5 seconds"). The window closed under an open Change menu (the menu vanished under the finger at 5 s). `IntentRouter.holdChangeWindow(_:)`: open menu = no timeout; closed without a choice = 2 s grace.
5. **Reply to an approval** (refines §8.3 and §10.4). The approval repeats what was heard under its buttons ("You said “yes, go ahead” · nothing runs until you tap") and the keyboard goes down: the next thing is a tap, not typing (`SendFocusPolicy.afterSend(mode:wasFocused:stage:)`: reply + stage approval = dismiss; reply to chat / answer / agent question / note keeps the keyboard as before). Approve stays a tap or hold; affirm only changes which button has the default style. `IntentEnvironment.focusApproval(_:preselect:said:)`.
6. **Policy: a guess never lands on an unparseable app command** (adds to §8.2 step 3). App's action is the deterministic parser; when the top mode is below its threshold, `app` is a guess candidate only if `AppCommandParser.parse(text)` matches. Measured case: document screenshot + "save this" = task 0.49 / app 0.35, which became a chat answer and kept nothing; now Keep. App at or above its threshold is unchanged (no parse = "Not an app command · answering").
7. **Copy.** Reminder line said like speech ("Reminder tomorrow at 8:00 AM" / "明天 8:00 提醒你"; today / tomorrow / weekday within 6 days / date). Chat Trace line "Just chatting" / "只是聊聊" (it outlives the stream and a later Keep, so it no longer says "Answering · not saved"). Task Trace line "Task started on this phone" / "已在本机开始任务".
8. **Trace glyphs.** `LucideIcon.all` is keyed by Swift names; the Trace looked glyphs up by Lucide name, so every multi-word glyph (chat, task, voice, screenshot, approval) showed the pen. Lookup is now by Lucide name (`TraceGlyphIcon.icon(_:)`).

### 2026-12-06 · PHOTO (branch p6/photo) · a photo without words asks (spec 2, 7, 7.1)

- §2 rule "image without text -> note" stays the label; the app no longer routes such a draft (§7.1). `NoteSession.canSend` is false for it (`awaitsWords`), `prepareSend` and the voice path mark the photos answered (`photosAnswered`) so the question is not asked twice.
- `MediaSignals` gained `codes`, `faces`, `document` (defaults keep old call sites); `isEmpty` counts codes. `IntentRouter.mediaContext` adds `code: <payload>` lines.
- `StageNotice.Kind.question` (HiCore): a generic question occupant, rendered by `QuestionStage` (detail above the title, answers as wrapping outline pills, ids `photo.<suggestion>`, container `stage.question`). Actions are `photo:<suggestion>` handled by `StageDriver.answerPhoto`. `StageDriver.apply` and `stage` are internal now (the question's sync lives in `NoteSession+PhotoQuestion.swift`).
- UI tests: `testImageWithoutWordsDefaultsToKeep` is replaced by `testImageWithoutWordsAsksWhatToDo`; `testPhotoQuestionFollowsWhatWasFound` (fixtures `App/UITests/Fixtures/photo-*`, debug `-HiAttachFile <path>` / `-HiAttachShot 1`), `testTypedAnswerGoesWithThePhoto`, `testLeavingWithoutAnsweringKeepsThePhoto`.
