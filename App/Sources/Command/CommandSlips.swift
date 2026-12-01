import HiCore
import SwiftUI

/// WP4 入口：创建 CommandHub（指令中心）、选择 ANet 客户端、注册条内容 provider。
///
/// provider 返回的是**整张条**（含 `HiSlip` 外框：标签栏、章、动作 chip）。WP3 只负责外面的页边栏时间/来源图标与条下方的批注。
/// 覆盖 `.taskDraft / .task / .approve / .result`。
enum CommandSlips {
    @MainActor static func register(into registry: SlipRegistry, model: AppModel) {
        let hub = CommandHub(vault: model.vault, client: makeClient(vault: model.vault), texts: CommandStrings.texts)
        hub.onChange = { [weak model] days in
            guard let model else { return }
            model.noteStore.refresh(days: days)
        }
        model.commandCenter = hub
        hub.start()
        LiveActivityBridge.shared.attach(hub)      // WP6：Agent / 审批 Live Activity（未配对不启动）
        registry.register(CommandSlipProvider(hub: hub))
    }

    /// 今天：未配对。DEBUG 且开启演示 Agent（启动参数 `-HiDemoAgent`，或档案里的 `demo_agent` 设置）时用演示客户端。
    @MainActor static func makeClient(vault: Vault) -> any ANetClient {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-HiDemoAgent") || ((try? vault.value(for: "demo_agent")) ?? nil) == "1" {
            return DemoANetClient(vault: vault, script: CommandStrings.demoScript)
        }
        #endif
        return UnpairedANetClient()
    }
}

@MainActor
final class CommandSlipProvider: SlipContentProvider {
    let hub: CommandHub
    init(hub: CommandHub) { self.hub = hub }
    func ownsChrome(for slip: SlipModel) -> Bool { true }

    func content(for slip: SlipModel) -> AnyView? {
        switch slip.kind {
        case .taskDraft: AnyView(TaskDraftSlipView(slip: slip, hub: hub))
        case .task: AnyView(TaskProgressSlipView(slip: slip, hub: hub))
        case .approve: AnyView(ApprovalSlipView(slip: slip, hub: hub))
        case .result: AnyView(ResultSlipView(slip: slip))
        default: nil
        }
    }
}

/// 落库的批注文字与演示脚本（落盘时的语言）。
enum CommandStrings {
    static var texts: CommandTexts {
        var t = CommandTexts()
        t.queuedNote = cL("Not on ANet yet · queued, will send once paired")
        t.resultNote = { agent in cL("From \(agent) Agent · saved to memory") }
        t.suggestAlways = cL("You always allow this kind of request · allow it for this task?")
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
