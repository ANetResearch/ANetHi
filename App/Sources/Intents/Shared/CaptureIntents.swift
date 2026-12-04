import AppIntents
import Foundation
import HiCore

// 控制中心 / 锁屏控件、Live Activity 按钮、Siri 共用的 Intent（App 与 Widget 扩展同时编译，执行在 App 进程）。
// 注意：AppShortcutsProvider 与问 Hi 等只在 App 目标（App/Sources/Intents/*.swift）。

/// 一键录音（Action Button / 快捷指令 / Siri `录一段`）。
/// AudioRecordingIntent 要求录音期间存在 Live Activity（由 LiveActivityBridge 负责启动）。
struct StartVoiceCaptureIntent: AudioRecordingIntent {
    static let title: LocalizedStringResource = "Record with Hi"
    static let description = IntentDescription("Start recording. When you finish, it’s transcribed and saved as a memory.")
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let start = HiRuntime.shared.startVoice { try await start(.shortcut) }
        return .result()
    }
}

/// 控制中心「录一段」开关：开 = 开始录，关 = 停并保存。锁屏下不需解锁（§10.1）。
struct ToggleRecordingIntent: SetValueIntent, AudioRecordingIntent {
    static let title: LocalizedStringResource = "Record with Hi"
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @Parameter(title: "Recording") var value: Bool

    @MainActor
    func perform() async throws -> some IntentResult {
        if value {
            if let start = HiRuntime.shared.startVoice { try await start(.control) }
        } else {
            await HiRuntime.shared.stopVoice?()
        }
        return .result()
    }
}

/// Live Activity 上的 `[■ 停止]`：不开 App。
struct StopVoiceCaptureIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Hi recording"
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @MainActor
    func perform() async throws -> some IntentResult {
        await HiRuntime.shared.stopVoice?()
        return .result()
    }
}

/// "Ask Hi / 问 Hi" (doc 20 section 3; round 5): the Action Button's entry, also the Control, Back Tap (through Shortcuts) and
/// Siri. Opens Hi straight into listening: the app comes to the front (Face ID first when locked: starting the mic from the Lock
/// Screen is not available to third-party apps) and the microphone starts in `perform`, before Home has drawn. Run again while
/// listening (the second press) = end it. What was said goes through the normal router.
struct ListenIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Hi"
    static let description = IntentDescription("Open ANet Hi and start listening. Press again to finish; Hi also stops when you stop talking.")
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let listen = HiRuntime.shared.listen { await listen(false) } else { HiRuntime.shared.pendingRoute = "listen" }
        return .result()
    }
}

/// The same "Ask Hi", run by the Ask Hi control (`AskHiControl`: Settings > Action Button > Controls, or Control Center). Its own
/// type only so that Hi knows the press came from the control: Settings' Action Button row turns to "Control reached Hi" only
/// then, not after a Siri or Back Tap run (round 5 review). Not listed in Shortcuts (`ListenIntent` is the one to use there).
struct AskHiControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Hi"
    static let description = IntentDescription("Open ANet Hi and start listening. Press again to finish; Hi also stops when you stop talking.")
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var isDiscoverable: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let listen = HiRuntime.shared.listen { await listen(true) } else { HiRuntime.shared.pendingRoute = "listen.control" }
        return .result()
    }
}

/// 控制中心「快速写」：打开 Hi，键盘聚焦（§10.1）。
struct OpenHiNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Hi quick note"
    static let description = IntentDescription("Open ANet Hi and start typing.")
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor
    func perform() async throws -> some IntentResult {
        HiRuntime.shared.pendingRoute = "note"
        return .result()
    }
}

/// 控制中心「讲给 Hi」：打开 Hi 并进入 Show & Tell 流程（系统选择器需要在前台）。
struct TellHiIntent: AppIntent {
    static let title: LocalizedStringResource = "Tell Hi"
    static let description = IntentDescription("Open ANet Hi and show it your screen while you explain.")
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor
    func perform() async throws -> some IntentResult {
        HiRuntime.shared.pendingRoute = "tell"
        return .result()
    }
}

/// 控制中心「锁定 Hi」：T0，Hi 拒绝一切下指令，只采集（会议 / 借手机）。
struct ToggleLockIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Lock Hi"
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @Parameter(title: "Locked") var value: Bool

    func perform() async throws -> some IntentResult {
        HiLock.isOn = value
        return .result()
    }
}

/// Live Activity：`允许一次 / 拒绝`（仅低 / 中风险；高风险 LA 上根本不渲染按钮，且指令中心也会拒绝远程批准）。
struct ApprovalDecisionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Decide approval"
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Approval") var approvalID: String
    @Parameter(title: "Allow") var allow: Bool

    init() {}
    init(approvalID: String, allow: Bool) { self.approvalID = approvalID; self.allow = allow }

    @MainActor
    func perform() async throws -> some IntentResult {
        // The agent's controller applies Settings > Agents > "Allow once from the Lock Screen" and the risk rule (risk 2+ never from here).
        if let p = HiRuntime.shared.presence {
            _ = allow ? await p.allowOnce(approvalID: approvalID) : await p.deny(approvalID: approvalID)
        } else {
            _ = await HiRuntime.shared.decideApproval?(approvalID, allow)
        }
        return .result()
    }
}

/// Live Activity：T3 生效期间的 `收回`。
struct RevokeAutopilotIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Revoke autopilot"
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Task") var taskID: String

    init() {}
    init(taskID: String) { self.taskID = taskID }

    @MainActor
    func perform() async throws -> some IntentResult {
        HiRuntime.shared.revokeAutopilot?(taskID)
        return .result()
    }
}
