#if DEBUG
import Foundation
import HiCore

/// ANet Inbox scenes (phase 4.1): a client over a `FakeInbox` in memory, on the app's own vault and hub (no fixture), so the Approvals page,
/// the Tasks page and the drawers show exactly what a sync produces. Run with `-HiInboxFake` (the runtime then builds no Inbox client of its own).
///
/// | Scene | Shows |
/// |---|---|
/// | `inbox-tray` | Approvals: a medium-risk approval, a high-risk one (hold), a question with free text |
/// | `inbox-question` | the question drawer |
/// | `inbox-task` | an agent task: what waits for the owner, the steps, the composer |
/// | `inbox-conversation` | the same task after the owner answered in the app: milestones, the agent's text, decisions here and on another device, the owner's message |
/// | `inbox-form` | a form of two questions: one choice with explanations, one multiple choice |
/// | `inbox-pair` | the Pair drawer at the Inbox confirm step |
/// | `local-pair` / `local-pair-old` / `local-pair-notjoined` / `local-pair-hint` | ANet Local's pairing code: the confirm step with the computer's Inbox, without it, the result when the Inbox did not join, and the invite step that follows "Pair the Inbox" |
/// | `bg-drawer-inbox` | the Background drawer with an Inbox paired: reminders come from the app (silent wakes only) |
/// | `settings-computers` / `settings-computers-confirm` | This phone: the paired Inbox and the paired ANet Local computer that brought it; the second opens the computer's removal confirmation |
/// | `inbox-sessions` | contract 1.2: the Tasks page with Claude Code sessions, one row each (waiting for you, working) |
/// | `inbox-session` | a session's turns: the owner's prompts, a background task's notification, steps, results, the request that waits |
/// | `inbox-session-resume` | an ended session the Inbox lets this phone continue: "Continue on ink-mac" |
/// | `inbox-session-off` | a session whose Inbox does not share conversations: the line on who can turn it on |
/// | `inbox-transcript` / `inbox-transcript-edit` | the session's conversation: turns, collapsed tool rows, subagent work folded under its task; the second with an Edit opened (its diff and input) |
///
/// `-HiFocus 1` brings the keyboard up on the question drawer's answer field.
@MainActor
enum InboxScenes {
    static func register() {
        scene("inbox-tray", .approvals, drawer: nil)
        scene("inbox-question", .approvals, drawer: "question")
        scene("inbox-task", .tasks, drawer: "task")
        scene("inbox-conversation", .tasks, drawer: "conversation")
        scene("inbox-form", .approvals, drawer: "form", form: true)
        // Contract 1.2: sessions, turns, the conversation, resume.
        sessionScene("inbox-sessions", drawer: nil)
        sessionScene("inbox-session", drawer: "session")
        sessionScene("inbox-session-resume", drawer: "resume")
        sessionScene("inbox-session-off", drawer: "session", transcripts: false)
        sessionScene("inbox-transcript", drawer: "transcript")
        sessionScene("inbox-transcript-edit", drawer: "transcript")
        DebugScenes.register(name: "inbox-pair") { s in
            V4NodeScenes.ensureFakeNode()
            s.menu.destination = .tasks
            s.menu.drawer = .pair
        }
        // Phase 4.3: ANet Local's pairing code, with (`local-pair`) and without (`local-pair-old`) the computer's Inbox, and the result
        // when the Inbox did not join (`local-pair-notjoined`). The Pair drawer reads the scene name for its first step.
        for name in ["local-pair", "local-pair-old", "local-pair-notjoined", "local-pair-hint"] {
            DebugScenes.register(name: name) { s in
                V4NodeScenes.ensureFakeNode()
                s.menu.destination = .tasks
                s.menu.drawer = .pair
            }
        }
        // Phase 4.4: with an Inbox paired the Background drawer says that reminders come from the app.
        DebugScenes.register(name: "bg-drawer-inbox") { s in
            V4NodeScenes.attach(.ready)
            s.debugPaired = true
            guard let hub = s.hub, await seed(vault: s.store.vault, hub: hub) != nil else { return }
            s.menu.destination = .agents
            s.menu.openThisPhone(.background, inPlace: true)
        }
        // Phase 4.4: the computer paired through ANet Local, with the Inbox it brought, beside the paired Inboxes.
        for name in ["settings-computers", "settings-computers-confirm"] {
            DebugScenes.register(name: name) { s in
                V4NodeScenes.ensureFakeNode()
                guard let hub = s.hub, let c = await seed(vault: s.store.vault, hub: hub) else { return }
                LocalComputers.shared = LocalPairScenes.computers(inbox: c)
                s.menu.destination = .agents
                s.menu.openThisPhone()
                s.refreshToday()
            }
        }
    }

    /// The pairing text the `inbox-pair` scene starts from.
    static var pairText: String {
        "anet-inbox:1;aid=bafyreih4w3kq2mqn7xg5rj6tqzv3yb2lq4c7a5xk3ufdm6s2ov5hpe4ziy;code=K7QM-4XPA-29;name=ink-mac;exp=\(Int(Date().timeIntervalSince1970) + 600)"
    }

    private static func scene(_ name: String, _ page: MenuDestination, drawer: String?, form: Bool = false) {
        DebugScenes.register(name: name) { s in
            s.menu.destination = page
            guard let hub = s.hub, let c = await seed(vault: s.store.vault, hub: hub, form: form) else { return }
            switch drawer {
            case "question": if let q = c.questions.first(where: { ($0.ask?.freeBytes ?? 0) > 0 && $0.ask?.form != InboxAsk.formQuestions }) { s.menu.drawer = .question(q.id) }
            case "form": if let q = c.questions.first(where: { $0.ask?.form == InboxAsk.formQuestions }) { s.menu.drawer = .question(q.id) }
            case "task": if let t = c.taskRefs().first { s.menu.openTask(t, inPlace: true) }
            case "conversation":
                // The owner allowed the test run in the app and answered the question: the decisions join the conversation.
                guard let t = c.taskRefs().first else { break }
                for r in c.store.requests(taskRef: t) where r.state == .open {
                    if r.isApproval { _ = await hub.resolve(r.id, .allow, scope: .once, channel: .inApp) }
                    else { _ = await c.answer(r.id, .choose(choice: 0, choices: nil, text: nil, values: nil)) }
                }
                s.menu.openTask(t, inPlace: true)
            default: break
            }
            s.refreshToday()
        }
    }

    private static func sessionScene(_ name: String, drawer: String?, transcripts: Bool = true) {
        DebugScenes.register(name: name) { s in
            s.menu.destination = .tasks
            s.debugPaired = true                                          // the Inbox counts as paired, as the runtime counts it
            guard let hub = s.hub, let seeded = await seedSessions(vault: s.store.vault, hub: hub, transcripts: transcripts) else { return }
            let refs = seeded.1
            switch drawer {
            case "session": s.menu.openTask(refs.waiting, inPlace: true)
            case "resume": s.menu.openTask(refs.ended, inPlace: true)
            case "transcript": s.menu.openFullConversation(refs.waiting, inPlace: true)
            default: break
            }
            s.refreshToday()
        }
    }

    /// Pairs a fresh fake Inbox of contract 1.2 and plays three Claude Code sessions into it: one ended yesterday (the Inbox lets this
    /// phone continue it), one waiting for an approval after three turns (an owner's prompt, a background task's notification, an owner's
    /// prompt with subagent work, an edit and a test run), and one working in another directory. Then it syncs, lists the sessions,
    /// opens the waiting one with its conversation, and fetches its edit in full.
    static func seedSessions(vault: Vault, hub: CommandHub, transcripts: Bool) async -> (InboxCenter, (waiting: String, ended: String))? {
        guard let store = try? InboxVault(vault: vault) else { return nil }
        for p in store.peers() { try? store.remove(p.aid) }
        let now = Int64(Date().timeIntervalSince1970)
        let fake = FakeInbox(name: "ink-mac")
        await fake.set(transcripts: transcripts, resume: true)
        let client = InboxANetClient(store: store, transport: fake, texts: InboxWiring.texts, deviceName: { "iPhone" })
        InboxWiring.attachForScenes(client: client, hub: hub)
        guard (try? await client.pair(await fake.pairText)) != nil else { return nil }
        let zh = LanguageStore.current.rawValue.hasPrefix("zh")
        func L(_ en: String, _ cn: String) -> String { zh ? cn : en }
        let until = now + 1800

        // Yesterday: release notes, ended.
        await fake.setNow(now - 26 * 3600)
        let b = await fake.startSession(prompt: L("Write the release notes for 0.6.0 from the merged pull requests.", "根据已合并的拉取请求编写 0.6.0 的发布说明。"), label: "anet-card-yaka")
        await fake.milestone(b.task, L("Collect the merged pull requests", "收集已合并的拉取请求"), n: 1, of: 2)
        await fake.advance(240)
        await fake.finish(b.task, text: L("The release notes for 0.6.0 are in `docs/releases/0.6.0.md`: three features, five fixes and one known issue.",
                                          "0.6.0 的发布说明已写入 `docs/releases/0.6.0.md`：3 项新功能、5 项修复、1 个已知问题。"))
        await fake.advance(60)
        await fake.endSession(b.session)

        // Forty minutes ago: the soak test's panic.
        await fake.setNow(now - 2400)
        let a = await fake.startSession(prompt: L("The soak test panics in the cache layer after about two hours. Find the cause and fix it.",
                                                  "浸泡测试运行约两小时后在缓存层崩溃。找出原因并修复。"), label: "anet-card-yaka")
        await fake.agentText(a.session, L("I will start with the panic trace in the soak log.", "先查看浸泡测试日志里的崩溃堆栈。"))
        await fake.milestone(a.task, L("Find the cause", "查找原因"), n: 1, of: 2)
        let grep = await fake.toolCall(a.session, name: "Bash", label: L("Show the panic trace", "显示崩溃堆栈"),
                                       input: #"{"command": "grep -n -A12 panic logs/soak.log | tail -40", "description": "Show the panic trace"}"#)
        await fake.toolDone(a.session, grep)
        let read = await fake.toolCall(a.session, name: "Read", label: "internal/cache/cache.go", input: #"{"file_path": "internal/cache/cache.go"}"#)
        await fake.toolDone(a.session, read)
        await fake.advance(400)
        await fake.milestone(a.task, L("Fix the eviction loop", "修复淘汰循环"), n: 2, of: 2)
        await fake.advance(200)
        await fake.finish(a.task, text: L("The eviction loop deleted entries while another goroutine read the map. Eviction now takes the write lock, and `go test ./internal/cache` passes.",
                                          "淘汰循环在其他 goroutine 读取映射时删除条目。现在淘汰前会先取得写锁，`go test ./internal/cache` 已通过。"))
        await fake.advance(600)
        let t2 = await fake.startTurn(a.session, prompt: "<task-notification>soak run</task-notification>", origin: "system", title: L("Background task finished", "后台任务已完成"))
        await fake.advance(20)
        await fake.finish(t2, text: L("The two-hour soak run finished without a panic.", "两小时的浸泡测试已完成，没有再崩溃。"))
        await fake.advance(300)
        let t3 = await fake.startTurn(a.session, prompt: L("Add a regression test for the eviction race, then run the whole suite with the race detector.",
                                                           "为淘汰竞态补一个回归测试，然后用竞态检测运行全部测试。"))
        await fake.milestone(t3, L("Write the regression test", "编写回归测试"), n: 1, of: 2)
        let task = await fake.toolCall(a.session, name: "Task", label: L("Find similar map iterations", "查找类似的映射遍历"))
        await fake.agentText(a.session, L("Searching for range loops that delete from a shared map.", "搜索在共享映射上边遍历边删除的循环。"), sub: true)
        let g = await fake.toolCall(a.session, name: "Grep", label: "for .* := range .*entries", sub: true)
        await fake.toolDone(a.session, g)
        await fake.agentText(a.session, L("Two other loops follow the pattern; both hold the lock already.", "另有两处循环采用相同写法，均已持有锁。"), sub: true)
        await fake.toolDone(a.session, task)
        let editInput = #"{"file_path": "internal/cache/cache_test.go", "old_string": "func TestEviction(t *testing.T) {", "new_string": "func TestEvictionRace(t *testing.T) {\n\tc := New(8)\n\t…\n}\n\nfunc TestEviction(t *testing.T) {"}"#
        let editDiff = [
            "--- a/internal/cache/cache_test.go", "+++ b/internal/cache/cache_test.go", "@@ -41,6 +41,18 @@",
            "+func TestEvictionRace(t *testing.T) {", "+    c := New(8)", "+    var wg sync.WaitGroup", "+    for i := 0; i < 64; i++ {",
            "+        wg.Add(1)", "+        go func(i int) { defer wg.Done(); c.Put(i, i); c.Get(i - 1) }(i)", "+    }", "+    wg.Wait()", "+}", "+",
            " func TestEviction(t *testing.T) {", "-    c := New(1)", "+    c := New(2)", "     c.Put(1, 1)",
        ].joined(separator: "\n")
        let edit = await fake.toolCall(a.session, name: "Edit", label: "internal/cache/cache_test.go", input: editInput, diff: editDiff)
        await fake.toolDone(a.session, edit)
        await fake.agentText(a.session, L("The test fails without the fix and passes with it. Running the whole suite next.", "该测试在修复前失败、修复后通过。接下来运行全部测试。"))
        await fake.milestone(t3, L("Run the whole suite", "运行全部测试"), n: 2, of: 2)
        _ = await fake.toolCall(a.session, name: "Bash", label: L("Run the whole suite with the race detector", "用竞态检测运行全部测试"),
                                input: #"{"command": "go test -race ./...", "description": "Run the whole suite with the race detector"}"#)
        await fake.advance(30)
        _ = await fake.ask(t3, text: L("Run go test -race ./...", "运行 go test -race ./..."),
                           ask: InboxAsk(type: "approval", risk: 1, category: "exec", expires: until, options: ["Allow once", "Deny"], deny: 1,
                                         scopes: ["once", "task", "session"], reason: L("Runs a command", "运行命令"), detail: "go test -race ./..."))

        // Five minutes ago: documentation, working in another directory.
        await fake.setNow(now - 300)
        let c = await fake.startSession(prompt: L("Update the hub address section of the user guide to match the new connection status line.",
                                                  "更新用户指南中 Hub 地址一节，使其与新的连接状态行一致。"), label: "anet-docs")
        await fake.milestone(c.task, L("Read the current guide", "阅读现有指南"), n: 1, of: 2)
        _ = await fake.toolCall(c.session, name: "Read", label: "docs/guide/hub.rst")
        await fake.setNow(now)

        _ = await client.sync(deadline: Date().addingTimeInterval(30), background: false)
        await client.refreshSessions()
        let key = InboxIDs.key(fake.aid)
        let waiting = InboxRefs.session(key, a.session), ended = InboxRefs.session(key, b.session)
        await client.openSession(waiting)
        await client.openSession(ended)
        if transcripts {
            await client.transcript(waiting, .newest)
            _ = await client.entry(waiting, seq: edit)
        }
        guard let center = InboxWiring.center else { return nil }
        center.reload()
        hub.reload()
        return (center, (waiting, ended))
    }

    /// Pairs a fresh fake Inbox and plays a short session of two agents into it, then syncs.
    static func seed(vault: Vault, hub: CommandHub, form: Bool = false) async -> InboxCenter? {
        guard let store = try? InboxVault(vault: vault) else { return nil }
        for p in store.peers() { try? store.remove(p.aid) }                 // a fresh start every run
        let start = Int64(Date().timeIntervalSince1970) - 1500
        let fake = FakeInbox(name: "ink-mac")
        let client = InboxANetClient(store: store, transport: fake, texts: InboxWiring.texts, deviceName: { "iPhone" })
        InboxWiring.attachForScenes(client: client, hub: hub)
        guard (try? await client.pair(await fake.pairText)) != nil else { return nil }
        await fake.setNow(start)                                           // the session below began 25 minutes ago
        let zh = LanguageStore.current.rawValue.hasPrefix("zh")
        func L(_ en: String, _ cn: String) -> String { zh ? cn : en }
        let until = Int64(Date().timeIntervalSince1970) + 1800

        let fw = await fake.startTask(title: L("Update the firmware version and run the host tests", "更新固件版本号并运行主机测试"), host: "ink-mac")
        await fake.advance(60)
        await fake.milestone(fw, L("Bump the version", "更新版本号"), n: 1, of: 3)
        await fake.advance(60)
        let edit = await fake.ask(fw, text: L("Edit firmware/version.h", "修改 firmware/version.h"),
                                  ask: InboxAsk(type: "approval", risk: 1, category: "write", expires: until, options: ["Allow once", "Deny"], deny: 1,
                                                scopes: ["once", "task"], reason: L("Writes a file", "写入文件"), detail: "firmware/version.h"))
        await fake.advance(30)
        await fake.answerFromOtherDevice(edit, choice: 0, device: "AA74")
        await fake.advance(60)
        await fake.say(fw, L("The version is now 0.6.0. The host tests come next.", "版本号已更新为 0.6.0，接下来运行主机测试。"))
        await fake.advance(60)
        await fake.milestone(fw, L("Run the host tests", "运行主机测试"), n: 2, of: 3)
        await fake.advance(30)
        _ = await fake.ask(fw, text: L("Run npm test", "运行 npm test"),
                           ask: InboxAsk(type: "approval", risk: 1, category: "exec", expires: until, options: ["Allow once", "Deny"], deny: 1,
                                         scopes: ["once", "task", "timed"], reason: L("Runs a command", "运行命令"), detail: "npm test (packages/firmware)"))
        await fake.advance(30)
        _ = await fake.ask(fw, text: L("Which release channel should the update go to?", "这次更新发布到哪个渠道？"),
                           ask: InboxAsk(type: "choice", risk: 0, expires: until, options: [L("Stable", "稳定版"), L("Pre-release", "预发布"), L("Skip", "跳过")],
                                         deny: 2, form: "question", free: 500))

        let clean = await fake.startTask(title: L("Clean the build directory", "清理构建目录"), host: "build-box")
        await fake.advance(30)
        _ = await fake.ask(clean, text: L("Delete build/ (31 files)", "删除 build/（31 个文件）"),
                           ask: InboxAsk(type: "approval", risk: 2, category: "delete", expires: until, options: ["Allow once", "Deny"], deny: 1,
                                         reason: L("Deletes files", "删除文件"), detail: "build/"))

        if form {
            await fake.advance(30)
            _ = await fake.ask(clean, text: L("Two questions before the clean-up", "清理前的两个问题"),
                               ask: InboxAsk(type: "choice", risk: 0, expires: until, options: ["Answer", "Skip"], deny: 1, form: "questions", questions: [
                                   InboxQuestion(text: L("Which tests should run afterwards?", "清理后运行哪些测试？"), header: L("Tests", "测试"), options: [
                                       InboxQOption(label: L("Host tests", "主机测试"), desc: L("On this computer, about 2 minutes.", "在这台电脑上运行，约 2 分钟。")),
                                       InboxQOption(label: L("Device tests", "设备测试"), desc: L("Needs the board connected, about 10 minutes.", "需要连接开发板，约 10 分钟。"))]),
                                   InboxQuestion(text: L("Where should the summary go?", "摘要发到哪里？"), header: L("Summary", "摘要"), options: [
                                       InboxQOption(label: L("Pull request", "拉取请求")), InboxQOption(label: L("Release notes", "发布说明")),
                                       InboxQOption(label: L("Team channel", "团队频道"))], multi: true)]))
        }

        let docs = await fake.startTask(title: L("Summarise the open pull requests", "汇总未合并的拉取请求"), host: "ink-mac")
        await fake.advance(30)
        await fake.finish(docs, text: L("Three pull requests are open. Two wait for review; one has failing tests.", "有 3 个拉取请求未合并：2 个等待评审，1 个测试未通过。"))

        _ = await client.sync(deadline: Date().addingTimeInterval(30), background: false)
        let ref = InboxRefs.task(InboxIDs.key(fake.aid), fw)
        _ = await client.say(ref, L("Also update the release notes.", "顺便更新发布说明。"))
        guard let center = InboxWiring.center else { return nil }
        center.reload()
        hub.reload()
        return center
    }
}

/// ANet Local's pairing code as 0.3.2 shows it (the example of local-core-api, with the computer named in the scene's language).
@MainActor
enum LocalPairScenes {
    static let aid = "bafyreidm3c7aqp2tq5x4lwn6hy2gk7m4zr5ub3vj6sefa2wqk6ul7xcnde"

    static func uri(inbox: Bool) -> String {
        let name = LanguageStore.current.rawValue.hasPrefix("zh") ? "林的 MacBook Pro" : "Lin's MacBook Pro"
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let n = name.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
        let e = Int(Date().timeIntervalSince1970) + 300
        var u = "anet-local://pair?v=1&k=phone&o=3f9a1c2b&s=q3Jv8Y0mXcR2b7tN5kLwZ1sA9dF4gH6jP0eU3iO8yTc&g=a1b2c3d4"
            + "&n=\(n)&h=Lins-MacBook-Pro.local&a=192.168.1.20&p=47300&aid=\(aid)&e=\(e)"
        if inbox { u += "&ia=\(aid)&in=\(n)&ic=1.1" }
        return u
    }

    /// Settings' computer list for the scenes: the scene's computer, paired three days ago, with the Inbox the scene adopted.
    static func computers(inbox c: InboxCenter) -> LocalComputers {
        let name = LanguageStore.current.rawValue.hasPrefix("zh") ? "林的 MacBook Pro" : "Lin's MacBook Pro"
        let row = LocalComputers.Row(id: "a1b2c3d4", name: name, host: "Lins-MacBook-Pro.local", pairedAt: Date().addingTimeInterval(-3 * 86_400),
                                     inboxAID: c.peers.first?.aid)
        let rows = LockedRows([row])
        return LocalComputers(source: .init(load: { rows.get() }, unpair: { id in rows.remove(id) }),
                              inboxes: { Dictionary(c.peers.map { ($0.aid, $0.name) }, uniquingKeysWith: { a, _ in a }) },
                              removeInbox: { aid in await c.remove(aid) })
    }
}

/// Rows a scene's computer list keeps in memory.
nonisolated final class LockedRows: @unchecked Sendable {
    private let lock = NSLock()
    private var rows: [LocalComputers.Row]
    init(_ rows: [LocalComputers.Row]) { self.rows = rows }
    func get() -> [LocalComputers.Row] { lock.withLock { rows } }
    func remove(_ id: String) { lock.withLock { rows.removeAll { $0.id == id } } }
}
#endif
