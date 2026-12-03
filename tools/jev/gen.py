"""合成训练数据生成（deepseek-flash）。

用法（在 Ink93 上，密钥只经环境变量进入进程）:
  set -a; . ~/.config/anethi/secrets.env; set +a
  python gen.py --per-mode 3500 --concurrency 16
断点续跑：append-only data/raw/gen-v1.jsonl，已有 shard id 直接跳过。
"""
from __future__ import annotations

import argparse
import json
import os
import random
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from contexts import VISUAL, make_plan  # noqa: E402
from guideline import GUIDELINE  # noqa: E402
from llm import GEN_MODEL, Client, LLMError  # noqa: E402

DATA = Path(os.environ.get("JEV_DATA", Path(__file__).resolve().parent / "data"))

STAGE_DESC = {
    "none": "nothing is on the stage (the user is starting fresh)",
    "answer": "Hi has just shown an answer drawn from the user's memory (with citations) to the user's earlier question",
    "chat": "Hi has just shown a conversational answer (general chat / advice / explanation)",
    "note": "a note the user kept a moment ago is still on screen (Hi said it kept it)",
    "approval": "an agent is waiting for the user to approve or deny an action (run a command, send an email, edit or delete a file, spend money...)",
    "agent_ask": "an agent asked the user a question (a choice, a missing detail, a yes/no) and is waiting for the answer",
    "task_running": "an agent task is running right now (live step lines are streaming)",
    "task_done": "an agent task has just finished and its result is displayed",
}
AGE_DESC = {"now": "less than a minute ago", "min": "a few minutes ago",
            "hour": "about an hour ago", "old": "a long time ago"}
AGENTS_DESC = {"none": "no agent available", "phone": "local on-phone agent available",
               "computer": "a paired computer is available", "both": "phone agent and paired computer both available"}
VIA_DESC = {
    "typed": "typed on the keyboard",
    "voice": "dictated by voice; the text is the speech-to-text transcript: usually no punctuation, no capitalisation, spoken fillers (嗯 / 那个 / 就是 / 呃 / um / uh / like / you know), numbers and times as spoken, occasional mis-heard homophones, run-on phrasing",
    "share": "shared into Hi from another app (share sheet): the attachment is the main payload and the text is often empty or only a short comment/title",
    "shortcut": "sent from a quick shortcut (Action button / widget): usually short and command-like",
}
ATT_DESC = {"image": "photo(s)", "screenshot": "screenshot(s)", "video": "video(s)", "link": "a web link",
            "file": "file(s)", "audio": "audio file(s)"}

# 每个 mode 的目标说明 + 硬负例/边界（给生成器的“要做”和“别做”）
MODE_BRIEF = {
    "note": """TARGET MODE = note. Messages where the user just wants Hi to KEEP something: a fact, number, place, name, code, thought, idea, observation, log line, quote, a small piece of info about a person, or media shared with little/no text.
Boundary cases to include (at least 3 of the items): a record cue followed by a question ("记一下：要不要换工作？", "note: should I switch banks?"); past-tense log lines that look like to-dos but are only facts ("今天已经交了房租", "paid the electricity bill"); facts with numbers/passwords/addresses; a half-formed idea ("idea: ..."); a statement about a person ("Anna prefers morning calls").
Do NOT write: things the user must do later (that is remind), questions asked to Hi (chat/recall), requests to produce something (task), pure greetings or feelings with no record intent (chat).""",
    "remind": """TARGET MODE = remind. Messages that are a to-do or an explicit reminder: with or without a time/date, bare imperatives to oneself ("交房租", "call mom", "buy milk"), "提醒我 / remind me" in any phrasing and any length, deadlines, recurring chores, things to remember to do.
Boundary cases (at least 3 of the items): bare imperative to self with no time ("交房租"); a LONG "remind me" message with lots of detail; a time-bound to-do without the word remind ("周五前给Aria回电话", "dentist Thursday 3pm - bring insurance card"); a to-do mentioning a person or a place.
Do NOT write: requests for Hi to write/draft/send/organise something (task), plain facts with no action (note), questions (recall/chat).""",
    "recall": """TARGET MODE = recall. Questions about the user's OWN past, notes, captures, photos, people, conversations, commitments or schedule: where did I..., what did X say about..., what ideas did I record last week, when is my..., who is..., what's on my plate tomorrow, show me everything about X from my notes, did I ever mention ...
Boundary cases (at least 3 of the items): "我明天有什么安排" style calendar questions; questions about a person from the user's notes; vague time references ("上次", "前阵子", "last month"); questions that use the user's own vocabulary (project names, nicknames); a recall with a photo/screenshot attached ("这是不是我之前存过的?").
Do NOT write: general-knowledge or advice questions (chat, e.g. weather, how-to), requests to produce a summary document (task).""",
    "chat": """TARGET MODE = chat. Conversation with Hi or a general question: greetings, small talk, thanks (stage none), feelings and venting, advice, how-to, explanations, facts about the world, opinions, recommendations, brainstorming out loud, translation or definition asked inline, quick maths.
Boundary cases (at least 4 of the items): questions that mention "my"/"我" but are really general advice ("我该怎么准备面试", "How do I ask my boss for a raise?"); asking Hi to explain/advise/summarise inside the reply itself (no document/file needed); weather/news/world facts that sound like they could be about the user; feelings ("今天好累"); an error/problem screenshot with "怎么办 / what does this mean?" ; a bare "thanks" or "ok" when nothing is on stage.
Do NOT write: questions about the user's own notes/history (recall), requests for an artifact such as a document/email/file/code change (task), record-this cues (note).""",
    "task": """TARGET MODE = task. The user asks an agent to DO something that produces an artifact or effect: draft, write, summarise into a document, organise, translate a file, research and report, send, book, schedule, run something, fix or change code or files.
Each item also needs "where":
- "phone" = pure text work from the user's own notes and the words in the message, with NO files/apps/accounts/web: drafting, summarising notes, translating a passage, planning, checklists (e.g. 把这周的笔记整理成周报, draft a reply to Anna, 把这段翻译成英文, plan my Saturday as a checklist).
- "computer" = needs files, folders, apps, code, terminals, scripts, spreadsheets as files, accounts, the web / online services (research, booking, ordering, sending from an account) or long compute (e.g. 在我电脑上跑一下测试, 把Downloads里的发票整理到一个文件夹, refactor the auth module, 在Excel里算一下并出图, 查一下最新的政策并写成报告, 订周五的机票, install and configure X).
Make "where" unambiguous for each item: computer items should visibly name a file/folder/app/code/script/spreadsheet/account/online lookup; phone items must be solvable by writing alone.
Boundary cases (at least 3 of the items): "整理/summarise/organise" requests (artifact -> task); a request phrased politely as a question ("can you draft...?" , "能帮我...吗"); a task with an attached screenshot/file ("帮我修掉" + error screenshot); a task that mixes phone-able and computer-only words.
Do NOT write: explain/advise-in-the-reply requests (chat), bare imperatives to self like "call mom" (remind), questions about the user's own notes (recall).""",
    "reply": """TARGET MODE = reply. The user is answering the thing currently on the stage (see STAGE above). The text must only be plausible as a response to that stage occupant, not as a stand-alone message. Each item also needs "affirm": "yes" | "no" | "other" (see guideline).
What replies look like by stage:
- approval: yes/no/conditions ("可以", "go ahead", "不要，先别发", "approve but only the first file", "等一下").
- agent_ask: an answer to the agent's question (a choice, a detail, a yes/no): "用第二个", "the blue one", "下周一", "B3".
- answer / chat: a follow-up to Hi's last answer ("再详细点", "why?", "那第二种呢", "shorter", "给个例子", "thanks!" "好的").
- note: a correction or addition to the note just kept ("不对，是B3", "加一句：带伞", "wrong - it's 555-0143").
- task_running: an instruction or status question for the running task ("先停一下", "好了吗", "加上图表", "stop").
- task_done: a follow-up to the result ("发给我", "改成4点", "再短一点", "keep it", "look good, but translate to English").
Boundary cases (at least 3 of the items): very short acknowledgements; a "no" that also gives a new instruction ("no, use the other file" -> affirm no); a "yes, but ..." (affirm other); a bare correction. Use the stage given; do not write replies for other stages.
Do NOT write stand-alone new requests, new facts or new questions (those keep their own mode, rule G4).""",
    "app": """TARGET MODE = app. The user controls the app itself: switch language (中文 / English), theme (dark/light), open a page (memory, tasks, approvals, agents, settings, insights, calendar, privacy), search the app for <query> ("搜索停车", "search tea"), undo the last action, delete the last kept item, open settings, turn something on/off in the app.
Boundary cases (at least 3 of the items): terse one- or two-word commands ("撤销", "undo", "dark mode", "打开审批"); polite phrasing; "删掉刚才那条"; voice style ("嗯 帮我切到英文"); "search <query>" where the query is a personal thing.
"search <keywords>" is a short command (verb + bare keywords). Do NOT write: questions ABOUT how the app works or general chat ("怎么切换语言?" is chat), requests about the user's own notes (recall), anything an agent must do (task).""",
}

CONTRAST_BRIEF = """TARGET = contrastive pairs. The SAME words are sent twice: once with something on the stage (STAGE below), once with nothing on the stage. Write ~{n} short, ambiguous-by-themselves utterances (about 60% of 1-4 words, the rest 5-14 words; do not reuse the example phrases verbatim, vary the wording a lot; no two items alike) whose label FLIPS with the stage: short acknowledgements ("好的", "ok", "thanks", "嗯", "可以", "没问题"), bare yes/no, "再来一个", "不对", "换一个", "继续", "why?", "那第二个呢", "改成4点", "还是算了", "go on", "和之前一样", "继续吧", "just do it", "对", "see you"...
For each item give:
- "text": the words.
- "affirm": "yes" | "no" | "other": the affirm label for the stage-present case (it is a reply there).
- "none_mode": the correct mode when the SAME words are sent with NOTHING on the stage (stage=none), one of note / remind / recall / chat / task / app. Most are "chat"; some are "note", "app" ("撤销" stays app), "remind" ("交房租" would be remind with or without a stage but then it would not be a reply with a stage, so avoid such items), "task".
- "none_where": "phone" | "computer" if none_mode is task, else null.
Only include utterances that are plausible replies at THIS stage. Mix Chinese, English and mixed; vary politeness and length; no two items with the same text."""


def media_brief(ctx: dict, mode: str) -> str:
    kinds = [a.split("*")[0] for a in ctx["att"]]
    if not kinds:
        return "ATTACHMENTS: none. Set \"ocr\": \"\", \"scene\": [], \"link\": \"\" in every item."
    lines = ["ATTACHMENTS: " + ", ".join(
        f"{ATT_DESC[a.split('*')[0]]}" + (f" x{a.split('*')[1]}" if "*" in a else "") for a in ctx["att"])]
    if set(kinds) & VISUAL:
        lines.append(
            "For every item also write what an offline OCR engine would read from the picture/video frames as \"ocr\" (raw text lines joined with \\n; may be noisy, may mix Chinese and English, 0-6 lines; EMPTY string for a photo with no text such as food/people/places; consistent with the user's words) and \"scene\": 0-3 labels from [document, receipt, chat, code, error, person, food, place, product, other] describing the picture (e.g. an error dialog -> [\"error\"]; a message-app screenshot -> [\"chat\"]; a dish -> [\"food\"]). OCR and scene must be mutually consistent and vary a lot between items.")
    else:
        lines.append('Set "ocr": "" and "scene": [] in every item.')
    if "link" in kinds:
        lines.append('Because a link is attached, give each item "link": "domain · page title" (realistic domain, title in the page language, under 80 characters).')
    else:
        lines.append('Set "link": "" in every item.')
    if mode == "note":
        lines.append("Because the mode is note: for about 35% of the items leave \"text\" EMPTY (media shared without words), the rest have short text.")
    else:
        lines.append(f"Because the mode is {mode}: \"text\" must be non-empty and carry the intent in words; the media/OCR is context only.")
    return "\n".join(lines)


def style_brief(style: dict, via: str) -> str:
    lang = {"zh": "Simplified Chinese (some English product/proper names are fine)",
            "en": "English", "mixed": "natural Chinese-English code-mixing INSIDE the same sentence (e.g. 帮我 draft 一个 email 给 Anna; 把 meeting notes 整理一下; 明天 standup 前 ping 一下 Leo); at least 8 of 10 items must contain both Chinese characters and English words"}[style["lang"]]
    s = [f"Language: {lang}.", f"Length: {style['length']}.", f"Register: {style['register']}.",
         f"Persona of the writer: {style['persona']} (vary the personas a little across items).",
         f"Loose topic inspiration (not all items need them): {', '.join(style['topics'])}."]
    s.append("Include a few realistic typos / dropped characters / autocorrect slips." if style["typos"]
             else "Mostly clean spelling.")
    if via == "voice":
        s.append("This is a VOICE transcript: no punctuation or capitalisation, fillers, spoken numbers, run-on phrasing.")
    return "\n".join(s)


def context_brief(ctx: dict, mode_for_agents: bool = True) -> str:
    st = ctx["stage"]
    stage_line = STAGE_DESC[st] + ("" if st == "none" else f" ({AGE_DESC[ctx['stage_age']]})")
    last = ctx["last"]
    last_line = "no previous message" if last == "none" else f"the user's previous message was a '{last}' ({AGE_DESC[ctx['last_age']]})"
    return (f"CONTEXT (identical for every item in this call)\n"
            f"- How the message arrives (via): {ctx['via']} - {VIA_DESC[ctx['via']]}\n"
            f"- STAGE (stage={st}): {stage_line}\n"
            f"- Previous send (last): {last_line}\n"
            f"- Agents available: {AGENTS_DESC[ctx['agents']]} (this does NOT change any label)")


def build_prompt(shard: dict) -> list[dict]:
    ctx, style, mode, n = shard["ctx"], shard["style"], shard["mode"], shard["n"]
    sys_msg = ("You write realistic, diverse synthetic user messages for training an on-device intent "
               "classifier of a personal-assistant app. You are exact about labels. Output a single JSON object only.")
    parts = [GUIDELINE, "", "# YOUR JOB", context_brief(ctx), "", media_brief(ctx, mode), "", style_brief(style, ctx["via"]), ""]
    if shard["kind"] == "contrast":
        parts.append(CONTRAST_BRIEF.format(n=n))
        parts.append(f"\nTarget affirm mix for the with-stage case: {json.dumps(shard['affirm_mix'])}.")
        fields = '{"text": str, "affirm": "yes|no|other", "none_mode": str, "none_where": "phone|computer"|null, "ocr": str, "scene": [str], "link": str}'
    else:
        parts.append(MODE_BRIEF[mode])
        if mode == "reply":
            parts.append(f"\nTarget affirm mix: {json.dumps(shard['affirm_mix'])} (stage = {ctx['stage']}).")
            fields = '{"text": str, "affirm": "yes|no|other", "ocr": str, "scene": [str], "link": str}'
        elif mode == "task":
            c = shard["where_mix"]
            parts.append(f"\nTarget mix: about {int(c*100)}% of the items where=computer, the rest where=phone.")
            fields = '{"text": str, "where": "phone|computer", "ocr": str, "scene": [str], "link": str}'
        else:
            fields = '{"text": str, "ocr": str, "scene": [str], "link": str}'
        if ctx["stage"] != "none" and mode != "reply":
            parts.append(f"\nNOTE: something is on the stage (stage={ctx['stage']}) but the user IGNORES it and does something else. "
                         f"The items must stand alone and be clearly {mode} (rule G4) - they must NOT read as responses to what is on the stage: no bare acknowledgements (ok / thanks / 好的), no ellipsis or pronouns pointing at something just shown (那个, it, again, 再...), no bare yes/no, no corrections.")
        if ctx["stage"] == "none" and mode != "reply":
            pass
    parts.append(f"""
# OUTPUT
Write exactly {n} DIFFERENT items. Maximise diversity: vary sentence structure, vocabulary, topic, length within the style, formality, and which words signal the mode (do not start items the same way; do not overuse one trigger word). Never mention labels, modes or "Hi" explicitly unless a real user would. Emoji are rare: at most one item in about twelve, only for casual registers. Return JSON:
{{"items": [{fields}, ...]}}
Originality: every example phrase in the guideline and in the brief above is only an illustration of a PATTERN. Do NOT reuse those sentences or trivial variants of them (no "交房租", "记一下：要不要换工作？", "我明天有什么安排", "删掉刚才那条", "撤销" as the stock example, no "Anna", "Aria", "B2-35", "plan my Saturday"...). Invent fresh specifics: new people, objects, numbers, places, brands, projects, dates. Within one call no two items may share the same opening words.
Every item's label must be correct under the guideline above: re-check each item against the boundary rules before writing it. Quality of labels matters more than novelty.""")
    return [{"role": "system", "content": sys_msg}, {"role": "user", "content": "\n".join(parts)}]


def run_shard(client: Client, shard: dict) -> dict:
    msgs = build_prompt(shard)
    out, usage = client.chat_json(GEN_MODEL, msgs, temperature=1.0, top_p=0.95,
                                  max_tokens=7000, thinking=False)
    items = out.get("items") if isinstance(out, dict) else None
    if not isinstance(items, list) or not items:
        raise LLMError("no items")
    return {"id": shard["id"], "kind": shard["kind"], "mode": shard["mode"], "ctx": shard["ctx"],
            "ctx_none": shard.get("ctx_none"), "style": shard["style"], "items": items,
            "usage": {"p": usage.get("prompt_tokens", 0), "c": usage.get("completion_tokens", 0),
                      "hit": usage.get("prompt_cache_hit_tokens", 0)}}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--per-mode", type=int, default=3500)
    ap.add_argument("--contrast", type=int, default=120)
    ap.add_argument("--concurrency", type=int, default=16)
    ap.add_argument("--modes", default="", help="comma list; empty = all")
    ap.add_argument("--limit", type=int, default=0, help="at most N new shards (smoke test)")
    ap.add_argument("--out", default=str(DATA / "raw" / "gen-v1.jsonl"))
    ap.add_argument("--seed", type=int, default=20261203)
    ap.add_argument("--dry-run", action="store_true", help="print one prompt per mode, no API calls")
    a = ap.parse_args()

    plan = make_plan(a.per_mode, a.contrast, a.seed)
    if a.modes:
        want = set(a.modes.split(","))
        plan = [s for s in plan if s["mode"] in want or (s["kind"] == "contrast" and "reply" in want)]
    if a.dry_run:
        seen = set()
        for s in plan:
            key = (s["kind"], s["mode"])
            if key in seen:
                continue
            seen.add(key)
            print("=" * 100, s["id"], s["kind"], s["mode"])
            print(build_prompt(s)[1]["content"])
        return

    out = Path(a.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    done = set()
    if out.exists():
        for line in out.open():
            try:
                done.add(json.loads(line)["id"])
            except Exception:
                pass
    todo = [s for s in plan if s["id"] not in done]
    # 交错：避免某个 mode 全部堆在最后
    random.Random(1).shuffle(todo)
    if a.limit:
        todo = todo[:a.limit]
    print(f"plan={len(plan)} done={len(done)} todo={len(todo)}", flush=True)

    client = Client()
    lock = threading.Lock()
    t0 = time.time()
    n_ok = n_fail = tp = tc = 0
    fh = out.open("a")
    with ThreadPoolExecutor(max_workers=a.concurrency) as ex:
        futs = {ex.submit(run_shard, client, s): s for s in todo}
        for f in as_completed(futs):
            s = futs[f]
            try:
                r = f.result()
            except Exception as e:  # noqa: BLE001
                n_fail += 1
                print(f"FAIL {s['id']}: {type(e).__name__} {e}", flush=True)
                continue
            with lock:
                fh.write(json.dumps(r, ensure_ascii=False) + "\n")
                fh.flush()
            n_ok += 1
            tp += r["usage"]["p"]
            tc += r["usage"]["c"]
            if n_ok % 25 == 0:
                el = time.time() - t0
                print(f"ok={n_ok} fail={n_fail} elapsed={el:.0f}s rate={n_ok/el:.2f}/s prompt_tok={tp} compl_tok={tc}", flush=True)
    print(f"DONE ok={n_ok} fail={n_fail} elapsed={time.time()-t0:.0f}s prompt_tok={tp} compl_tok={tc}", flush=True)


if __name__ == "__main__":
    main()
