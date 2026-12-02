// Scenario definitions. Each one is replayed by pi's real agent loop (gen.mjs, writes Goldens/*.json) and by the Swift port
// (HiAgentCoreTests/AgentLoopGoldenTests). The `input` object is copied verbatim into the golden, so the Swift side reads it from there.
//
// script step: { blocks: [{text}|{thinking}|{toolCall:{name,args,id?}}|{rawToolCall:{name,argsText}}], stop?: "length" } | { error: "msg" } | { abort: true }
// tools (DSL): echo{text} -> "echo:<text>" ; term{text} -> "term:<text>" with terminate ; noterm{text} -> "noterm:<text>" ;
//              fail{} -> throws "boom" ; waitAbort{} -> aborts the run, then throws "aborted"
// steering / followUps: array indexed by poll number (the n-th call of getSteeringMessages / getFollowUpMessages) -> list of user texts
// prepareNextTurn: { atCall, keepLast, summary } -> context := [first message] + user(summary) + last keepLast messages
export const scenarios = [
  {
    name: "text_only",
    input: { prompt: "hello", tools: ["echo"], script: [{ blocks: [{ text: "hi there" }] }] },
  },
  {
    name: "one_tool_call",
    input: { prompt: "say a", tools: ["echo"], script: [
      { blocks: [{ toolCall: { name: "echo", args: { text: "a" } } }] },
      { blocks: [{ text: "done: echo:a" }] },
    ] },
  },
  {
    name: "two_sequential_calls",
    input: { prompt: "say a and b", tools: ["echo"], script: [
      { blocks: [{ toolCall: { name: "echo", args: { text: "a" } } }, { toolCall: { name: "echo", args: { text: "b" } } }] },
      { blocks: [{ text: "both done" }] },
    ] },
  },
  {
    name: "unknown_tool_and_bad_args",
    input: { prompt: "go", tools: ["echo"], script: [
      { blocks: [{ toolCall: { name: "nope", args: {} } }, { toolCall: { name: "echo", args: { text: 5 } } }, { toolCall: { name: "echo", args: {} } }, { rawToolCall: { name: "echo", argsText: "{oops" } }] },
      { blocks: [{ text: "recovered" }] },
    ] },
  },
  {
    name: "length_truncation",
    input: { prompt: "long", tools: ["echo"], script: [
      { blocks: [{ text: "partial" }, { toolCall: { name: "echo", args: { text: "x" } } }, { toolCall: { name: "echo", args: { text: "y" } } }], stop: "length" },
      { blocks: [{ text: "retry ok" }] },
    ] },
  },
  {
    name: "abort_during_tool",
    input: { prompt: "wait", tools: ["waitAbort", "echo"], script: [
      { blocks: [{ toolCall: { name: "waitAbort", args: {} } }, { toolCall: { name: "echo", args: { text: "late" } } }] },
      { blocks: [{ text: "never used" }] },
    ] },
  },
  {
    name: "steering_mid_run",
    input: { prompt: "first", tools: ["echo"], steering: [[], ["change course"], []], script: [
      { blocks: [{ toolCall: { name: "echo", args: { text: "a" } } }] },
      { blocks: [{ text: "ack steer" }] },
    ] },
  },
  {
    name: "follow_up",
    input: { prompt: "first", tools: ["echo"], followUps: [["and then this"], []], script: [
      { blocks: [{ text: "one" }] },
      { blocks: [{ text: "two" }] },
    ] },
  },
  {
    name: "terminate_all",
    input: { prompt: "end it", tools: ["term"], script: [
      { blocks: [{ toolCall: { name: "term", args: { text: "a" } } }, { toolCall: { name: "term", args: { text: "b" } } }] },
      { blocks: [{ text: "must not be requested" }] },
    ] },
  },
  {
    name: "terminate_mixed_continues",
    input: { prompt: "mix", tools: ["term", "noterm"], script: [
      { blocks: [{ toolCall: { name: "term", args: { text: "a" } } }, { toolCall: { name: "noterm", args: { text: "b" } } }] },
      { blocks: [{ text: "continued" }] },
    ] },
  },
  {
    name: "prepare_next_turn_compaction",
    input: { prompt: "work", tools: ["echo"], prepareNextTurn: { atCall: 1, keepLast: 2, summary: "SUMMARY" }, script: [
      { blocks: [{ toolCall: { name: "echo", args: { text: "a" } } }] },
      { blocks: [{ toolCall: { name: "echo", args: { text: "b" } } }] },
      { blocks: [{ text: "after compaction" }] },
    ] },
  },
  {
    name: "provider_error",
    input: { prompt: "x", tools: ["echo"], script: [{ error: "upstream 500" }] },
  },
  {
    name: "undeclared_tool_is_announced",
    input: { prompt: "x", tools: ["echo", "noterm"], undeclared: ["noterm"], script: [
      { blocks: [{ toolCall: { name: "noterm", args: { text: "q" } } }] },
      { blocks: [{ text: "ok" }] },
    ] },
  },
];
