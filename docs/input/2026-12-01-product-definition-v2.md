# ANet Hi 产品定义 v2 — 产品负责人提供，2026-12-01（第二轮）

> 原文为带配图的长文，这里保留全部产品主张，去掉配图链接。同轮口头决策写在最前面。

## 本轮口头决策
- **长期记忆存在手机本机**（推翻了"记忆库放家机"的提议）。
- **整套系统严格低侵入、低摩擦**：由我们替用户完成行为和采集，用户不需要为了记录而操作。

## 名称
**ANet Hi**，Hi = **Human Interface**。AgentNetwork 解决 Agent↔Agent，ANet Hi 解决 Human↔AgentNetwork。
不是 AI 聊天、不是笔记、不是远程控制，而是人进入自己数字世界的统一入口。
口号：Say Hi to your network. / 随时记录，随时想起，随时行动。 / Your context. Your agents.

## 01 产品定义：三件事，不再加一级功能
- **Capture**：把我看到、听到、想到的记下来。
- **Recall**：理解我的历史、知识、经历与想法。
- **Command**：让整个 Agent Network 帮我做事。
闭环：采集→任务输入；任务结果→新的记忆。隐私贯穿全程，不是独立功能。

## 02 App 形态：三个界面，取消传统底部 Tab
1. **Hi**（首页）："What's on your mind?" 统一输入：说、写、拍、记录、下发任务。底部显示 "Your network is connected"。
2. **Memory**：统一个人 Context 时间线 + 自然语言记忆检索（Ask your memory…）。
3. **Activity**：任务、结果、进度、授权（Needs your attention / In progress / Completed）。
首页是 Hi，左上或右上进入 Memory 和 Activity。设备管理、配对、隐私、模型配置全部二级页面；用户可以完全不知道背后有多少 Agent。

## 03 Capture
原则：**用户不应该为了记录一件事情特意打开 ANet Hi。**
内部模块名（不上首页）：
- **Hi Voice**：长按 Action Button 录音；灵感/讨论/会议/指令；自动转录、主题、说话人区分、关联历史。
- **Hi Snap**：系统截屏，配置自动化后自动入库；识别文字、代码、网址、商品、联系人、事件。
- **Hi Screen**：录屏+录音（Show & Tell）。
- **Hi Lens**：锁屏/控制中心直接拍文档、白板、设备、名片、商品；拍摄时可口述需求。
- **Hi Share**：分享链接、文字、视频、图片、PDF、音频、文件；默认直接保存，不填标题不选文件夹。
- **Hi Note**：打开即写，无富文本工具栏；支持 Siri、快捷指令、剪贴板主动导入。

系统入口默认行为：
| 入口 | 默认行为 |
|---|---|
| Action Button | 快速录音 |
| 双击背面 | 主动采集当前画面 |
| 系统截屏 | 自动入库（可选） |
| 锁屏控件 | 快速录音、拍照 |
| 控制中心 | 录屏、录音、快速文字 |
| Share Sheet | Remember / Command |
| Siri | 记事、查询、下发任务 |
| Dynamic Island | 录音状态、任务进度 |
| Apple Watch | 快速语音记事、任务审批 |
| Spotlight | 搜索个人 Context |
| Safari Extension | 网页全文采集 |
（需按调研结果真机验证。）

## 04 Show & Tell（最想做深）
人与人沟通是"指着一个东西说：你看这里，我想这样做"。录屏+口述结束后自动生成：屏幕关键帧及文字、GitHub 项目信息、用户语音及任务意图、相关历史 Context；动作 Remember / Execute。
**屏幕就是 Context，声音就是 Intent。** 适用于开发、产品设计、商务、购物调研、视频创作。

## 05 Memory：不做笔记，做个人记忆
不要文件夹，不要用户维护标签。只有时间线 + 系统自动形成的主题关联（如：推理优化 / KV Cache / 分布式计算）。
两个月后问"我们是不是讨论过某种 KV Cache 共享方案？当时怎么决定的？后来测试结果怎么样？"——回答要附具体录音时间点、原始截图、参考论文、Agent 执行结果。
**每条 Memory 可继续交互**：详情页有系统理解、完整转录、关联记忆、数据权限；下方 "Continue with this context"：生成 PRD / 查找相关调研 / 让桌面 Agent 建原型。交互深度 = 每条信息都可被延伸、关联、理解、使用。

## 06 Command
ANet Hi 不自己实现 Agent 功能，调用用户已有的所有 Agent；可显式指定，也可 ANet 自动路由（Server / Office / Coding / Memory / IoT Agent、多 Agent 协同）。
任务不限于聊天 Session：关手机 Agent 继续；异常或需授权时通过推送、Activity、系统控件交互。
**统一 Task Object**：原始指令、Context 引用、执行 Agent、权限范围、执行状态、结果、审计记录；可追加要求、暂停、取消、重新分配、查看过程。复用 AgentNetwork 身份、发现、路由、可信执行。

## 07 记住还是执行
同一个输入框，模式 **Auto / Remember / Execute**；默认 Auto，自动识别记忆/查询/任务，无法确认时请用户选；高风险操作仍须独立授权。
**分享和截屏默认 Remember**，不能因为网页里有指令就擅自执行。

## 08 隐私：底层竞争力
Local-first & Privacy-native。Personal Context Vault（本地或用户指定私域）→ Whisper Privacy Engine（鉴敏、权限校验、脱敏、数据最小化）→ 本地模型 / 可信 Agent / 外部模型 → Local Rehydration（复敏、原始引用恢复、外发检查）。
UI 默认安全，只在必要时交互；**Privacy Inspector** 可看：原始数据→脱敏外发→复敏结果。脱敏不等于匿名，需结合关联风险、任务需求、接收方信任等级决定是否必须本地模型。隐私机制应成为所有 ANet Agent 访问个人 Context 的必经机制。

## 09 架构
ANet Hi / Desktop / Web → **ANet Context SDK**（采集、Context Object、任务接口）→ **Context Engine**（记忆、检索、关联、理解）+ **Privacy Engine**（鉴敏、脱敏、复敏、授权）→ **AgentNetwork**（Route · Trust · Execute）→ Personal Agents / TokenBox / kLLM。
开放：用户可只用自己的 Mac 当节点、用其他厂商模型。TokenBox 长期有机会成为个人 Context Server。

## 10 v0.1 只做这十项
1. 快速录音（Action Button、后台录音、转录）
2. 自动截图入库（系统自动化、OCR、去重）
3. 录屏＋录音（Show & Tell）
4. 快速拍照（锁屏入口、图片理解）
5. 系统分享（链接、图片、文字、文件）
6. 快速文字（打开即输入）
7. Memory Timeline
8. Ask Memory（自然语言检索及原始引用）
9. ANet Command（配对、任务下发、进度及结果）
10. Privacy Core（本地加密、鉴敏、脱敏复敏及授权）

明确不做：通用聊天机器人、Agent 市场、社交、IoT 控制面板、模型广场、复杂知识库编辑器、日程管理、独立办公套件。

## 11 一天的使用
08:30 早餐想到点子：按 Action Button 说 20 秒。10:20 开会一键录音，自动提取决策和待办。12:40 文章分享给 Hi 继续浏览。15:10 录屏口述，服务器 Agent 开始测试。18:30 回家路上收到完成通知，查看并批准后续。22:00 问 Hi：今天有哪些值得关注的事？还有什么没做完？
**用户可能只真正打开两三次 App，却使用了十几次 ANet Hi。**

## 12 竞争力
| 层次 | 核心竞争力 |
|---|---|
| 用户体验 | 极低摩擦的采集与任务下发 |
| 长期价值 | 持续积累且真正可用的个人 Context |
| 技术壁垒 | 跨 Agent 互联、可信授权、隐私增强推理 |
**界面极简，Context 极深，背后的 Agent 能力无限扩展。**
