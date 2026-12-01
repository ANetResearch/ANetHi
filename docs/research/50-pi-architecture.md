# 50 · pi 架构深读（对 ANet Hi 的借鉴与可移植性）

日期：2026-12-01
对象：`https://github.com/earendil-works/pi`（MIT，commit `a68fa7b`，本地浅克隆于 `refs/pi`，版本 1.7.0）
范围：只读源码与文档；未执行任何脚本，未 `npm install`。
引用格式：`路径:行号`，路径均相对 `refs/pi/`。
产品决策来源：产品负责人"这套核心采用 pi，参考设计思路，支持用户 trigger 切换释放的权限和信任程度"；回答模型由我们提供，缺省 DeepSeek（`deepseek-flash`，`https://api.deepseek.com`）。

> 凭据说明：本文不记录任何 API token。DeepSeek 的 key 只放 iOS Keychain（见 §11），不进仓库、不进文档。

---

## 0. 结论先行

1. **"采用 pi 作核心"在 iOS 上不能是整包搬运，应当是"采用它的分层与协议，按层决定复用 TS 还是重写 Swift"。** pi 自己把包拆成了三种可移植性的层：纯 TS 的（`pi-schema`、`pi-telemetry`、`pi-agent-core`、`pi-ai` 的 API 层、`pi-codemode`、`pi-durable` 核心），Node 绑定的（`coding-agent`、`tui`、`chord` 大部分、`env`、`evals`），以及两者之间的适配口（`ExecutionEnv`、`SqliteDatabase`、`FileSystem` 接口）。仓库自带的 `check:browser-smoke`（`scripts/check-browser-smoke.mjs:1-140`）持续验证 ai / agent / durable 可打进 `platform: "browser"` 的 bundle，并显式断言 durable 的 `env/node.ts`、`storage/*/node.ts` 不在其中。这是"能跑在 JavaScriptCore 里"的最强证据。
2. **pi 没有内置的权限等级。** `docs/security.md` 明说"Pi 不会在每次工具调用前请求批准""没有内置沙箱"。它只提供 **三个钩子点**：`project_trust`（项目资源能否加载）、`tool_call`（能否阻止/改参数）、工具 `annotations`（`readOnlyHint` 等 MCP 提示）。所有"权限等级"都是用这些钩子在扩展里自己搭的（`examples/extensions/permission-gate.ts`、`protected-paths.ts`、`plan-mode/`、`preset.ts`）。**所以 ANet Hi 的"用户 trigger 切换释放的权限与信任程度"要我们自己设计，pi 给的是插入点而不是方案。**
3. **pi 的单代理循环（`agent-loop.ts`）干净、无 Node 依赖、只有 952 行**，是最值得直接移植的部分；`beforeToolCall`/`afterToolCall`、steering/follow-up 队列、`terminate` 提示都能原样映射到 Activity 的"需要你批准"。
4. **DeepSeek 在 pi 的目录里是一等公民**，`deepseek-flash`、`deepseek-v4-pro` 都有现成定义，含必须回放 `reasoning_content` 的兼容开关。我们不需要 pi 的 provider 层也能对接，但**必须照抄这些 compat 细节**（§3.5）。
5. **pi-durable 的 `beforeTool` 返回 `{ sleep: { signals } }` 把调用挂起直到人批准** 的设计，几乎就是 ANet Hi "Activity · Needs your attention" 的后端模型（§7.3）。

---

## 1. Monorepo 包地图与依赖图

### 1.1 目录

根 `package.json` 声明 npm workspaces：`packages/*`、`apps/*` 及三个示例子包。构建顺序（决定依赖方向）写在根 `package.json` 的 `build` 脚本：`telemetry → schema → chord → tui → codemode → mcp → ai → durable → env → agent → coding-agent`。

```
packages/
  telemetry   厂商中立的 span / metric 契约
  schema      无 eval 的 JSON Schema 构建器 + 校验器
  codemode    QuickJS(WASM) 沙箱：模型写的 JS 只能调注入的工具
  mcp         独立 MCP 客户端
  ai          统一 LLM API（pi-ai）
  agent       通用代理循环（pi-agent-core）
  tui         终端 UI 库
  chord       跨进程"对象运行时"（contracts / documents / store / links / 插件热更）
  durable     可恢复的会话/任务/文档运行时（实验性）
  env         远程执行环境：SSH + Rust 守护进程
  coding-agent  pi CLI（read/bash/edit/write + 会话 + 扩展 + RPC/JSON/SDK）
  evals       行为评测
apps/
  p2          自托管 Pi Durable Web UI（"原型，即将废弃"）  apps/p2/README.md:3-5
  p3          "One Pi per person"：每人一个服务器 + 每会话一个 worker   apps/p3/README.md:3-5
  p4          p3 的干净重写，目标 API 在 docs/target-api.md   apps/p4/README.md:3-8
  p2-mac / p3-mac / p3-windows   原生壳 + WebView 显示 Pi 的页面
```

### 1.2 依赖图（来自各包 `package.json` 的 `dependencies`）

```
schema ─────────────┬──────────────┐
telemetry ──────────┤              │
                    ▼              ▼
                   ai ◄────── chord ◄───────┐
                    ▲           ▲            │
         agent ─────┤           │            │
           ▲        │       durable ◄── codemode
           │        │           ▲
 coding-agent ──────┴───────────┼── mcp, tui, codemode
                                │
                               env (chord + durable)
 evals → ai + coding-agent
```

- `agent` 只依赖 `ai` 与 `schema`（`packages/agent/package.json`）。
- `ai` 依赖 `schema`、`telemetry`，外加三方 SDK：`openai`、`@anthropic-ai/sdk`、`@google/genai`、`@aws-sdk/*`、`partial-json`、`http(s)-proxy-agent`（`packages/ai/package.json:81-93`）。
- `durable` 依赖 `chord`、`ai`、`codemode`、`images`、`schema`、`telemetry`。
- `coding-agent` 汇总 `agent`、`ai`、`codemode`、`mcp`、`tui`。
- `mcp` **不依赖任何其他 pi 包，也不依赖官方 MCP SDK**（`packages/mcp/README.md:3`）。`codemode` 也"没有 pi 依赖"（`packages/codemode/README.md:5`）。

### 1.3 值得注意的工程纪律

- `scripts/check-entry-graphs.mjs:1-60`：给每个包的 `exports` 入口设"值导入图预算"（`maxFiles` / `forbid`），防止"导入一个纯函数拖进 37 MB 模块图"。这是**移动端 bundle 体积治理**的现成做法，我们的 JS bundle 要照做。
- `AGENTS.md`：只用"可擦除的 TypeScript 语法"（无 enum、namespace、参数属性），可被 Node strip-only 模式直接执行。对 JSC 也意味着构建链极简。
- 严格 `check:pinned-deps`、`--ignore-scripts` 安装，供应链策略保守。

---

## 2. pi-ai：统一 LLM API

### 2.1 消息 / 内容模型（`packages/ai/src/types.ts`）

| 类型 | 位置 | 要点 |
|---|---|---|
| `Message = System \| User \| Assistant \| ToolResult` | `types.ts:687` | 四种 role；**`SystemMessage` 可出现在会话中途**（`types.ts:589`），携带 `sections`（按名字增量替换的提示段，`null` 删除）、`toolsAdded`、`toolsRemoved`。提示与工具清单因此是**对话记录的一部分**，重放即得当前状态，没有独立的"提示状态"。 |
| `UserMessage.content` | `types.ts:607` | `string \| (TextContent \| ImageContent)[]` |
| `AssistantMessage.content` | `types.ts:613` | `(TextContent \| ThinkingContent \| ToolCall)[]`；同时记录 `api/provider/model/responseId/usage/stopReason/thinkingLevel/durationMs`，即**每条回复自带"谁答的、花多少"** |
| `ThinkingContent` | `types.ts:450` | `thinkingSignature` 保存 provider 的不透明重放数据；`redacted` 标记被安全过滤的推理 |
| `ToolCall` | `types.ts:466` | `{id,name,arguments: JsonObject}`；`argumentsError` 在模型给出非法 JSON 时设置，参数置 `{}`，校验阶段直接失败 |
| `ToolResultMessage` | `types.ts:668` | `content`（文本/图片）、`details`（给 UI 的结构化数据，不发给模型）、`isError`、`nestedCalls`（codemode 内部嵌套调用记录） |
| `StopReason` | `types.ts:517` | `pending/stop/length/toolUse/error/aborted/deferred` |
| `Usage` | `types.ts:481` | input/output/cacheRead/cacheWrite/reasoning + 按目录价格算好的 `cost` |

设计要点：`details` 与 `content` 分离（UI 与模型各取所需）；`stopReason:"length"` 被单独对待（见 §4.2）。

### 2.2 工具声明

`Tool { name, description, parameters }`（`types.ts:804`），`parameters` 就是 **任意 JSON Schema 对象**。参数校验在 `utils/validation.ts:1-69`：

- 每个 schema 用 `WeakMap` 缓存一个编译好的校验器（`validation.ts:6-19`）。
- `coerce: true`：模型常把数字发成 `"42"`、把单值发成数组、把省略的可选项发成 `null`，校验前先容错转换（`validation.ts:40-47`）。
- 错误信息回喂给模型：`Validation failed for tool "x":\n  - edits.0.oldText: ...\n\nReceived arguments:...`（`validation.ts:62-66`）。让模型自我纠错。

### 2.3 流式事件协议

`AssistantMessageEvent`（`types.ts:856-872`）：`start` → 每个内容块 `text_|thinking_|toolcall_` × `start/delta/end`，带 `contentIndex` → `done{reason,message}` 或 `error{reason,error}`。规则：

- `start` 必须先于任何 update；`done`/`error` 终止（`types.ts:841-855` 注释）。
- `*_end` 里的内容是权威值，客户端应以它覆盖增量拼接的结果。
- `toolcall_delta` 的 `delta` 是 JSON 片段，用 `partial-json` 与 `ToolCallArgumentsStream`（`utils/streaming-json.ts`）增量解析。
- 事件流对象是 `AssistantMessageEventStream`（`utils/event-stream.ts:1-135`）：自己实现的 FIFO 队列 + `AsyncIterable` + `result()` Promise，**零依赖**。
- JSON/RPC 线上版为省带宽**去掉 `partial` 快照**，只传 delta（`docs/json.md` "Reconstruct streaming messages"）。

### 2.4 Provider / Model 抽象

- `Api`（线协议种类）与 `Provider`（谁家）分离：`KnownApi` 含 `openai-completions`、`openai-responses`、`anthropic-messages`、`google-generative-ai`、`bedrock-converse-stream`、`mistral-conversations` 等（`types.ts:66-78`）。
- `Model<TApi>`（`types.ts:889`）：`id, api, provider, baseUrl, input[], cost, contextWindow, maxTokens, reasoning, thinkingLevelMap, compat, samplingParams…`。`compat` 的类型随 `api` 变（`types.ts:900-915` 条件类型）。
- `createProvider({id,name,baseUrl,auth,models,api})`（`models.ts:1108`）：一个 provider = 一组 model + 一个流实现 + 认证。
- `Context { systemPrompt?, messages, tools? }`（`types.ts:821`）是公开输入；`normalizeContext()` 把 `systemPrompt/tools` 折成首条 `SystemMessage` 后才进 provider（`TranscriptContext`，`types.ts:835`）。
- 跨 provider 交接：`api/transform-messages.ts`（把 A 家的 thinking/签名转换成 B 家能吃的形态），README "Cross-Provider Handoffs"。
- 目录由 `catalog/` 下的 `defineProvider` 声明式定义，经 `generate.ts` 生成 `models.generated.ts` 和 `providers/data/*.json`；**生成文件禁止手改**（`AGENTS.md`）。

### 2.5 OpenAI 兼容端点（DeepSeek）怎么配

**pi 已内置 DeepSeek。**

```ts
// packages/ai/src/providers/deepseek.ts
createProvider({
  id: "deepseek", name: "DeepSeek",
  baseUrl: "https://api.deepseek.com",
  auth: { apiKey: envApiKeyAuth("DeepSeek API key", ["DEEPSEEK_API_KEY"]) },
  models: Object.values(DEEPSEEK_MODELS),
  api: openAICompletionsApi(),          // 即 OpenAI Chat Completions 协议
})
```

模型定义在 `catalog/providers/deepseek.ts`：

| id | 名称 | 输入 | 价格 USD/百万 token（in / out / cacheRead） | 上下文 | 最大输出 |
|---|---|---|---|---|---|
| `deepseek-flash` | DeepSeek V4.1 Flash | text, image | 0.3 / 1.2 / 0.006 | 1,000,000 | 384,000 |
| `deepseek-v4-pro` | DeepSeek V4 Pro | text | 1.32 / 3.96 / 0.044 | 1,000,000 | 384,000 |

与我们产品决策的两个模型 id **完全一致**。我们需要照抄的 **compat** 细节（`catalog/providers/deepseek.ts` 的 `compat` 与 `catalog/families/deepseek.ts`）：

| 开关 | 值 | 含义 |
|---|---|---|
| `thinkingFormat` | `"deepseek"` | 推理开关走 DeepSeek 自己的格式（`api/openai-completions.ts:851`），不是 `reasoning_effort` |
| `requiresReasoningContentOnAssistantMessages` | `true` | **回放历史 assistant 消息时必须带 `reasoning_content` 字段（空串也要）**（`openai-completions.ts:1303`, 定义 `providers/compat-schema.ts:260` 附近） |
| `maxTokensField` | `"max_tokens"` | 不是 `max_completion_tokens` |
| `supportsStore` | `false` | 不发 `store` |
| `supportsStrictMode` | `true` | 工具 schema 可用 strict |
| `thinkingLevelMap`（flash） | `high→high, max→max, low→low, minimal/medium→null` | 不支持的档位为 `null` |
| 流式用量 | `supportsUsageInStreaming` 缺省 true | 请求 `stream_options.include_usage` |

HTTP 实现：`api/openai-completions.ts` 用官方 `openai` npm SDK，**并注入 `fetch`**（`openai-completions.ts:710-716`：`new OpenAI({apiKey, baseURL: model.baseUrl, dangerouslyAllowBrowser: true, fetch, defaultHeaders})`）。`dangerouslyAllowBrowser: true` 说明它按浏览器环境设计过。

> 对 ANet Hi：Chat Completions + SSE 的子集很小（POST `/chat/completions`，`stream:true`，逐行解析 `data: {...}`，处理 `delta.content / delta.reasoning_content / delta.tool_calls[index]`，末帧 `usage`）。**用 Swift `URLSession.bytes` 直接实现比搬 `openai` SDK 更稳**，再对齐上表 compat。

### 2.6 认证与凭据

`auth/`：`envApiKeyAuth`（Node 读环境变量）、`CredentialStore`（浏览器可注入 localStorage 实现，README "Browser Usage"）。`getProviderEnvValue`（`utils/provider-env.ts:42-48`）对 `process` 做 `typeof` 守卫。README 对浏览器暴露 key 的警告原文：前端持 key 危险，应走后端代理。**我们的"回答模型由我们提供"意味着：不要把团队 key 打进 App**，见 §11。

### 2.7 其他

- **Faux provider**（`providers/faux.ts`）：测试用假模型，套件 `coding-agent/test/suite/harness.ts` 全靠它，不烧真 token。**我们应有同款，用于 UI 与 Activity 流程自动化测试。**
- **Classifier API / Images API**（`ClassifierModel`、`ImageModel`，`types.ts:927-940`）：一次性结构化分类（choice/score/bool）。**对 ANet Hi 的"零决策自动分类采集内容"很贴**。
- **缓存**：`cache-warming.ts`、`openai-prompt-cache.ts`、`promptCache` 元数据；与我们 CLAUDE.md 里"缓存命中"同类思路。
- **Telemetry**：每次请求经 `telemetry.ts` 发 span/metric，**属性只含 ID 与控制元数据，不含消息内容**（durable README Telemetry 段）。隐私友好。

---

## 3. pi-agent-core：代理循环

### 3.1 对象

- `Agent`（`agent/src/agent.ts:194`）：持状态（`messages`、`tools`、`model`、`thinkingLevel`、`isStreaming`、`pendingToolCalls`、`errorMessage`，`types.ts:382-420`）+ 两个队列 + 订阅。
- `agentLoop` / `agentLoopContinue` / `runAgentLoop`（`agent-loop.ts:47/80/111`）：**无状态函数式循环**，`Agent` 只是它的壳。
- `AgentMessage = Message | CustomAgentMessages[...]`（`types.ts:374`）：应用用 TS **声明合并**扩展自定义消息类型（如 UI 通知），发给模型前由 `convertToLlm` 过滤/转换（`types.ts:193-` 注释示例）。

### 3.2 一次运行的控制流（`agent-loop.ts:172-340` `runLoop`）

```
外层 while(true):                                  // 跟进消息（follow-up）
  内层 while(还有工具调用 || 有待注入消息):          // 一个 turn = 一次回复 + 它的工具调用
    1. prepareNextTurn(上一轮)  → 可换 context/model/thinking，可追加消息（压缩就挂在这）
    2. 注入 steering/prepared 消息，declareToolChanges() 把工具增删写成 SystemMessage
    3. prepareRequest()         → 每次请求前最后一次改 context/model
    4. streamAssistantResponse()→ 流式回复（agent-loop.ts:390）
    5. stopReason ∈ {error, aborted} → turn_end + agent_end，直接返回
    6. 有 toolCall：
         stopReason=="length" → failToolCallsFromTruncatedMessage（截断的调用一律不执行，:488）
         否则 executeToolCalls（:518）
    7. finishTurn() 可返回 {action:"end"|"continue"}
    8. getSteeringMessages() 取用户在运行中插入的话
  getFollowUpMessages() 非空 → 回外层继续
```

要点：
- **steering vs follow-up**：steering 在"当前回复及其工具调用做完后"插入（`Agent.steer`，`agent.ts:308`）；follow-up 在"代理本来要停了"时才插（`agent.ts:313`）。队列模式 `all | one-at-a-time`（`types.ts:55`）。
- **abort**：`Agent.abort()`（`agent.ts:350`）触发内部 `AbortController`；信号一路传给 provider 流、`beforeToolCall`、工具 `execute`。**一旦 aborted，所有尚未执行的工具调用仍会产出一个 "Operation aborted" 的错误结果，保证"每个 toolCall 都有对应 toolResult"**（`agent-loop.ts:715-722`，issue #9986）——这是协议一致性的关键细节，否则下一次请求被 provider 拒绝。
- **工具执行模式**：`sequential | parallel`（缺省 parallel），可按工具覆盖（`AgentTool.executionMode`，`types.ts:478-512`）。并行时"预检串行，执行并发；`tool_execution_end` 按完成序，toolResult 消息按源顺序"（`types.ts:40-46`）。
- **`terminate` 提示**：工具结果可带 `terminate:true`，**批内所有结果都 terminate 才提前结束**（`types.ts:96-100`）。适合"工具已完成任务，不必再让模型啰嗦"。

### 3.3 工具调用流水线（`prepareToolCall`，`agent-loop.ts:708-780`）

```
signal.aborted?            → 立即错误结果
找工具（按 name）          → 否则 "Tool x not found" 错误结果（回喂模型）
prepareArguments(tool,call)→ 兼容垫片（旧参数形态）
validateToolArguments      → JSON Schema 校验 + 容错转换
beforeToolCall(ctx,signal) → { block, reason, terminate } 可阻止（⇒ 权限闸门的位置）
execute(id, params, signal, onUpdate)
afterToolCall              → 可改 content/details/isError/usage（⇒ 脱敏、审计的位置）
```

`AgentTool`（`types.ts:478`）还有：`label`（UI 名）、`outputSchema`（给程序化调用者）、`replay:"never"|"safe"`（**崩溃恢复时"意图已写、结果未知"的副作用能否重放**，durable 用）、`onUpdate` 流式部分结果。

### 3.4 事件（`types.ts:528-552`）

`agent_start/end`、`turn_start/end`、`message_start/update/end`、`tool_execution_start/update/end`。`coding-agent` 在此之上增加会话级事件：`agent_settled`（**真正不会再自动继续**，因为 `agent_end` 之后可能还有重试/压缩/排队）、`compaction_start/end`、重试事件、队列事件（`docs/json.md`）。**UI 应以 `agent_settled` 而非 `agent_end` 判定"空闲"。**

### 3.5 proxy

`agent/src/proxy.ts:1-398`：`StreamFn` 的"走服务器代理"实现——服务器管理凭据、转发给各 LLM，客户端只收**去掉 `partial` 的事件**（`proxy.ts:19-40`）。**这正是"回答模型由我们提供"的客户端侧模板**：App 不持 key，打自家网关。

### 3.6 可移植性

`agent/src` 6 个文件（`agent-loop.ts`、`agent.ts`、`index.ts`、`proxy.ts`、`stream-fn.ts`、`types.ts`），`node:*` 导入 0、`process.` 0、`Buffer` 0（复核实测 grep）。**纯 TS**，依赖 `pi-ai`（类型、`EventStream`、`validateToolArguments`）与 `pi-schema`（`packages/agent/package.json` dependencies）。注意：`proxy.ts:176` 用了全局 `TextDecoder`，`AbortController`/`AbortSignal`/`Promise` 亦为必需，裸 JSContext 要垫片。

---

## 4. 上下文、压缩（compaction）

位置：`coding-agent/src/core/compaction/`（`compaction.ts` 1106 行、`branch-summarization.ts` 399 行、`utils.ts` 164 行，**均无 fs/path 导入**，纯函数）。

| 机制 | 位置 | 规则 |
|---|---|---|
| 触发阈值 | `compaction.ts:267` `shouldCompact` | `contextTokens > contextWindow - reserveTokens`；缺省 `reserveTokens=16384, keepRecentTokens=20000`（`:126-130`） |
| token 估算 | `compaction.ts:298` | `chars/4`（偏保守）；图片按 4800 字符计（`:276`） |
| 优先用真实 usage | `:140-227` `calculateContextTokens / estimateContextTokens` | 取上一条 assistant 的 usage，其后消息再估算 |
| 切点 | `:448` `findCutPoint` | 只在 turn 边界切，不拆散"调用-结果"对（`findTurnStartIndex :414`） |
| 摘要格式 | `:509` `SUMMARIZATION_PROMPT` | 固定 Markdown：Goal / Constraints & Preferences / Progress(Done·In Progress·Blocked) / Key Decisions / Next Steps / Critical Context；增量更新用 `<previous-summary>`（`:579`） |
| 失败安全 | `:587` `getSummarizationFailure` | `error` 或 **`length` 截断的摘要不得落盘成检查点** |
| 会话级触发 | `agent-session.ts:3169` `_checkCompaction` | 三种原因 `manual/threshold/overflow`（`:223`）；**overflow：provider 报上下文溢出后压缩并自动重试一次**（`_overflowRecoveryAttempted`，`:461`） |
| 存储 | 会话文件 `compaction` 条目 | 存 `summary` + `firstKeptEntryId` + `tokensBefore` + 完整 system 检查点；**原始条目不删除**（`docs/session-format.md`） |

**与另一种上下文裁剪并存**：`context_edit` 条目（只改"未来发给模型的上下文"，不改历史/UI/账目），且是分支相对的（`session-format.md` ContextEditEntry）。

> 对 ANet Hi：Memory 的"Ask Memory"不是对话压缩，但**"原始永不删、摘要是追加的派生物"** 的原则和"摘要失败不落盘"的校验可原样用在记忆整理上（R3 "整理是系统的事"）。

---

## 5. 会话（sessions）

### 5.1 格式（`docs/session-format.md`；实现 `session-manager.ts`）

- **JSONL，一行一条**，首行 `SessionHeader{type:"session",version:3,id,timestamp,cwd,parentSession?}`（`session-manager.ts:41-43`）。
- 每条（除头）带 `id`（8 位 hex）、`parentId`、`timestamp`——**树结构，同一文件内就地分支**（`session-manager.ts:183` `SessionEntry` 联合）。
- 条目种类：`message`、`model_change`、`thinking_level_change`、`usage`（非对话消耗，如缓存预热）、`compaction`、`context_edit`、`branch_summary`、`custom`（扩展状态，**不进 LLM 上下文**）、`custom_message`（扩展注入，进上下文，`display` 控制是否展示）、`label`、`session_info`。
- 版本迁移：v1 线性 → v2 树 → v3 `hookMessage` 改 `custom`，加载时自动迁移（`session-manager.ts:341`）。

### 5.2 分支与持久化

- **追加写**：`appendFileSync(file, JSON.stringify(entry)+"\n")`（`session-manager.ts:1216`）。无锁，单写者。
- 当前叶子 `leaf` 指针；`branch(id)`（`:1618`）只移动叶子，**弃用分支不删除**；`branchWithSummary`（`:1639`）切走前让 LLM 总结被抛弃的分支；`createBranchedSession`（`:1671`）把某叶子路径拷成新文件（fork）。
- 上下文重建：`buildSessionContext`（`:579`）从叶子走到根，若路径上有 `compaction` 取最近一个：先放摘要，再放 `firstKeptEntryId` 起的条目，再放其后的；最后应用 `context_edit`。
- 内存模式 `SessionManager.inMemory()`（`:1841`）。
- `docs/sdk.md`："`SessionManager` 是已定稿模型上下文的权威。直接赋值 `agent.state.messages` **不会**替换持久化上下文。"

### 5.3 pi-durable 的另一套存储

durable 不用 JSONL 树，而是"**不可变条目 + 文档 + 任务**"（§7）。存储后端：Memory / IndexedDB（仅浏览器）/ SQLite / JSONL / Cloudflare DO（`packages/durable/README.md` Storage 节）。**SQLite 与 JSONL 核心都"不依赖 Node API"，只要给一个异步 `SqliteDatabase` 门面或 `FileSystem` 实现**（同节末段）。

> 对 ANet Hi：会话追加写 + 树 + 派生摘要 的形态，和"手机本地 context 时间线"天然同构。**但 ANet 的权威存储应当是 SQLite（GRDB），JSONL 作为导出/同步格式。**

---

## 6. 工具（tools）

### 6.1 内置工具（`coding-agent/src/core/tools/index.ts:95-107`）

`read`、`bash`、`powershell`、`edit`、`write`、`grep`、`find`、`ls`。缺省启用 `read, bash, edit, write`（`docs/settings.md:45`）。`createCodingTools / createReadOnlyTools`（`index.ts:195/204`）——**"只读工具集"是一等公民**，plan-mode 就是切换到它。

### 6.2 声明与校验

工具用 TypeBox/pi-schema 声明参数（`read.ts` 顶部 `Type.Object({...})`），`Static<>` 推导 `execute` 的参数类型（`agent/types.ts:469`）。校验见 §2.2。

### 6.3 "Operations" 抽象（对手机极重要）

`read.ts` 里 `ReadOperations { readFile, access, detectImageMimeType, createReadStream }`（`read.ts:44-62` 附近）：**工具的 I/O 通过可替换接口注入**，注释写明 "Override these to delegate file reading to remote systems (for example SSH)"。durable 进一步抽成 `ExecutionEnv extends FileSystem, Shell`（`durable/src/env/index.ts:212-388`）。

> 对 ANet Hi：同一份工具定义，换一个 `Operations` 实现就能"在手机本地 context 库里读"或"经 ANet 转发到家机执行"。**这是"长期记忆在手机、执行在远端"的分层模式的现成范例。**

### 6.4 输出治理

`truncate.ts`（行数/字节双限，头/尾截断）、`output-accumulator.ts`、`file-mutation-queue.ts`（同一文件的写入串行化）、`edit-diff.ts`（745 行，文本替换式编辑）。结果超限时附带 `truncation` 细节。

### 6.5 工具暴露层级 `exposure`（`docs/extensions.md` "Tool Exposure"，约 2758 行）

`direct`（直接声明给模型）、`model-only`、`codemode`（仅经脚本可调）、`deferred`（经 `tool_search` 按需激活）、`hidden`。外加 `namespace`（MCP 服务器分组）、`annotations`（`readOnlyHint/destructiveHint/idempotentHint/openWorldHint`，`extensions/types.ts:550`）。

> 对 ANet Hi：**工具很多时不要全塞进提示**（token 与注意力）。`deferred + tool_search` 是"Agent 网络里有上百个能力"的正解，且 `annotations` 正好用来分级放行（§10）。

---

## 7. 扩展 / 钩子 / 技能 / 提示模板 / 包

### 7.1 扩展（extensions）

- **TS 模块，工厂函数 `export default (pi: ExtensionAPI) => {...}`**（`extensions/types.ts:1646` `ExtensionAPI`）；用 `jiti` 即时转译加载（`extensions/jiti-loader.ts`），**在 Pi 进程内、同权限**运行（`docs/extensions.md` 开头警告）。
- 事件（`docs/extensions.md:307-1160`，共 ~35 种）：`session_start/before_*`、`input`（可改写/拦截用户输入）、`before_agent_start`、`context`（可变换发往模型的消息）、`before_provider_request/headers`、`tool_call`（**可阻断，可原地改 `event.input`**，`:971`）、`tool_result`（可改结果，**像中间件链**）、`agent_before_settle`、`agent_settled`、`project_trust`、`ui_prompt_start/end`……
- 组合规则（`:412-423`）：通知型（返回值忽略）/ 原地改写 / 链式变换 / 闸门（阻止后走不到默认路径）/ 最后覆盖者胜。
- 能力：`registerTool`、`registerCommand`、`registerShortcut`、`registerProvider`、`registerVirtualModel`、`registerMcpServer`、`appendEntry`（会话内持久化扩展状态）、`sendUserMessage`、`setActiveTools`、`setModel`、`setThinkingLevel`、`exec`。
- UI 通道：`ctx.ui.select/confirm/input/editor/notify`，`ctx.hasUI`，`ctx.mode`（tui/rpc/print）。**`confirm()` 在终端状态里被标记为 "blocked: permission"**（`docs/extensions.md:2893`, `src/cli/startup-ui.ts:174`）——pi 自己就把"等待授权"当作一种一等的阻塞状态上报给宿主。

### 7.2 技能（skills）与提示模板

- 技能 = 目录 + `SKILL.md`（frontmatter：`name/description/disable-model-invocation/allowed-tools`），**遵循 Agent Skills 规范**（`docs/skills.md`）。启动时**只把 name+description+路径放进系统提示**，模型需要时再读全文（渐进披露）。`/skill:name` 强制加载。
- 提示模板 = `.md` 文件 → `/name` 命令，支持 `$1 $@ ${1:-默认}` 等替换，shell 式引号（`docs/prompt-templates.md`；实现 `core/prompt-templates.ts`）。
- 系统提示由分段构建（`system-prompt.ts:1-60`：`customPrompt/appendSystemPrompt/sections/contextFiles/skills/toolSnippets/promptGuidelines`），分段名→`SystemMessage.sections`，**可按名增量更新**。该文件**无 Node 导入**。

### 7.3 包（packages）

`pi install npm:... | git:... | ./local`；包可含 `extensions/ skills/ prompts/ themes/`，`package.json` 里 `pi` 字段声明；作用域 个人/项目；**项目级内容需先通过 project trust**（`docs/packages.md`）。版本钉死、git 引用钉死。

### 7.4 项目信任（project trust）——唯一"内置"的信任机制

- 受保护资源：`.pi/settings.json`、`.pi/mcp.json`、`.pi/extensions|skills|prompts|themes`、`.pi/SYSTEM.md`、`.agents/skills`（`docs/security.md` "Resources protected by project trust"）。
- 决策顺序（`docs/security.md`；实现 `core/project-trust.ts:48` `resolveProjectTrusted`）：命令行 `--approve/--no-approve` → `project_trust` 事件（首个返回 yes/no 的扩展拥有决定权）→ 已存决定（`~/.pi/agent/trust.json`，按规范化目录，最近祖先优先）→ `defaultProjectTrust: ask|always|never`（缺省 `ask`，且**只能在用户级设置里设**，`docs/settings.md:39`）。
- 无交互模式（print/json/rpc）下：`ask`/`never` 一律跳过受保护资源。
- **局限（官方自己承认）**：信任**不限制**工具调用能做什么；`AGENTS.md/CLAUDE.md` 无论信任与否都会加载，视为不可信输入；提示注入不在安全边界内（`docs/security.md`）。

### 7.5 示例：权限类扩展（我们的"可切换信任档位"的素材）

| 示例 | 机制 | 位置 |
|---|---|---|
| permission-gate | `tool_call` 钩子里匹配 `rm -rf/sudo/chmod 777`；有 UI 则 `ctx.ui.select` 询问，无 UI 默认阻止 | `examples/extensions/permission-gate.ts:11-33` |
| protected-paths | `tool_call` 钩子阻止写 `.env/.git/node_modules` | `examples/extensions/protected-paths.ts` |
| plan-mode | 命令/快捷键切换"只读工具集 + 白名单 bash" | `examples/extensions/plan-mode/index.ts:1-50` |
| preset | `plan/implement` 两个预设同时切 **模型 + thinking 档 + 工具集 + 追加指令**；`/preset` 或快捷键循环 | `examples/extensions/preset.ts:1-60` |
| MCP annotations 批准逻辑 | 按 `readOnlyHint/destructiveHint/openWorldHint` 决定是否 confirm | `docs/extensions.md` "Tool Exposure" 末段代码块 |

**preset + plan-mode 合起来，就是"用户一键切换放权档位"的最小实现。**

---

## 8. 接口：RPC / JSON / SDK（OpenClaw 如何嵌入 pi）

pi 官方 README 第 21 行：`See OpenClaw for a real-world integration`。仓库里没有 OpenClaw 源码，只有 `apps/p3/docs/archive/openclaw-teams.md` 的竞品笔记（"一个 Gateway 是一个信任边界；服务端代码仅管理员可改"，该文件已注明属于归档）。**嵌入方式以 pi 提供的三种接口为准**：

| 接口 | 进程边界 | 适用 | 位置 |
|---|---|---|---|
| **SDK** `createAgentSession()` | 进程内（Node/Bun） | TS 宿主要完整 API | `docs/sdk.md`；`core/sdk.ts:108+` |
| **RPC** `pi --mode rpc` | 子进程，stdin/stdout **JSONL** | 其他语言、隔离、IDE、自定义 UI | `docs/rpc.md`；`modes/rpc/rpc-mode.ts:55 runRpcMode`；TS 客户端 `rpc-client.ts` |
| **JSON** `pi --mode json "…"` | 一次性，stdout 输出会话头 + 事件 JSONL | 脚本/CI | `docs/json.md` |
| print | 一次性，输出最终回答 | 脚本 | `modes/print-mode.ts` |

### 8.1 RPC 协议要点（`docs/rpc.md`、`rpc-commands.md` 860 行、`rpc-types.ts` 303 行）

- 四类记录：stdin **命令**（带可选 `id`）、stdout **response**（回显 `id`）、stdout **会话事件**（无 `id`）、双向 **extension UI 记录**。
- 严格 LF 分帧；**不能用 Node `readline`**（会把 U+2028/2029 当换行）。
- `prompt` 的 response 只表示"已接受/排队/已处理"（`disposition: started|queued|handled`），**完成要等 `agent_settled`**。
- 命令集：`prompt/steer/follow_up/abort/clear_queue/new_session/get_state/get_messages/set_model/cycle_model/set_thinking_level/compact/set_auto_compaction/bash/fork/clone/get_tree/get_entries/switch_session/export_html/…`（`docs/rpc.md` 末尾锚点列表）。
- 关闭：关 stdin = 有序关停；SIGTERM 同。

### 8.2 Extension UI 子协议（`docs/rpc-extension-ui.md`）——**这是 Activity 审批的线协议原型**

- 对话类（`select/confirm/input/editor`）：pi 发 `{"type":"extension_ui_request","id","method":"confirm","title","message","timeout"}`，**阻塞**直到客户端回 `extension_ui_response{id, confirmed|value|cancelled}`；`timeout` 到期由 agent 侧自动以缺省值解决，**客户端无需自己计时**。
- 即发即忘类：`notify/setStatus/setWidget/setTitle`。
- 在 RPC 模式下 `ctx.hasUI===true`，因此上文 permission-gate 在 RPC 里照常弹出审批——**宿主（手机）只需实现 confirm/select 的渲染与应答**。

> 对 ANet Hi：ANet 里家机 Agent 若跑 pi（RPC 模式），手机就是一个 RPC 客户端；`extension_ui_request{method:"confirm"}` 直接映射成 Activity 的 "Needs your attention" 卡片 + 推送，`extension_ui_response` 是批准/拒绝。

---

## 9. pi-durable：这里的"durable execution"是什么

`packages/durable/README.md`（实验性）开头一句话：**"会话、模型回合、工具调用、你自己的状态，在展示前先提交到存储。进程在回合中途死掉，重新打开存储就从中断处继续；崩溃时正在进行的模型请求计为一次失败尝试并重试，因此一个会反复弄死进程的请求最终会被终止。"**

| 概念 | 含义 | 位置 |
|---|---|---|
| Harness | 一个打开的存储 + 运行代理的机器；所有变更走**一条原子提交线** | `durable/src/harness/harness.ts` |
| Conversation / Entry | 对话 = 不可变条目的转录；条目有类型（`pi.user/assistant/tool-result/system/reset`…） | `durable/src/entries.ts` |
| Commit | 原子写；可同时追加条目、改文档、建任务；**全成或全败** | `session/transaction.ts` |
| Document | 与转录并存的类型化 JSON 状态（`pi.agent/provider/live/inbox/usage`） | `documents.ts` |
| Task | **每步存检查点的状态机**；每个任务有 owner；`pi.generation` 调模型，`pi.tool` 执行每个工具调用 | `tasks.ts`、`harness/generation.ts`、`harness/tool.ts` |
| Submission | 交给对话的输入，带 `requestId` **幂等**（重复提交返回同一个） | `harness/submissions.ts` |
| Signals / sleep | 任务可**睡眠**等待信号或截止时间 | `signals.ts`、`timers.ts`、`harness/parks.ts` |
| Hooks | `beforeTool`（block / 改参 / **sleep**）、`afterTool`、`beforeRequest`、`afterRun`… | README Hooks 节 |

### 9.1 人工审批 = durable 的 sleep（README "Gates before a tool runs"）

```ts
beforeTool: async (call, api, ctx) => {
  const key = digest(call.arguments);                    // 参数不同 = 另一个问题
  const state = await api.readSignal(Approval, key, ctx);
  const until = await api.memo(`approvals.until.${key}`, api.now()+DAY, ctx);
  if (state === undefined) return { sleep: { signals:[Approval.key(key)], until } };
  if (state.kind === "expired") return { block: "No approval within a day" };
  return state.value.allow ? undefined : { block: "Not approved" };
}
```

规则：
- 调用在 `sleeping` 槽位，**进程可重启**；谁展示问题谁用 `harness.signal()` 送回答。
- 每次唤醒从头重跑全部检查，所以闸门必须**幂等**、**截止时间要 memo**。
- "批准绑定它看到的参数；后续钩子改写参数可能让调用以无人批准过的参数运行。**按此排序扩展**。"（安全提示，值得抄进我们的设计。）
- 睡眠违规（无 until 且无 signals、重复使用已用过的 key）→ `invalid_park` 错误结果。

### 9.2 其他值得借的

- **`restartLimit`**（`settings`）与 `afterTool` 对"restart limit 之后"不再运行。
- **Child Tasks / Task Graph**（README 932/959 行）：任务可拥有子任务，等待汇合——对应 ANet "下发任务 → 多 Agent 并行"。
- **Telemetry schema**：span 属性只含 ID，不含内容。

### 9.3 可移植性

`durable/src` 里只有 6 个文件导入 `node:*`：`images/node.ts`、`images/thread.ts`、`images/node-worker.ts`、`images/pi-images/installed.ts`、`env/node.ts`、`env/node-watch.ts`（实测 grep）。**存储核心与 harness 无 Node 依赖**；`check-browser-smoke.mjs:61-85` 断言 durable 浏览器 bundle 含 `storage/jsonl/storage.ts`、`storage/memory.ts`、`storage/sqlite/storage.ts`，且**不含** `env/node.ts`、`*/node.ts`。**但标注"实验性、API 随时变"**。

---

## 10. chord：它是什么、与手机是否相关

**Chord = "跨进程的对象运行时"**（`packages/chord/README.md:3`）：

- **contract**（对象类型：名字 + 参数 + 宿主 + 成员 + 版本，用 JSON Schema 描述）、**facet/plugin**（声明某宿主上服务哪些类型）、**reference**（本地/跨链接一致的活引用）、**documents**（对象拥有的命名 JSON，事务写入，store 持久化）、**jobs**、**principal**（每次调用带身份）、**插件热更**（运行中换代码，宿主不重启）。
- 入口表（README "Entry points"）显示：核心 + `/context /delta /json /watch /output /sqlite /sync` 可在"Node 与浏览器"，**`/http /workers /plugins /app /surfaces /tui` 都是 Node**。实测 `chord/src` 导入 `node:path` 28 次、`node:fs/promises` 23、`node:child_process` 5、`node:vm` 2（grep），`process.` 64 处。
- 它是 `p2/p3/p4` 的底座：服务器 + 每会话 worker + 浏览器/终端/原生壳"表面"（surface）。

**与 ANet Hi 的相关性：架构思想相关，代码不相关。**

| 值得看的 | 不要引入的 |
|---|---|
| `principal` 每次调用带身份（对应"用户 trigger 的信任档位"） | Node 专属的 http/workers/plugins/app 层（体量 700 个文件） |
| `sync`（实验）：store 的 outbox 提交上传到远端、在另一份副本上应用、折叠成快照；`FlushScheduler`（对应手机⇄家机记忆同步，**但备份功能已定"暂缓 tbd"，仅存档备查**） | 插件热更（App Store 不允许下载执行改变主要功能的代码，且无必要） |
| `delta`：事务化 JSON 追踪器 + 结构 diff + 线编码（可做时间线增量传输） | `tui` surface |

p3/p4 的原生壳（`apps/p3-mac`）只是 **SwiftUI + WebView 显示服务器页面并告知页面安全区**（`apps/p3-mac/README.md:3-7`），说明 pi 团队自己的原生客户端也是"薄壳 + 服务端"。对我们的启发：**ANet Hi 把"大脑"放远端、手机只持记忆 + 展示，是同一个形态；但我们的产品决策要求长期记忆在手机，所以手机侧必须是有本地存储的厚客户端。**

---

## 11. 其他包简评

| 包 | 内容 | 判断 |
|---|---|---|
| **pi-schema** | 无 `eval` 的 JSON Schema 2020-12/7 校验，编译成闭包，8.5 KB gz，零依赖；官方套件 2222/2223（`schema/README.md:3-12`） | 对 JSC 极友好（无 `new Function`；严格 CSP 也能跑）。**若走 JS 路线，直接复用。** |
| **pi-telemetry** | `TelemetryContext/Span` 回调式契约 + `NOOP_TELEMETRY_CONTEXT` + 内存实现 | 纯 TS；在 Swift 侧可对应 `os_signpost`/`Logger`，只借契约思想（属性不含内容）。 |
| **pi-codemode** | QuickJS(WASM) 里运行模型写的 JS，**只能调注入的工具**，无 `fetch/process/require/timer`；Node 用 worker、Cloudflare 用远端 DO、另有 `InlineCodemodeSandbox` 在调用线程跑（`codemode/README.md:3-13`） | 思路极有价值（"组合多个工具而不让中间结果进上下文"）。**v0.1 不做**；将来可用 JSC 本身沙箱化实现（JSContext 天然无 I/O，只注入工具函数），不必带 QuickJS。 |
| **pi-mcp** | 自写 MCP 客户端，stdio + Streamable HTTP + in-memory；可注入 `fetch` | 核心传输中立；Streamable HTTP 版仅需 fetch；stdio 版不能用于 iOS。ANet 若把 Agent 暴露为 MCP，可作协议参考。 |
| **pi-env** | SSH 部署一个 Rust 守护进程，Durable 的 `ExecutionEnv` 经它在远端执行，"**Durable worker、存储、凭据留在本地**"（`env/README.md:3-5`） | **与 ANet 的拓扑完全同构**（凭据与记忆留手机，执行在家机）。代码不可用（Node + SSH + Rust），但**分层与协议（framed protocol + 校验守护进程 SHA-256 + host key 带外确认）值得读** `packages/env/docs/protocol.md`。 |
| **pi-tui** | 终端差分渲染库 | 无关。 |
| **pi-evals** | vitest-evals + docker，"有文档 vs 无文档"的提升评测 | 方法可借：**对 Hi 的意图路由、Ask Memory 做同类回归评测**。 |
| **apps/p2,p3,p4** | p2 "将被取代"；p3/p4 "One Pi per person" 服务器 + 每会话 worker + 命令行 | 说明 pi 团队自己的产品方向是**每人一个常驻 Pi + 多端表面**，与 ANet "每人一个 Agent 网络 + 手机入口"同向。 |

---

## 12. 运行时可移植性总表

判定依据：`src` 目录下非测试 `.ts` 对 `node:*`/裸 `fs path os child_process crypto` 的导入、`process.`、`Buffer.` 的 grep 计数，以及是否被 `check-browser-smoke.mjs` 纳入浏览器 bundle。JSC 判定的前提：**宿主提供 `fetch`（桥到 `URLSession`，含流式回调）、`ReadableStream`/`TextDecoder`/`AbortController`/`setTimeout`/`structuredClone`/`URL`/`crypto.getRandomValues` 垫片**；裸 `JSContext` 不带这些，**`WKWebView`（隐藏）自带但内存与生命周期更重**。

| 包 | 用途 | Node 依赖（实测） | 可否在 JSC 运行 | 对 ANet Hi 的相关度 |
|---|---|---|---|---|
| `schema` | JSON Schema 校验 | 0 | **可**（无 eval） | 高：工具参数校验 |
| `telemetry` | 遥测契约 | 仅测试用 `node:assert` | **可** | 低：借思想 |
| `agent` | 代理循环 | 0 / `process` 0 / `Buffer` 0 | **可**（纯 TS） | **最高**：循环、钩子、队列、abort |
| `ai` | 统一 LLM API | `node:http/https/zlib/readline/fs/crypto` 各 1–2 处；`process` 21 处（多为 `typeof` 守卫）；provider 走 `openai`/`anthropic`/`google`/`aws` SDK | **API 层可**（官方支持浏览器，`ai/README.md` "Browser Usage"）；**仅打包 `openai-completions` + `deepseek` 一条路径**；Bedrock、OAuth、代理 agent（`node-http-proxy.ts`）不可 | 高：消息/事件模型、DeepSeek compat；SDK 本体建议不用 |
| `codemode` | JS 沙箱 | `worker_threads`、`module`、`fs/promises`（Node 沙箱类）；`portable.ts`/`InlineCodemodeSandbox` 无 Node | **部分可**（需 WASM；Inline 版可行，**待真机验证** JSC 中 WebAssembly 可用性与性能） | 低（v0.1 不做） |
| `mcp` | MCP 客户端 | `crypto`、`http`、`child_process`、`process`（stdio、OAuth 回调） | **核心 + Streamable HTTP 可**；stdio 不可 | 低–中 |
| `durable` | 可恢复运行时 | 仅 6 文件（env/node、images/node*） | **核心可**（浏览器 smoke 持续验证）；存储需桥到原生 SQLite；**实验性** | 中–高：审批 sleep、幂等提交、任务图 |
| `coding-agent` | pi CLI | `process` 346、`Buffer` 51、`fs/path/child_process` 大量；`jiti` 动态加载扩展 | **整体不可**。纯逻辑子模块可抽：`compaction/*`、`system-prompt.ts`、`extensions/runner.ts`（无 Node 导入）、`messages.ts`；`session-manager.ts`/`skills.ts`/`prompt-templates.ts` 绑 `fs` | 中：当**设计参考**，不当依赖 |
| `chord` | 对象运行时 | `src` 354 个 .ts（非测试）；`node:fs/path/child_process/vm/http` 大量；`process` 64、`Buffer` 34 | **不可**（仅 `context/delta/json/watch/output/sqlite` 子入口可） | 低 |
| `env` | 远程执行 | `child_process`、`crypto`、`fs`、`Buffer` 20 | **不可** | 概念高、代码零 |
| `tui` | 终端 UI | `process` 99、`Buffer` 28、原生模块 | **不可** | 无 |
| `evals` | 评测 | `child_process`、`fs`、docker | **不可**（也无需） | 方法参考 |

**路线判断（给后续设计用）**：

| 路线 | 做法 | 优点 | 风险 |
|---|---|---|---|
| A. 重写成 Swift，仅对齐 pi 协议 | 按本文 §2–§9 的类型/事件/循环用 Swift 实现，JSON 形态与 pi 一致 | 无 JS 运行时；后台/Widget/App Intents 里可用；包体小；Swift Concurrency 天然 abort | 要自己维护"跟随 pi"的差异 |
| B. 内嵌 JSC 跑 `agent`+`ai(精简)`+`schema` | esbuild 打一个 bundle；原生桥 `fetch`/timer/SQLite/Keychain | 与 pi 同源升级；扩展/技能格式免费复用 | 垫片多；后台限制下 JSContext 生命周期；调试成本；`ai` 精简需自己维护 entry 预算 |
| C. 家机跑真 pi（RPC），手机只做 RPC 客户端 | `pi --mode rpc` 在家机，ANet 通道转发 JSONL | 零移植；完整工具与扩展 | **手机的本地记忆/Ask Memory 与采集不经 pi**；离线无答案；与"回答模型由我们提供 + 记忆在手机"冲突 |

> 建议：**手机端走 A（Swift 重写核心循环与协议，兼容 pi 的 JSON 事件形态），家机端的真 pi 走 C（RPC）作为"执行臂"之一**。B 仅作为"技能/脚本"这类用户可扩展面的备选。此建议待后续设计文档定稿，这里只给出可移植性依据。

---

## 13. 模型接入与密钥（回应决策 3）

- 默认 provider：DeepSeek，`baseUrl = https://api.deepseek.com`，默认 `deepseek-flash`，可选 `deepseek-v4-pro`（均与 pi 目录一致，见 §2.5）。
- **密钥不入仓库、不入文档、不入 App 包。** 提供的 token 只应放：开发期 → Mac 上 Keychain / 本机 `xcconfig`（`.gitignore`）；发布期 → **我们的网关**持有 DeepSeek key，App 持短期用户令牌（对应 pi 的 `proxy.ts` 模式，§3.5）。理由：`ai/README.md` 对前端持 key 的原文警告；iOS 包可被逆向取出字符串。
- 实现上保留 pi 的 provider 抽象：`Provider{ id, baseUrl, auth, models, api }`，使"我们提供的模型"与"用户自带 key（二级页 模型配置）"是同一个接口的两个实例。
- 照抄 §2.5 的 compat 表；尤其 `reasoning_content` 回放，漏掉会在多轮工具调用时被 DeepSeek 拒绝。
- 用量：沿用 `Usage{input,output,cacheRead,reasoning,cost}`，每条 assistant 消息落库，作为"我们提供模型"的成本与限额依据。

---

## 14. "用户 trigger 切换释放的权限与信任程度"：pi 给了什么、缺什么

| 需求 | pi 现状 | 缺口 / ANet Hi 要补 |
|---|---|---|
| 档位概念 | 无。仅 project trust 的二值（信/不信）+ `defaultProjectTrust ask/always/never` | 定义**有限档位**（见下），并明确每档对应的工具集与批准策略 |
| 切换触发 | `preset` 示例：命令、快捷键、`--preset` 同时切**模型+thinking+工具+指令**；`plan-mode` 切只读工具集 | 手机上的触发：Hi 输入框里的模式条、锁屏/Action Button、Siri、Watch 复盘；**降档应零摩擦，升档需确认**（不对称） |
| 执行前拦截 | `beforeToolCall` / `tool_call` 钩子，可阻止、可改参、可 `terminate` | 统一在一个"策略引擎"里实现，输入 = 当前档位 × 工具 `annotations` × 参数 |
| 人工批准 | RPC `extension_ui_request{confirm}` + `timeout`；durable `beforeTool{sleep}` + `signal` | 映射到 Activity "Needs your attention" + 通知（仅三类通知：待批准/完成/采集失败） |
| 批准绑定参数 | durable 文档明确：批准按参数摘要，下游改参可绕过 | 批准记录存参数哈希；批准后**禁止**再有钩子改参 |
| 审计 | session `custom` 条目可存扩展状态；`tool_execution_*` 事件带 `durationMs` | 每次放权/降权/批准写一条不可变记录，进 Activity 历史 |
| 项目/来源信任 | `project_trust`；`AGENTS.md` 仍视为不可信 | 对应"来源信任"：Share Sheet 进来的网页/文件内容是**不可信输入**，必须与指令通道隔离（提示注入） |
| 沙箱 | 无（官方明确） | 手机侧工具集本身就是能力边界：只给"读自己的 Context/发起任务"，**不给 shell** |

**档位草案（供后续设计文档收敛，非本调研结论）**：

| 档 | 名称 | 可自动做 | 需逐次批准 | 禁止 |
|---|---|---|---|---|
| L0 | 只看 | 读 Memory、检索、回答 | 一切写入/下发 | 任何外发 |
| L1 | 记录（缺省） | L0 + 写入 Memory（Capture 的默认行为） | 下发给 Agent 的任务 | 外发个人数据 |
| L2 | 代办 | L1 + 低风险任务（`readOnlyHint`） | 有副作用的任务（`destructiveHint` 或 `openWorldHint` 缺省真） | — |
| L3 | 放手 | 用户指定范围内的有副作用任务，限时 | 越出范围 | 超时自动回落到 L1 |

关键性质：**升档限时自动回落**（对应 durable 的 `until` 截止 + `memo`）；**降档立即生效且可由任意入口触发**（含 Watch、锁屏）。

---

## 15. 对 ANet Hi 最值得借鉴的 10 个设计

1. **提示与工具清单作为对话记录里的 `SystemMessage` 增量**（`types.ts:589-605`，`agent-loop.ts:342 declareToolChanges`）。放权档位切换 = 追加一条 `toolsAdded/toolsRemoved` 系统消息：模型立刻知道自己能做什么、不能做什么；重放历史得到任意时刻的权限状态；与提示缓存不冲突（只追加）。**这是实现"用户 trigger 切换权限"最优雅的落点。**
2. **`beforeToolCall` 单一闸门 + `{block, reason, terminate}`**（`agent/types.ts:66-91`，`agent-loop.ts:708`）。所有策略（档位、注解、路径、来源信任）只在这一个点判定；`reason` 作为错误结果回喂模型，使其改道而不是重试；批内全 terminate 才提前收束。
3. **每个 toolCall 必有 toolResult，含 abort 与"截断（length）"场景**（`agent-loop.ts:488, 715-722`）。保证协议永不失配；用户在 Activity 里点"取消"也不会毁掉会话。
4. **durable 的"审批 = 带截止时间与信号的睡眠"**（durable README "Gates before a tool runs"）。进程被系统杀掉、手机重启后审批仍有效；批准绑定参数摘要；截止后自动 `block`。直接作为 Activity "Needs your attention" 的状态机。
5. **工具 I/O 通过 `Operations`/`ExecutionEnv` 注入**（`read.ts:44-62`，`durable/env/index.ts:212-388`）。同一工具定义可落在"手机本地记忆库"或"经 ANet 转发的家机"；与 pi-env"凭据与存储留本地、执行在远端"同构，也是回应"长期记忆在手机"的正确分层。
6. **事件流只传 delta、以 `*_end` 为权威、以 `agent_settled` 判空闲**（`docs/json.md`）。手机 UI 与后台任务都以此建模：流式显示用 delta，落库用 end，"任务完成"通知用 settled，避免重试/压缩期间误报完成。
7. **追加写 + 树 + 派生摘要，原始永不删**（`session-format.md`；`compaction` 保留原条目；`context_edit` 只改未来上下文且分支相对）。直接对应 Memory 时间线：整理（标题/摘要/实体）全是追加的派生物，用户可改、可回退，符合 R3；摘要截断不落盘（`compaction.ts:587`）。
8. **技能的渐进披露 + 工具的 `deferred`/`tool_search`**（`docs/skills.md`，`docs/extensions.md` Tool Exposure）。Agent 网络能力成百上千时只把 name+description 放进提示，按需加载；配合 `annotations` 做分级放行。
9. **Preset：一次切换同时改 模型 + thinking 档 + 工具集 + 追加指令**（`examples/extensions/preset.ts`）。"权限档位"不是孤立开关而是一个**预设包**；Siri/Watch/锁屏各绑一个预设即可实现零摩擦切换。
10. **Faux provider + 无真实 token 的测试套件，及 evals 的"有/无文档提升"方法**（`ai/src/providers/faux.ts`，`coding-agent/test/suite/harness.ts`，`packages/evals`）。让审批流、Activity、压缩、断线重连都能确定性回归；意图路由与 Ask Memory 用同类评测守住质量。

---

## 16. 未解决 / 需真机或后续验证

| 项 | 为何未定 |
|---|---|
| JSC 裸 `JSContext` 中 `WebAssembly`（codemode/QuickJS）可用性与性能 | 未在设备上验证；v0.1 不依赖 |
| 路线 B 的后台生命周期（App 被挂起时 JSContext 能否完成一轮代理循环） | 取决于 BGTaskScheduler / 后台 URLSession 约束，需真机 |
| `pi-durable` 的 API 稳定性 | README 标注 Experimental；若借鉴其 sleep/signal 语义，建议自实现而非依赖 |
| OpenClaw 嵌入 pi 的真实代码 | 仓库未含；仅凭 pi 官方三种接口推断，未读 OpenClaw 源码 |
| DeepSeek 价格与模型 id 的时效 | 取自 pi 目录（目录内注释称 models.dev 滞后于 API，价格来自官方定价页），上线前需用 API 实测 |

## 复核记录

日期：2026-12-01。对照 `refs/pi`（a68fa7b）逐条核对 path:line、API 名、依赖与可移植性计数。

已修正：
1. §3.6 / §12：`agent/src` 实为 **6** 个文件（原写 12）；依赖补全为 `pi-ai` + `pi-schema`；补注 `proxy.ts:176` 用全局 `TextDecoder`，JSC 需垫片。
2. §12 表：`chord` 的"701 文件"改为 `src` 354 个非测试 `.ts`（其余计数 `node:path` 28、`fs/promises` 23、`child_process` 5、`vm` 2、`Buffer.` 34 复核一致）。
3. §3.4 事件行号 `types.ts:528-552` 改为 `agent/src/types.ts:528-551`（文件仅 551 行）；其余行号引用多处用裸 `types.ts`，指 `packages/agent/src/types.ts` 或 `packages/ai/src/types.ts`，已逐个核对内容吻合。

已核实无误：agent-loop 共 952 行；`prepareToolCall` 顺序（abort → 找工具 → prepareArguments → validate → beforeToolCall）；`BeforeToolCallResult{block,reason,terminate}`；`steer/followUp/abort` 行号；默认 `toolExecution` 为 parallel（`agent.ts:261`）；`AgentEvent` 清单；DeepSeek 两个模型的 id、价格、compat（`catalog/providers/deepseek.ts`）；`include_usage`（`openai-completions.ts:759`）；`reasoning_content` 回放（`:1305`）；`check-browser-smoke.mjs` 对 durable `env/node.ts`、`storage/*/node.ts` 的禁入断言；`ai` 的 node 导入仅 5 个文件（`cli.ts`、bedrock、codex-responses、两个 oauth）；`durable` 仅 6 个文件导入 `node:*`。

补充（原文缺失或需限定）：
- **中途 system 消息在 DeepSeek 上被折叠**：`deepseek-flash` compat 无 `supportsMidConvoSystemMessages`，仅 `deepseek-v4-pro` 在 `finalize` 开启，且两者均无 `supportsMidConvoToolAdditions`；`resolveTranscript` 走 `collapseSystemMessages`（`ai/src/utils/transcript.ts:115-120`，`api/openai-completions.ts:219,732`）。工具集变化因此改写请求前缀，破坏 DeepSeek 前缀缓存。
- **"可打进 browser bundle" ≠ "可在裸 JSContext 运行"**：smoke 只验证 esbuild `platform:"browser"` 能打包、无 Node 适配器，**没有运行**。`ai/src/api/openai-completions.ts` 仍依赖 `openai` SDK（需 `fetch/Request/Response/Headers/ReadableStream` 等 Web 全局），JSC 需完整垫片，不是"几个 shim"。smoke 入口还把 `chord` 核心与 `google` provider 打了进去，浏览器证据比文中所述更宽，但同样未运行。
- `process.` 在 `ai` 21 处、`durable` 24 处（非 `node.ts` 文件中仅注释/文字，实际代码路径在 `*/node.ts` 与 `images/`）；`ai` 的 `process` 多为 `typeof` 守卫，此判断保留，但未逐处验证。

未能核实：OpenClaw 相关内容（外部文档，非 refs/pi）；`ai/README.md` "Browser Usage" 段仅确认存在（`:1765`）。
