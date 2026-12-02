// Generates tools/pi-golden/Goldens/*.json by driving pi's real agent loop (packages/agent/src/agent-loop.ts) with a scripted stream function.
// Dev box only; never run in the app or CI. Usage: node --experimental-strip-types --no-warnings --import ./register.mjs gen.mjs
import { mkdirSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { scenarios } from "./scenarios.mjs";

const PI = process.env.PI_ROOT || "/data/projs/anet-ios/refs/pi";
const { runAgentLoop } = await import(`${PI}/packages/agent/src/agent-loop.ts`);
const ai = await import("@earendil-works/pi-ai");

const here = path.dirname(fileURLToPath(import.meta.url));
const outDir = path.join(here, "..", "..", "Packages", "HiKit", "Tests", "HiAgentCoreTests", "Goldens");
mkdirSync(outDir, { recursive: true });

const MODEL = { id: "faux-1", name: "faux", api: "faux", provider: "faux", baseUrl: "", reasoning: false, input: ["text"], contextWindow: 100000, maxTokens: 4096 };
const USAGE = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } };
const text = (c) => (typeof c === "string" ? c : (c ?? []).filter((b) => b.type === "text").map((b) => b.text).join(""));

function nmsg(m, partial = false) {
  switch (m.role) {
    case "system": {
      const o = { role: "system", content: text(m.content) };
      if (m.toolsAdded?.length) o.toolsAdded = m.toolsAdded.map((t) => t.name);
      if (m.toolsRemoved?.length) o.toolsRemoved = m.toolsRemoved.map((t) => t.name);
      return o;
    }
    case "user": return { role: "user", text: text(m.content) };
    case "assistant": {
      const o = { role: "assistant", content: m.content.map((b) => b.type === "text" ? { type: "text", text: b.text } : b.type === "thinking" ? { type: "thinking", thinking: b.thinking } : { type: "toolCall", id: b.id, name: b.name, arguments: b.arguments }) };
      if (!partial) { o.stopReason = m.stopReason; if (m.errorMessage) o.errorMessage = m.errorMessage; }
      return o;
    }
    case "toolResult": return { role: "toolResult", toolCallId: m.toolCallId, toolName: m.toolName, isError: m.isError === true, text: text(m.content) };
    default: return { role: m.role };
  }
}

function nevent(e) {
  switch (e.type) {
    case "agent_start": case "turn_start": return { type: e.type };
    case "agent_end": return { type: e.type, messages: e.messages.map((m) => nmsg(m)) };
    case "turn_end": return { type: e.type, message: nmsg(e.message), toolResults: e.toolResults.map((m) => nmsg(m)) };
    case "message_start": case "message_end": return { type: e.type, message: nmsg(e.message, e.type === "message_start" && e.message.role === "assistant") };
    case "message_update": {
      const a = e.assistantMessageEvent;
      const o = { type: e.type, event: a.type, contentIndex: a.contentIndex };
      if (a.type === "text_delta" || a.type === "thinking_delta") o.delta = a.delta;
      return o;
    }
    case "tool_execution_start": return { type: e.type, toolCallId: e.toolCallId, toolName: e.toolName, args: e.args };
    case "tool_execution_end": return { type: e.type, toolCallId: e.toolCallId, toolName: e.toolName, isError: e.isError, text: text(e.result.content) };
    default: return null;
  }
}

const objSchema = (props, required) => ({ type: "object", properties: props, required, additionalProperties: false });
function makeTools(names, ctl) {
  const all = {
    echo: { name: "echo", label: "echo", description: "echo text", parameters: objSchema({ text: { type: "string" } }, ["text"]),
      execute: async (_id, p) => ({ content: [{ type: "text", text: "echo:" + p.text }], details: {} }) },
    term: { name: "term", label: "term", description: "terminating", parameters: objSchema({ text: { type: "string" } }, ["text"]),
      execute: async (_id, p) => ({ content: [{ type: "text", text: "term:" + p.text }], details: {}, terminate: true }) },
    noterm: { name: "noterm", label: "noterm", description: "not terminating", parameters: objSchema({ text: { type: "string" } }, ["text"]),
      execute: async (_id, p) => ({ content: [{ type: "text", text: "noterm:" + p.text }], details: {} }) },
    fail: { name: "fail", label: "fail", description: "always fails", parameters: objSchema({}, []),
      execute: async () => { throw new Error("boom"); } },
    waitAbort: { name: "waitAbort", label: "waitAbort", description: "aborts the run then waits", parameters: objSchema({}, []),
      execute: async (_id, _p, signal) => { ctl.abort(); if (!signal.aborted) await new Promise((r) => signal.addEventListener("abort", r)); throw new Error("aborted"); } },
  };
  return names.map((n) => all[n]);
}

function userMsg(t) { return { role: "user", content: [{ type: "text", text: t }], timestamp: Date.now() }; }

function makeStreamFn(script, requests) {
  let idx = 0, calls = 0;
  return async (model, context, options) => {
    requests.push(context.messages.map((m) => nmsg(m)));
    const stream = ai.createAssistantMessageEventStream();
    const base = { role: "assistant", content: [], api: "faux", provider: "faux", model: model.id, usage: USAGE, stopReason: "stop", timestamp: Date.now() };
    const fail = (reason, msg) => { const m = { ...base, stopReason: reason, errorMessage: msg }; stream.push({ type: "error", reason, error: m }); stream.end(); return stream; };
    if (options.signal?.aborted) return fail("aborted", "Request was aborted");
    const step = script[idx++];
    if (!step) return fail("error", "FauxProvider: no scripted response left");
    if (step.abort) return fail("aborted", "Request was aborted");
    if (step.error) return fail("error", step.error);
    let msg = { ...base, content: [] };
    stream.push({ type: "start", partial: structuredClone(msg) });
    let hasTool = false;
    step.blocks.forEach((b, i) => {
      if (b.text !== undefined) {
        msg.content.push({ type: "text", text: "" }); stream.push({ type: "text_start", contentIndex: i, partial: structuredClone(msg) });
        msg.content[i].text = b.text; stream.push({ type: "text_delta", contentIndex: i, delta: b.text, partial: structuredClone(msg) });
        stream.push({ type: "text_end", contentIndex: i, content: b.text, partial: structuredClone(msg) });
      } else if (b.thinking !== undefined) {
        msg.content.push({ type: "thinking", thinking: "" }); stream.push({ type: "thinking_start", contentIndex: i, partial: structuredClone(msg) });
        msg.content[i].thinking = b.thinking; stream.push({ type: "thinking_delta", contentIndex: i, delta: b.thinking, partial: structuredClone(msg) });
        stream.push({ type: "thinking_end", contentIndex: i, content: b.thinking, partial: structuredClone(msg) });
      } else {
        hasTool = true;
        const raw = b.rawToolCall;
        const t = b.toolCall ?? raw;
        const call = raw
          ? { type: "toolCall", id: t.id ?? `call_${++calls}`, name: t.name, arguments: {}, argumentsError: raw.argsText }
          : { type: "toolCall", id: t.id ?? `call_${++calls}`, name: t.name, arguments: t.args };
        msg.content.push({ type: "toolCall", id: call.id, name: call.name, arguments: {} });
        stream.push({ type: "toolcall_start", contentIndex: i, partial: structuredClone(msg) });
        stream.push({ type: "toolcall_delta", contentIndex: i, delta: raw ? raw.argsText : JSON.stringify(t.args), partial: structuredClone(msg) });
        msg.content[i] = call;
        stream.push({ type: "toolcall_end", contentIndex: i, toolCall: call, partial: structuredClone(msg) });
      }
    });
    const reason = step.stop ?? (hasTool ? "toolUse" : "stop");
    msg.stopReason = reason;
    stream.push({ type: "done", reason, message: structuredClone(msg) });
    stream.end();
    return stream;
  };
}

async function runScenario(sc) {
  const inp = sc.input;
  const ac = new AbortController();
  const ctl = { abort: () => ac.abort() };
  const allTools = makeTools(inp.tools, ctl);
  const undeclared = new Set(inp.undeclared ?? []);
  const declared = allTools.filter((t) => !undeclared.has(t.name));
  const sys = ai.createInitialSystemMessage("You are a test.", declared.map(ai.toToolDeclaration));
  const events = [], requests = [];
  let steerPoll = 0, followPoll = 0, ntCall = 0;
  const config = {
    model: MODEL,
    toolExecution: "sequential",
    convertToLlm: (ms) => ms.filter((m) => ["system", "user", "assistant", "toolResult"].includes(m.role)),
    getSteeringMessages: async () => (inp.steering?.[steerPoll++] ?? []).map(userMsg),
    getFollowUpMessages: async () => (inp.followUps?.[followPoll++] ?? []).map(userMsg),
    prepareNextTurn: inp.prepareNextTurn ? async (turn) => {
      const k = ntCall++;
      if (k !== inp.prepareNextTurn.atCall) return undefined;
      const ms = turn.context.messages;
      const kept = ms.slice(Math.max(1, ms.length - inp.prepareNextTurn.keepLast));
      return { context: { ...turn.context, messages: [ms[0], userMsg(inp.prepareNextTurn.summary), ...kept] } };
    } : undefined,
  };
  const emit = async (e) => { const n = nevent(e); if (n) events.push(n); };
  const context = { messages: sys ? [sys] : [], tools: allTools };
  await runAgentLoop([userMsg(inp.prompt)], context, config, emit, ac.signal, makeStreamFn(inp.script, requests));
  // session entries as pi's agent session appends them: one `message` entry per message_end, chained by parentId
  const entries = [];
  let parent = null;
  for (const e of events) if (e.type === "message_end") { const id = `e${entries.length + 1}`; entries.push({ type: "message", id, parentId: parent, message: e.message }); parent = id; }
  return { name: sc.name, input: sc.input, events, requests, entries };
}

for (const sc of scenarios) {
  const g = await runScenario(sc);
  writeFileSync(path.join(outDir, `${sc.name}.json`), JSON.stringify(g, null, 2) + "\n");
  console.log("wrote", sc.name, g.events.length, "events");
}
