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
/// | `settings-computers` / `settings-computers-confirm` | Settings: the paired Inbox and the paired ANet Local computer that brought it; the second opens the computer's removal confirmation (add `-HiScrollTo settings-inbox`) |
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
            s.menu.drawer = .bg
        }
        // Phase 4.4: the computer paired through ANet Local, with the Inbox it brought, beside the paired Inboxes.
        for name in ["settings-computers", "settings-computers-confirm"] {
            DebugScenes.register(name: name) { s in
                V4NodeScenes.ensureFakeNode()
                guard let hub = s.hub, let c = await seed(vault: s.store.vault, hub: hub) else { return }
                LocalComputers.shared = LocalPairScenes.computers(inbox: c)
                s.menu.destination = .settings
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
            case "task": if let t = c.taskRefs().first { s.menu.drawer = .task(t) }
            case "conversation":
                // The owner allowed the test run in the app and answered the question: the decisions join the conversation.
                guard let t = c.taskRefs().first else { break }
                for r in c.store.requests(taskRef: t) where r.state == .open {
                    if r.isApproval { _ = await hub.resolve(r.id, .allow, scope: .once, channel: .inApp) }
                    else { _ = await c.answer(r.id, .choose(choice: 0, choices: nil, text: nil, values: nil)) }
                }
                s.menu.drawer = .task(t)
            default: break
            }
            s.refreshToday()
        }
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
