# 51 pi 的权限、审批与信任机制（及 OpenClaw 的叠加层）

日期：2026-12-01。来源：`refs/pi`（commit a68fa7b，MIT，只读未执行）；OpenClaw 官方文档（docs.openclaw.ai，WebFetch）。
路径均相对 `refs/pi/`，`CA` = `packages/coding-agent`。

## 0. 结论先行

1. **pi 内核没有权限系统，默认 YOLO，这是有意的设计立场，不是缺陷。** `README.md:88-97`、`SECURITY.md:5-6`、`CA/docs/security.md:3`（"does not ask for approval before every tool call"）。SECURITY.md 的 Out of Scope 明确写"pi 有意不带沙箱"、prompt injection 不算漏洞。
2. **但 pi 留了很干净的"策略挂载点"**：agent loop 里一个 `beforeToolCall` 钩子，扩展层再包成 `tool_call` 事件，能 block/改参。所有"权限"（confirm、路径保护、plan 模式）都是扩展写在这个钩子上的，不在内核。
3. **pi 只有一处内建信任门：project trust**（仓库里的 `.pi/` 扩展、skill、MCP、settings 默认不加载，需用户批准）。它管"加载什么"，不管"能做什么"（`CA/docs/security.md:33`）。
4. **运行时切换**靠三样：`pi.setActiveTools()`（改模型能看到的工具集）、`tool_call` 里的模式开关变量、`/preset`/`/plan` 命令+快捷键，状态用 `appendEntry` 写进会话。
5. **OpenClaw 在 pi 之上补了完整的分层策略**：tool policy（只能收窄的八级链）+ sandbox + exec approvals（deny/allowlist/ask/auto/full × ask 模式）+ elevated。这才是"可切换信任档位"的成品形态，对 ANet Hi 更有参考价值。

## 1. pi 的机制（含 path:line）

### 1.1 默认：无审批
- `README.md:88` "Pi does not include a built-in permission system for restricting filesystem, process, network, or credential access."
- `CA/docs/security.md:3,7,19`：以启动用户权限运行；工作目录"不阻止命令访问其他路径"；"看 transcript、用 project trust、review diff 都不构成安全边界"。
- 默认工具集 `read, bash, edit, write`（`CA/docs/cli.md:132`）；`--tools` / `--no-tools` / `--exclude-tools` / `defaultTools` 设置可收窄（`cli.md:118-139`）。这是**静态**能力裁剪，不是审批。
- 隔离交给外部：Docker / Docker Sandboxes / OpenShell / Gondolin micro-VM（`CA/docs/containerization.md:9-16`）。

### 1.2 工具调用拦截点（核心扩展点）
- 内核钩子：`packages/agent/src/types.ts:61-75`（`BeforeToolCallResult { block, reason, terminate }`），`types.ts:320-326` 声明；调用位置 `packages/agent/src/agent-loop.ts:737-765`——**顺序：找工具 → 参数校验 → beforeToolCall → 执行**；block 时生成 error tool result 回给模型（`reason` 即模型看到的文本），abort 信号被尊重（`agent-loop.ts:747-753`）。
- 会话层包装：`CA/src/core/agent-session.ts:740-741` 把 `agent.beforeToolCall` 接到 `_beforeToolCall`，`:745-767` 发出 `tool_call` 扩展事件；**handler 抛异常 = 阻断（fail-closed）**（`:762-766`；`CA/docs/extensions.md:3263`）。
- 事件契约：`CA/docs/extensions.md:973-1010`，`CA/src/core/extensions/types.ts:1483-1493`。要点：`event.input` 可原地改写（相当于"降权/改写参数"，不再重新校验）；后续 handler 能看到前面的改写；兄弟调用先串行 preflight 再并行执行（`extensions.md:979`）；`ctx.hasUI` 判断有没有人可问。
- **嵌套调用同样过 `tool_call`**：codemode 脚本里调工具、MCP、`reachesTools` 都走同一套（`extensions.md:2794`，`agent-session.ts:839-840` 把 parentId 传入）。所以单点策略不会被"绕一层"逃掉。
- 其它门：`user_bash`（用户 `!cmd` 可拦截，`extensions.md:1078`）；`session_before_switch` 等 `before_*` 事件可 `{cancel:true}`（`examples/extensions/confirm-destructive.ts:11-25`）；bash 工具 `spawnHook` 可改 command/cwd/env（`extensions.md:2433`，`examples/extensions/bash-spawn-hook.ts`）；各内建工具支持可替换 `operations`（Gondolin 用它把 read/write/edit/bash 全部路由到 micro-VM，`examples/extensions/gondolin/index.ts:445-500`）。

### 1.3 官方示例：审批/门禁都是扩展
- `examples/extensions/permission-gate.ts:11-33`：正则匹配 `rm -rf`/`sudo`/`chmod 777` → `ctx.ui.select("Allow?")`；**无 UI 时默认拒绝**（`:20-23`）。
- `examples/extensions/protected-paths.ts:11-26`：write/edit 命中 `.env`、`.git/`、`node_modules/` 直接 block。
- `examples/extensions/plan-mode/`：只读"计划模式"。`index.ts:22-23` 两组工具集；`:112/116` 用 `setActiveTools` 切换并记住切换前的集合；`:162` `Ctrl+Alt+P` 快捷键；`:168-178` 在 `tool_call` 里对 bash 做**白名单**（`utils.ts:7-100`：先 DESTRUCTIVE 黑名单再 SAFE 白名单，两者都要过）；`:121` `appendEntry("plan-mode", ...)` 持久化，恢复会话时还原。
- `examples/extensions/preset.ts:1-60`：命名预设 = {模型, thinkingLevel, tools, instructions}；`/preset`、`--preset`、`Ctrl+Shift+U` 轮换；全局 `~/.pi/agent/presets.json` + 项目 `.pi/presets.json` 合并（项目优先）。**这是 pi 里最接近"可切换档位"的东西。**
- MCP 注解：`extensions.md:2772-2779`，工具带 `readOnlyHint/destructiveHint/openWorldHint`，缺省按"不只读、可能破坏、可能开放世界"，文档直接给了"像 Codex 那样决定哪些调用要确认"的示例。**提示不被验证**（只是策略输入）。
- 对话框 `blockedKind`（`extensions/types.ts:119-125`）：`confirm()` 默认标成 `"permission"`，通过 OSC 7501 告诉外层宿主"正在等批准"（`interactive-mode.ts:3007`）——即"等待批准"是一等的状态，宿主可据此做通知。

### 1.4 Project trust（唯一内建信任门）
- 受保护资源：`.pi/settings.json`、`.pi/mcp.json`、`.pi/{extensions,skills,prompts,themes}`、`.pi/SYSTEM.md|APPEND_SYSTEM.md`、当前目录及祖先的 `.agents/skills`（`CA/docs/security.md:37-45`；检测：`CA/src/core/trust-manager.ts:189-215`，只有裸 `.pi` 目录不触发）。
- **决策顺序**（`CA/src/core/project-trust.ts:48-98`，文档 `security.md:59-73`）：`--approve/--no-approve` → 用户级/CLI 扩展的 `project_trust` 事件（首个 yes/no 获胜，`remember:true` 才落盘）→ `~/.pi/agent/trust.json` 里**最近的祖先目录**决策（`trust-manager.ts:36-64,217-240`，路径规范化）→ 全局 `defaultProjectTrust`（`ask|always|never`，默认 ask，**只能在 agent 目录设置里改**，`CA/docs/settings.md:39`）→ 交互提示。
- 提示选项（`trust-manager.ts:77-101`）：Trust / Trust parent folder / Trust 仅本会话 / Do not trust / Do not trust 仅本会话。——**作用域 = 目录树；持久度 = 会话级或落盘**。
- 非交互模式（print/json/rpc）：无决策则按 `defaultProjectTrust`，`ask`/`never` 都当作不信任（`CA/src/core/project-trust.ts:88-90`，`!hasUI` 返回 false；`always` 则直接信任；`security.md:77-82`）。
- 刻意的缺口：`AGENTS.md`/`CLAUDE.md` 上下文文件**不受 trust 管**（`security.md:57`，`SECURITY.md:17-20` 承认无法防 prompt 注入）；`sessionDir` 在 trust 之前读取（`security.md:31`）。
- 扩展自己不受 trust 约束：用户级扩展在进程内运行、拥有同样权限（`security.md:3,90`）；包安装推荐 `--ignore-scripts`（`README.md:40`）；项目包只在 trust 后安装加载（`CA/docs/packages.md:21-23`）；MCP 项目配置同理，并建议"带凭据的服务放用户级文件"（`CA/docs/mcp.md:32,74`）。

### 1.5 环境变量与密钥
- 凭据：`~/.pi/agent/auth.json`；`key` 可写成 `!command`，进程内缓存、不落盘解析值（`CA/docs/providers.md:14-20,77-88`）。MCP 的 `env`/`headers` 支持 `${VAR}` 与整值 `!command`（`mcp.md:82`），OAuth 令牌存 `~/.pi/agent/mcp-auth.json`（`mcp.md:140`）。
- 给模型工具的环境：bash 工具只额外注入 `PI_SESSION_ID/PI_MODEL/...`（`CA/docs/environment-variables.md:22-32`）；**但子进程默认继承整个宿主环境**（`containerization.md:14` Gondolin 行："commands inherit host environment variables"）——pi 不做密钥隔离，靠容器代理替换（Docker Sandboxes 的 proxy 在请求出沙箱时换入真 key，`containerization.md:12,84-86`）。
- 分享会话前要自查：会话里可能含密钥（`security.md:93`）。

### 1.6 codemode 沙箱
- 模型写的 JS 跑在 QuickJS(WASM) 里：无 Node API、无文件系统、无网络、无定时器；**唯一能力是调用注入的工具**；256MB 内存、可设 `timeout_ms`、最多 2 个 worker（`CA/docs/codemode.md:7,16,237-239`；`packages/codemode/README.md:3`）。能力模型 = **object-capability**：给了哪些 `tools.*` 就只有哪些权力，且每次嵌套调用仍过 `tool_call`（见 1.2）。

### 1.7 apps（p2/p3/p4）与 chord 的权限模型
- **chord 的 principal**：每次调用有 principal，由连接层盖章、由 app 定类型（`packages/chord/README.md` 要点 5；`docs/design.md:627` p2 的 `owner(access: local|relay|device) / guest(session, mode, grant revision) / server`）；客户端传的 principal 字段一律覆盖（`decisions.md:509`）。
- **授权在路由处**：`host.route(Kind, { authorize(principal, address), resolve })`，`authorize` 在任何东西启动前运行（`decisions.md:85-86`）；untrusted link 默认，`trusted:true` 需显式（`decisions.md:1235`）。
- **撤销 = 重新认证**：`revokedBy(principal) → Revocation[]`，`host.revoke()` 关闭所有相关对象和连接；**权限级别变更（write→read）等价于撤销旧授权**，客户端重连后重新认证，不做原地改权（`decisions.md:155-158`；`design.md:664-683`）。
- **Ticks**：成员只对"被授予了对应 tick 的调用者"存在，如 `manage: {gives:["write","export"]}`（`design.md:710-721`）——细粒度能力位。
- **跑在代表某 principal 的工作要带上授权依据**：核心把 grant 存为数据，从授权方状态对账，grant 消失就中止 job、撤回问题、丢弃排队输入，崩溃后同样成立（`decisions.md:377-380`）。
- **p2 TUI 沙箱**：服务端下发的代码跑在 `--permission` 且零授权的子进程里，env 为空，私有空目录，stdin/out 为管道；先前 worker 方案被两次逃逸，故改为子进程（`decisions.md:2344-2349,2427-2440`；`apps/p2/README.md:171,195`）。副作用类动作（剪贴板、开 URL、下载）是**launcher 动作，需授权或在 launcher 自绘界面确认，界面展示精确数据**（`apps/p2/README.md:181-184`）。
- **Questions 服务**（设计稿）：`confirm/select/text` 三种问题，`Policy: first | quorum | all`，`Scope: session | owner`；明确把"tool approval：agent 跑危险工具前 owner 允许或拒绝（p2 目前没有）"列为同形状需求（`apps/p2/docs/questions.md:5-17`）。客户端能力（相机/剪贴板）也走 owner 状态里的"请求-应答"，而不是让客户端当 provider（`decisions.md:3092-3097`）——**这与我们"手机作为 Hi、Agent 来请求上下文"同构**。
- Guest 分级：Read/write guest 可取消 run、归档 subagent；Provider/Envs 仅 owner（`apps/p2/README.md:91,98,309`）。p3/p4 本地控制面"信任边界即 OS 用户"（`apps/p3/README.md:35`）。
- Discord 绑定：会话被锁进 sandbox，"what the session may use" 是链接时选的能力清单（`apps/p2/docs/discord.md:29-38`）。

## 2. 背后的设计模式

| 问题 | pi 的答案 |
|---|---|
| 策略放哪里 | **内核只暴露一个 beforeToolCall 钩子**；策略是可替换的扩展（用户级、进程内）。强隔离放在进程外（容器/VM/OS permission）。 |
| 两层信任 | ① *加载信任*（project trust：哪些仓库资源能进来，目录树作用域，落盘到 `trust.json`）；② *动作信任*（tool_call 门，完全交给扩展）。两者故意解耦。 |
| 默认姿态 | 本地、单用户、YOLO；非交互时危险动作默认拒绝（permission-gate:20-23）、trust 默认不加载（`CA/src/core/project-trust.ts:88-90`）。**无人可问时 fail-closed。** |
| 运行时切换 | 切**工具集**（`setActiveTools`，模型看不到就调不了）+ 切**钩子内的模式变量**（plan 模式）+ 命令/快捷键/preset；状态用 `appendEntry` 进会话，resume 可还原；切换前的集合要保存以便还原（plan-mode/index.ts:112-116）。 |
| 决定的记忆与作用域 | 仅 project trust 有持久化（目录前缀 + 会话级/永久）；tool_call 门例子**都不记忆**，每次问。 |
| 能力而非许可 | codemode：给什么 tool 就有什么权力；chord：principal + tick + 路由 authorize，权限变更=撤销重连。 |
| 不信任客户端传来的身份/数据 | chord 重盖 principal；untrusted link 严格校验；服务端代码在零授权子进程里。 |

## 3. OpenClaw 在 pi 之上叠的层（官方文档）

OpenClaw 嵌入 pi，把"没有权限系统"补成了四层。**每层只能收窄，不能放宽**（`tools/multi-agent-sandbox-tools`）。

1. **Tool policy**（收窄链，8 级）：`tools.profile` → provider profile → 全局 `tools.allow/deny` → provider allow/deny → 每 agent `agents.entries.*.tools.allow/deny` → agent+provider → `tools.sandbox.tools` → `tools.subagents.tools`。支持 `group:*` 简写；允许清单最终为空则不发给模型。注意：`exec` 仍是 shell，真正只读须同时 deny `exec/process` 或 `workspaceAccess: "ro"|"none"`。
2. **Sandbox**：`agents.defaults.sandbox.mode = off | non-main | all`；`scope = agent | session | shared`；`backend = docker | podman | ssh | openshell | crabbox`；`workspaceAccess`。Gateway 留在宿主，只有工具执行进沙箱。`openclaw sandbox explain` 能解释"此会话生效的 mode / 工具策略 / 该改哪个键"。
3. **Exec approvals**（沙箱里的 agent 要在宿主上跑命令时）：
   - `mode`：`deny | allowlist | ask | auto | full`（auto = 白名单命中直接过，未命中交给 reviewer 返回 allow/deny/ask）；默认 gateway/node 为 `full`，sandbox host 为 `deny`。
   - `ask`：`off | on-miss | always`；`askFallback`（默认 `deny`）：需要问但没 UI 或超时怎么办。
   - 生效策略 = `tools.exec.*` 与宿主 approvals 默认值**取更严者**；approvals 只能收紧。
   - 白名单按 agent 存（`agents.<id>.allowlist`：`pattern` 二进制 glob + 可选 `argPattern` 正则 + `lastUsedAt`），存 SQLite；**"Always allow here" 绑定精确 argv + 工作目录**；`strictInlineEval` 让 `python -c`/`node -e` 永远要批准；`always` 模式下"永久允许"也不免问。
   - 批准请求事件 `exec.approval.requested` 广播给操作端（Control UI/macOS app/聊天），`exec.approval.resolve` 回写；Matrix 用 ✅一次 / ♾️永久 / ❌拒绝 反应；**cron 自动化的批准请求不发聊天渠道，只发已连接的批准客户端**。
4. **Elevated**：`tools.elevated` / `/elevated full` 让 exec 逃出沙箱，**仅当请求策略与宿主文件都解析为 `security:full + ask:off` 才免批准**；`/exec security=full ask=off <task>` 只对**当前这一条消息**生效，且受会话/宿主策略再约束；仅授权发送者可用。硬禁用 exec 用 tool policy deny。

## 4. 对 ANet Hi 可直接借鉴的机制

产品负责人要求"支持用户 trigger 切换释放的权限和信任程度"。映射：**手机是 owner/批准端，Agent（家机/云）是请求方；长期记忆在手机上，是被保护资产。**

1. **单一拦截点**（pi `beforeToolCall`）：Agent 侧所有"向手机要东西/代手机做事"的调用（取记忆、取上下文、触发动作）进同一个 `authorize(principal, capability, args)`；嵌套/批量调用也走它（pi `extensions.md:2794`）。策略可换，内核不变。
2. **信任档位（preset）**：把档位定义成命名预设 = {可见能力集, 默认动作 allow/ask/deny, 记忆可见范围}，用户一键切换。建议 4 档（对照 OpenClaw `mode`）：
   - **Locked/只读**（≈deny + plan）：Agent 只能看到已授权的少量公开上下文，不能写、不能执行。
   - **Ask 每次**（≈ask:always）：每次请求都推到 Activity 批准。
   - **Ask 未见过的**（≈allowlist + ask:on-miss，默认）：命中授权规则静默通过，未命中才问。
   - **Trusted/Open**（≈full + ask:off）：仅限用户显式开启、带到期时间。
   切换 = pi `setActiveTools` 思路：**不是在拦截时才拒绝，而是把不该有的能力从 Agent 可见集合里去掉**；同时在拦截点兜底。
3. **只能收窄的叠加链**（OpenClaw 8 级链）：全局档位 → 每个 Agent/设备 → 每条会话/任务 → 一次性。后者只能更严；"这条消息临时放开"（`/exec` 单消息作用域）做成**一次性升级**，用完自动回落。
4. **决定的记忆与作用域**（pi trust.json 最近祖先 + OpenClaw argv+cwd 绑定）：选项固定为 *仅这一次 / 本任务 / 此 Agent 的此类上下文（带到期）/ 永远*；规则绑定"Agent 身份 + 能力 + 范围（主题/时间窗/记忆类别）"，不是绑定模糊名字；永远选项必须可在设置里列出、撤销、看 `lastUsedAt`。"永久允许"不覆盖 `always` 档。
5. **无人可问时 fail-closed**（permission-gate:20-23；`askFallback: deny`）：手机离线/锁屏/超时，请求保持挂起或拒绝，绝不自动放行。批准请求要有超时与明确的过期状态。
6. **批准是一等状态**（pi `blockedKind:"permission"`；OpenClaw `exec.approval.requested`）：Activity 里的"需要你批准"就是这个；通知白名单第一类（与 design R4 一致）。自动化触发的请求只发到批准端，不转发到不安全渠道。
7. **撤销 = 重新认证**（chord `decisions.md:155-158,377-380`）：降级档位或撤销某 Agent 授权时，断开其会话、令其重连重新鉴权；排队中的请求/任务按授权数据对账后作废（崩溃后同样成立）。不做"原地改权"。
8. **两层信任分离**（pi project trust vs tool_call）：①*来源信任*：新配对的家机/Agent 首次出现要显式配对并展示指纹（pi-env `scanHostKey/acceptHostKey` 同理，`packages/env/README.md`），之后才谈能力；②*动作信任*：每次能力调用的审批。Agent 带来的指令/技能/工具清单属于"项目配置"，未信任前不加载。
9. **能力注解驱动默认**（MCP annotations，`extensions.md:2772-2779`）：每个能力声明 `readOnly / destructive / openWorld`，缺省按最坏处理；档位据此决定哪些默认放行（只读+本地）、哪些必问（外发、写入、破坏）。注解不被信任，仅作策略输入。
10. **密钥不进 Agent 可见范围**（pi `!command` 取密钥、Docker Sandboxes proxy 换 key）：DeepSeek token 由我们服务端/代理持有，客户端只持短期凭据；永远不把凭据写进会话/记忆，导出前提示脱敏（`security.md:93`）。
11. **对象能力式的上下文请求**（chord 不让客户端当 provider，`decisions.md:3092-3097`；questions 服务）：Agent 向手机"请求上下文"= owner 状态里的一条 request，手机端展示并回写答案，答案按 schema 校验；Agent 永远拿不到句柄，只拿到被批准的那一份数据。
12. **解释工具**（OpenClaw `sandbox explain`）：设置里提供"为什么这个请求被放行/拒绝"：展示命中的档位、规则、层级。降低用户对多层策略的困惑，也是排错入口。
13. **提示注入现实**（pi 自承无法防护）：把记忆/外部内容里的指令视为不可信输入；高危能力（外发、写入、批量导出）即使在高信任档也保留确认或限速；不要把"用户在看 transcript"当安全边界。

## 5. 注意与取舍

- pi 的"无审批"适合开发者本机；ANet Hi 面向普通人且持有**个人记忆**，必须自带审批层，**不能直接沿用 pi 的默认姿态**。可沿用的是它的"单钩子 + 可换策略 + 项目信任"架构。
- 正则黑名单（permission-gate、plan-mode）只是演示，易绕过；我们应以**能力白名单 + 注解**为主，而非字符串匹配 shell。
- OpenClaw 文档页面中 `/approve` 语法、safe bins 细节未在抓取内容中完整出现（见其 exec-approvals-advanced / CLI approvals），本文未引用。

## 复核记录

日期：2026-12-01。对照 `refs/pi`（a68fa7b）核对。

已修正：
1. §1.4 / §2 中裸写的 `project-trust.ts:88-90`、`project-trust.ts:88` 有歧义（存在 `cli/project-trust.ts` 68 行、`core/project-trust.ts` 98 行、`examples/extensions/project-trust.ts` 三个同名文件），已改为 `CA/src/core/project-trust.ts:88-90`，并注明该处实为"无 UI 则返回 false"；`defaultProjectTrust:"always"` 直接信任（`:80-82`）。
2. 决策顺序补充两个源码细节：(a) 若目录下没有需要 trust 的资源，直接返回已存决策或 `true`（`core/project-trust.ts:53-55`），不进入后续链；(b) 扩展 `project_trust` 事件只在传入 `extensionsResult` 时触发。

已核实无误（抽查 path:line 与原文）：`README.md:88`；`SECURITY.md:5-6`；`security.md:3,7,19,31,33,57,59-82,93`；`cli.md:132`；`agent-session.ts:740-767,839-840`（`tool_call` 抛错 = 阻断，`extensions.md:3263` 明文 "fail-safe"）；`extensions.md:973-1010,2772-2779,2794`（含"兄弟调用先串行预检再并发""`event.input` 可改且不重新校验"）；`permission-gate.ts:20-23`；`protected-paths.ts`；`plan-mode/index.ts:22-23,112-116,121,162,168-178`；`preset.ts` 的 `Ctrl+Shift+U` 与全局/项目合并；`extensions/types.ts:119-125` 与 `interactive-mode.ts:3007` 的 `blockedKind:"permission"`；`codemode.md` 的 256MB、2 个 worker、无 Node API。

补充限定：
- `tool_call` 多 handler 时**首个返回 `block:true` 的获胜并短路**；非 block 的返回值被后者覆盖（`core/extensions/runner.ts:1261-1279`）。设计 PolicyEngine 时若要"最严者胜"，需自己合并，不能照搬该语义。
- 单点拦截点保护"嵌套调用"依赖 `ctx.executeTool` 路径（`extensions.md:2790-2794`）；pi 自己承认扩展与内核同进程同权限，这个钩子是**策略点而非安全边界**，我们的 PolicyEngine 需在进程/信任域之外（网关或 Swift 原生层）再兜底。

未能核实：§3 OpenClaw 全部内容（外部文档）；chord/p2 `decisions.md` 行号仅抽查存在性（同名文件 chord 与 p3 各一份，引用的是 `packages/chord/docs/decisions.md`）。
