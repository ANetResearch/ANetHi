import HiAgent
import HiCore
import SwiftUI

/// 指令中心的创建：`CommandHub` + ANet 客户端 + 本地化的落库批注文字。v3 的线程把它的状态画成句子（`Thread/SlipContent.swift`）。
enum CommandBootstrap {
    @MainActor static func start(model: AppModel) {
        HarnessHost.shared.configure(vault: model.vault)
        HarnessHost.llmConfigProvider = { [weak model] in await MainActor.run { model?.settings.llmConfig } }
        let privacy = model.privacy
        HarnessHost.privacyProvider = {
            // UserDefaults is thread-safe; the key and its default (on) are HiSettings.allowSensitive's.
            let allow = UserDefaults.standard.object(forKey: "privacy.allowSensitive") as? Bool ?? true
            return HiKernelFactory.PrivacyInputs(policy: SensitivePolicy(sendRedactedSensitive: allow), detectors: privacy.detectors())
        }
        LocalAgent.shared.env = LocalAgent.production(model: model)
        let hub = HarnessHost.shared.adoptHub { CommandHub(vault: model.vault, client: makeClient(vault: model.vault), texts: CommandStrings.texts) }
        hub.onChange = { [weak model] days in
            guard let model else { return }
            model.noteStore.refresh(days: days)
        }
        model.commandCenter = hub
        HarnessHost.shared.attach(hub: hub)       // replays inbound tasks that arrived before the UI existed
        hub.start()
        LiveActivityBridge.shared.attach(hub)      // Agent / 审批 Live Activity（未配对不启动）
        Task { await LocalAgent.shared.resume() }   // 上次没跑完的本机运行回到 Stage
        PresenceWiring.toaster = { [weak model] in model?.toaster.show($0) }
        InboxWiring.open = { [weak model] in model?.pendingShellRoute = $0 }       // a tapped ANet Inbox notification
        PresenceWiring.start()                      // 状态流 -> 唯一的 Live Activity、位置、断网续跑（文档 17 §10）
    }

    /// 今天：未配对。DEBUG 且开启演示 Agent（启动参数 `-HiDemoAgent`，或档案里的 `demo_agent` 设置）时用演示客户端。
    /// 常驻运行时（`harness.enabled`，缺省关）：打开且有运行时 -> 节点客户端（未配对时行为与 `UnpairedANetClient` 相同）；否则 `UnpairedANetClient`。
    @MainActor static func makeClient(vault: Vault) -> any ANetClient {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-HiDemoAgent") || ((try? vault.value(for: "demo_agent")) ?? nil) == "1" {
            return DemoANetClient(vault: vault, script: CommandStrings.demoScript)
        }
        #endif
        return HarnessHost.shared.makeClient()      // harness.enabled == false -> UnpairedANetClient
    }
}



/// 落库的批注文字与演示脚本（落盘时的语言）。
enum CommandStrings {
    static var texts: CommandTexts {
        var t = CommandTexts()
        t.queuedNote = cL("Not on ANet yet · queued, will send once paired")
        t.resultNote = { agent in cL("From \(agent) Agent · saved to memory") }
        t.suggestAlways = cL("You always allow this kind of request · allow it for this task?")
        t.handedNote = V4.node("task.handed")
        t.deliveredNote = V4.node("task.delivered")
        t.notAcceptingNote = V4.node("pair.notyet")
        t.failedNote = cL("Didn't finish · retry or hand it to another agent")
        t.authReason = cL("Confirm autopilot for this task")
        return t
    }

    static var demoScript: DemoScript {
        var s = DemoScript()
        s.stepFind = cL("Found demo.key")
        s.stepDraft = cL("Drafted the email")
        s.stepSend = cL("Waiting to send…")
        s.stepSent = cL("Sent the email")
        s.approvalSummary = cL("Send an email to xiaolin@example.com")
        s.approvalDetail = cL("14 lines · attachment demo.key (2.1 MB)")
        s.approvalReason = cL("Sends outside")
        s.approvalPreview = cL("Hi ‹PERSON_1›, the demo is attached. See you Friday.")
        s.p0Summary = cL("Send the original text of 1 memory outside")
        s.p0Detail = cL("The unredacted text leaves this phone")
        s.p0Reason = cL("Original text")
        s.resultTitle = cL("Sent the demo to Xiaolin")
        s.resultBody = cL("Sent the demo to Xiaolin (14:22)")
        return s
    }
}
