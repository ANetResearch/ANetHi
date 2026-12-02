// Session goldens: runs pi's REAL session/compaction pure functions, sliced out of pi's sources (the files themselves cannot be
// imported without pi's npm dependencies). Slices are taken verbatim; nothing is rewritten. Writes Goldens/session_*.json.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import path from "node:path";

const PI = process.env.PI_ROOT || "/data/projs/anet-ios/refs/pi";
const core = `${PI}/packages/coding-agent/src/core`;
const here = path.dirname(fileURLToPath(import.meta.url));
const outDir = path.join(here, "..", "..", "Packages", "HiKit", "Tests", "HiAgentTests", "Goldens");
mkdirSync(outDir, { recursive: true });

function grab(file, name) {
  const lines = readFileSync(file, "utf8").split("\n");
  const start = lines.findIndex((l) => new RegExp(`^(export )?(async )?(function|const) ${name}\\b`).test(l));
  if (start < 0) throw new Error(`not found: ${name} in ${file}`);
  const isFn = /function/.test(lines[start]);
  let end = start;
  if (isFn) { while (lines[end] !== "}") end++; }
  else { while (!/;\s*$/.test(lines[end])) end++; }
  return lines.slice(start, end + 1).join("\n").replace(/^export /, "");
}
const SM = `${core}/session-manager.ts`, MSG = `${core}/messages.ts`, CMP = `${core}/compaction/compaction.ts`;
const parts = [
  ...["COMPACTION_SUMMARY_PREFIX", "COMPACTION_SUMMARY_SUFFIX", "BRANCH_SUMMARY_PREFIX", "BRANCH_SUMMARY_SUFFIX"].map((n) => grab(MSG, n)),
  ...["createBranchSummaryMessage", "createCompactionSummaryMessage", "createCustomMessage"].map((n) => grab(MSG, n)),
  ...["sessionEntryToContextMessages", "buildEntryIndex", "buildSessionPath", "getSessionContextSettings", "buildContextEntries"].map((n) => grab(SM, n)),
  grab(CMP, "ESTIMATED_IMAGE_CHARS"),
  ...["calculateContextTokens", "getAssistantUsage", "getLastAssistantUsageInfo", "estimateContextTokens", "shouldCompact", "estimateTextAndImageContentChars",
      "estimateTokens", "isCutPointMessage", "isTurnStartMessage", "isTurnStartEntry", "findValidCutPoints", "findTurnStartIndex", "findCutPoint"].map((n) => grab(CMP, n)),
];
const tmp = path.join(here, ".sliced.ts");
writeFileSync(tmp, parts.join("\n\n") + "\nexport { sessionEntryToContextMessages, buildContextEntries, getSessionContextSettings, buildSessionPath, estimateTokens, estimateContextTokens, shouldCompact, findCutPoint };\n");
const pi = await import(pathToFileURL(tmp).href);

const text = (c) => (typeof c === "string" ? c : (c ?? []).filter((b) => b.type === "text").map((b) => b.text).join(""));
function nmsg(m) {
  switch (m.role) {
    case "system": { const o = { role: "system", content: text(m.content) }; if (m.toolsAdded?.length) o.toolsAdded = m.toolsAdded.map((t) => t.name); if (m.toolsRemoved?.length) o.toolsRemoved = m.toolsRemoved.map((t) => t.name); return o; }
    case "user": return { role: "user", text: text(m.content) };
    case "assistant": return { role: "assistant", stopReason: m.stopReason, content: m.content.map((b) => b.type === "text" ? { type: "text", text: b.text } : b.type === "thinking" ? { type: "thinking", thinking: b.thinking } : { type: "toolCall", id: b.id, name: b.name, arguments: b.arguments }) };
    case "toolResult": return { role: "toolResult", toolCallId: m.toolCallId, toolName: m.toolName, isError: m.isError === true, text: text(m.content) };
    case "compactionSummary": return { role: "user", text: pi.COMPACTION_SUMMARY_PREFIX ?? "" };
    default: return { role: m.role };
  }
}
// pi converts summary roles to user text in convertToLlm (messages.ts:189); mirror that here for the roles our port flattens early.
const PREFIX_C = "The conversation history before this point was compacted into the following summary:\n\n<summary>\n", SUFFIX_C = "\n</summary>";
const PREFIX_B = "The following is a summary of a branch that this conversation came back from:\n\n<summary>\n", SUFFIX_B = "</summary>";
function nm(m) {
  if (m.role === "compactionSummary") return { role: "user", text: PREFIX_C + m.summary + SUFFIX_C };
  if (m.role === "branchSummary") return { role: "user", text: PREFIX_B + m.summary + SUFFIX_B };
  if (m.role === "custom") return { role: "custom", customType: m.customType, text: text(m.content) };
  return nmsg(m);
}

let n = 0;
const ts = () => new Date(Date.UTC(2026, 0, 1, 0, 0, n++)).toISOString();
const U = (id, parent, t) => ({ type: "message", id, parentId: parent, timestamp: ts(), message: { role: "user", content: [{ type: "text", text: t }], timestamp: 1 } });
const A = (id, parent, t, calls = [], usage = null) => ({ type: "message", id, parentId: parent, timestamp: ts(), message: { role: "assistant", content: [...(t ? [{ type: "text", text: t }] : []), ...calls.map((c, i) => ({ type: "toolCall", id: `${id}c${i}`, name: c.name, arguments: c.args }))], provider: "faux", model: "m", usage: usage ?? { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } }, stopReason: calls.length ? "toolUse" : "stop", timestamp: 1 } });
const R = (id, parent, callId, t) => ({ type: "message", id, parentId: parent, timestamp: ts(), message: { role: "toolResult", toolCallId: callId, toolName: "echo", content: [{ type: "text", text: t }], isError: false, timestamp: 1 } });
const S = (id, parent, t) => ({ type: "message", id, parentId: parent, timestamp: ts(), message: { role: "system", content: t, timestamp: 1 } });
const long = (c, k) => c.repeat(k);

const linear = [S("s", null, "sys"), U("u1", "s", "hello"), A("a1", "u1", "hi", [{ name: "echo", args: { text: "x" } }]), R("r1", "a1", "a1c0", "echo:x"), A("a2", "r1", "done")];
const branched = [...linear, U("u2", "a2", "second"), A("a3", "u2", "reply"), U("u2b", "a2", "alt second"), A("a3b", "u2b", "alt reply")];
const compacted = [S("s", null, "sys"), U("u1", "s", long("a", 400)), A("a1", "u1", long("b", 400)), U("u2", "a1", long("c", 400)), A("a2", "u2", long("d", 400)), U("u3", "a2", "recent question"), A("a3", "u3", "recent answer"),
  { type: "compaction", id: "c1", parentId: "a3", timestamp: ts(), summary: "SUM1", firstKeptEntryId: "u3", tokensBefore: 900, systemMessage: { role: "system", content: "sys", timestamp: 1 } },
  U("u4", "c1", "after compaction"), A("a4", "u4", "ok")];
const twice = [...compacted, { type: "compaction", id: "c2", parentId: "a4", timestamp: ts(), summary: "SUM2", firstKeptEntryId: "a3", tokensBefore: 500 }, U("u5", "c2", "again")];
const misc = [U("u1", null, "start"), { type: "custom", id: "x1", parentId: "u1", timestamp: ts(), customType: "note", data: { a: 1 } },
  { type: "custom_message", id: "cm1", parentId: "x1", timestamp: ts(), customType: "hi.wake", content: "woke up", display: true },
  { type: "label", id: "l1", parentId: "cm1", timestamp: ts(), targetId: "u1", label: "L" },
  { type: "thinking_level_change", id: "t1", parentId: "l1", timestamp: ts(), thinkingLevel: "high" },
  { type: "model_change", id: "mc1", parentId: "t1", timestamp: ts(), provider: "deepseek", modelId: "deepseek-flash" },
  { type: "branch_summary", id: "b1", parentId: "mc1", timestamp: ts(), fromId: "u1", summary: "BR" }, A("a1", "b1", "last")];

const ctxCases = [
  { name: "linear", entries: linear }, { name: "branched_leaf_alt", entries: branched, leafId: "a3b" }, { name: "branched_leaf_default", entries: branched },
  { name: "compacted", entries: compacted }, { name: "compacted_twice", entries: twice }, { name: "compacted_leaf_before", entries: compacted, leafId: "a3" },
  { name: "misc_entries", entries: misc }, { name: "leaf_unknown_falls_back_to_last", entries: linear, leafId: "nope" },
];
const ctx = ctxCases.map((c) => {
  const leaf = c.leafId;
  const contextEntries = pi.buildContextEntries(c.entries, leaf);
  const messages = contextEntries.flatMap((e, i) => (e.type === "compaction" && i > 0) ? [] : pi.sessionEntryToContextMessages(e)).map(nm);
  const { thinkingLevel, model } = pi.getSessionContextSettings(pi.buildSessionPath(c.entries, leaf));
  return { ...c, expect: { entryIds: contextEntries.map((e) => e.id), messages, thinkingLevel, model } };
});

const cutEntries = (sizes) => { let prev = null; return sizes.map(([role, k], i) => { const id = `m${i}`; const e = role === "u" ? U(id, prev, long("x", k)) : role === "a" ? A(id, prev, long("y", k)) : role === "t" ? R(id, prev, `${prev}c0`, long("z", k)) : A(id, prev, long("y", k), [{ name: "echo", args: { text: "q" } }]); prev = id; return e; }); };
const cutCases = [
  { name: "plain_turns", sizes: [["u", 400], ["a", 400], ["u", 400], ["a", 400], ["u", 400], ["a", 400]], keep: 500 },
  { name: "keep_everything", sizes: [["u", 40], ["a", 40], ["u", 40]], keep: 100000 },
  { name: "split_turn_assistant_cut", sizes: [["u", 100], ["a", 4000], ["c", 100], ["t", 4000], ["a", 4000]], keep: 1500 },
  { name: "trailing_tool_results_exceed_budget", sizes: [["u", 100], ["c", 100], ["t", 8000], ["t", 8000]], keep: 1000 },
  { name: "single_message", sizes: [["u", 100]], keep: 10 },
];
const cuts = cutCases.map((c) => { const entries = cutEntries(c.sizes); return { name: c.name, entries, keep: c.keep, expect: pi.findCutPoint(entries, 0, entries.length, c.keep) }; });

const estMsgs = [
  { role: "user", content: [{ type: "text", text: "hello world" }], timestamp: 1 }, { role: "user", content: "plain string", timestamp: 1 },
  { role: "assistant", content: [{ type: "text", text: "abcd" }, { type: "thinking", thinking: "xyz" }, { type: "toolCall", id: "1", name: "echo", arguments: { text: "hi", n: 2 } }], stopReason: "toolUse", provider: "p", model: "m", usage: {}, timestamp: 1 },
  { role: "toolResult", toolCallId: "1", toolName: "echo", content: [{ type: "text", text: "twelve chars" }, { type: "image", data: "", mimeType: "image/png" }], isError: false, timestamp: 1 },
  { role: "system", content: "prompt", sections: { a: "sec" }, toolsAdded: [{ name: "echo", description: "d", parameters: { type: "object" } }], timestamp: 1 },
  { role: "custom", customType: "x", content: [{ type: "text", text: "custom text!" }], display: true, timestamp: 1 },
];
const estimates = estMsgs.map((m) => ({ message: m, tokens: pi.estimateTokens(m) }));
const should = [[1000, 2000, 500], [1500, 2000, 500], [1501, 2000, 500], [0, 100, 100]].map(([t, w, r]) => ({ contextTokens: t, window: w, reserve: r, expect: pi.shouldCompact(t, w, { enabled: true, reserveTokens: r, keepRecentTokens: 1 }) }));
const usageCtx = (() => {
  const full = { input: 100, output: 20, cacheRead: 0, cacheWrite: 0, totalTokens: 120, cost: {} };
  const messages = [{ role: "user", content: "aaaa", timestamp: 1 }, { role: "assistant", content: [{ type: "text", text: "bb" }], usage: full, stopReason: "stop", provider: "p", model: "m", timestamp: 1 }, { role: "user", content: "cccccccc", timestamp: 1 }];
  return { messages, expect: pi.estimateContextTokens(messages) };
})();

writeFileSync(path.join(outDir, "session_pure.json"), JSON.stringify({ name: "session_pure", ctx, cuts, estimates, should, usageCtx }, null, 2) + "\n");
import { unlinkSync } from "node:fs"; unlinkSync(tmp);
console.log("wrote session_pure.json", ctx.length, "ctx", cuts.length, "cuts");
