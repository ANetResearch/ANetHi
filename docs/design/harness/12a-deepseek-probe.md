# 12a - DeepSeek probe (R5), run 2026-12-02 on the dev box

Method: five to seven tiny requests (max_tokens 40..300) against `https://api.deepseek.com/chat/completions`, key read from
`~/.config/anethi/secrets.env` into the process environment and passed to curl through a stdin config, never printed or logged.
Models tried: `deepseek-flash` (the default) and `deepseek-v4-pro` (one hello). The recorded stream of probe 1 is the fixture
`Packages/HiKit/Tests/HiAgentTests/Fixtures/deepseek-toolcalls.sse` (no key or personal data in it).

## Findings

| Question | Answer | Consequence for `DeepSeekProvider` |
|---|---|---|
| Tool calling in a stream | Works. `delta.tool_calls[i]` carries `index`; the first chunk has `id`, `type:"function"`, `function.name`, `arguments:""`; later chunks append `function.arguments` text | Accumulate per `index`, as Doc12 s9.2 says |
| Parallel tool calls | Yes: two calls (`index` 0 and 1) in one assistant turn, each with its own `call_NN_...` id | Sequential execution stays our choice; parsing handles N calls |
| Stream shape | First chunk `delta:{role:"assistant",content:null,reasoning_content:""}`; text chunks have `content` with `reasoning_content:null`; final chunk has `finish_reason:"tool_calls"` (or `stop`/`length`), `delta.content:""` and the `usage` object; then `data: [DONE]` | `usage` appears in the SAME chunk as the finish reason (not a separate empty-choices chunk); the parser must read `usage` from any chunk that has a non-null one |
| Usage fields | `prompt_tokens`, `completion_tokens`, `total_tokens`, `prompt_tokens_details.cached_tokens`, `completion_tokens_details.reasoning_tokens`, plus DeepSeek's own `prompt_cache_hit_tokens` and `prompt_cache_miss_tokens` | `Usage.cacheRead = prompt_cache_hit_tokens ?? prompt_tokens_details.cached_tokens`; `input = prompt_tokens - cacheRead`; `reasoning = completion_tokens_details.reasoning_tokens` |
| Is thinking on by default for `deepseek-flash` | Yes in the non-stream probes (`reasoning_tokens` 22 and 33, `reasoning_content` present). In the stream probe the model made tool calls with an empty `reasoning_content` | Always send `thinking` explicitly |
| Replaying an assistant message that has `tool_calls` without `reasoning_content`, thinking default (on) | **HTTP 400**: "The `reasoning_content` in the thinking mode must be passed back to the API." | Confirms Doc12 s9.2: every replayed assistant message carries `reasoning_content` |
| Same with `reasoning_content:""` | HTTP 200 | An empty string is enough when no thinking text was stored |
| Same with `thinking:{"type":"disabled"}` and no field | HTTP 200 | Not needed when thinking is off, but sending `""` is harmless, so the provider always sends it |
| `thinking:{"type":"enabled"}` explicit with `reasoning_content:""` | HTTP 200 | OK |
| Mid-conversation `system` message on `deepseek-flash` | **Accepted** (HTTP 200) and obeyed ("BYE." in uppercase) | Doc12 s9.3 assumed flash rejects it per the pi catalog; the live probe says it does not. We still fold it into the next user message by default (one code path for both models, cache-stable), recorded as a deviation, and the provider keeps a `ModelCompat.midSystem` flag so it can be switched on |
| Assistant message without the `reasoning_content` key and without tool calls (plain text) | Accepted (HTTP 200) | Informational |
| `deepseek-v4-pro` | Reachable, answered "Hi!" | Used only through `prepareRequest` |
| Strict mode (`strict:true` in tool schemas) | Not probed (we do not send it) | `supportsStrictMode` is not used; arguments are validated locally |

## Not settled by the probe

- Prefix-cache hit counts across two real turns (needs a >1k-token prefix, not worth the spend).
- Behaviour of `tool_choice:"required"`; we use `auto`.
- Whether `reasoning_content` from earlier turns is ignored by the server when thinking is disabled (we send it anyway).
