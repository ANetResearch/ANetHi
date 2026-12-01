import ActivityKit
import AppIntents
import Foundation
import HiCore

/// 录音 / 录屏进行中的 Live Activity（灵动岛 + 锁屏）。App 与 Widget 扩展共用。
nonisolated struct CaptureActivityAttributes: ActivityAttributes {
    enum Mode: String, Codable, Hashable { case voice, screen }

    struct ContentState: Codable, Hashable {
        var startedAt: Date
        var paused: Bool = false
    }

    var mode: Mode
}

/// App 进程里注册的运行时；Widget 扩展里为 nil。
/// 控件/快捷指令触发的 Intent 在 App 进程里执行时通过它调用录音器等。
@MainActor
final class HiRuntime {
    static let shared = HiRuntime()
    var startVoice: (@MainActor (MemoryEntrySource) async throws -> Void)?
    var stopVoice: (@MainActor () async -> Void)?
    var ingestScreenshots: (@MainActor () async throws -> Int)?
    var pendingRoute: String?
}

enum MemoryEntrySource: String { case control, actionButton = "action_button", shortcut, app }

// MARK: - Intents（App 与扩展共同编译，执行在 App 进程）

/// 一键录音：Action Button / 控制中心 / 锁屏 / Siri / 快捷指令。
/// AudioRecordingIntent 要求录音期间存在 Live Activity（由录音器负责启动）。
struct StartVoiceCaptureIntent: AudioRecordingIntent {
    static let title: LocalizedStringResource = "Hi 录音"
    static let description = IntentDescription("开始录音，录完自动转写并存为记忆。")
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let start = HiRuntime.shared.startVoice {
            try await start(.shortcut)
        }
        return .result()
    }
}

struct StopVoiceCaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "停止 Hi 录音"
    static var supportedModes: IntentModes { .background }

    @MainActor
    func perform() async throws -> some IntentResult {
        await HiRuntime.shared.stopVoice?()
        return .result()
    }
}

/// 打开 Hi 并聚焦输入框（快速文字）。
struct OpenHiNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Hi 快速文字"
    static let description = IntentDescription("打开 ANet Hi，直接开始输入。")
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor
    func perform() async throws -> some IntentResult {
        HiRuntime.shared.pendingRoute = "note"
        return .result()
    }
}

/// 截屏入库：配合 iOS 27 快捷指令"截屏"自动化；也可在打开 App 时手动/自动运行。
/// 不依赖自动化传入图片：按水位线从相册"截屏"相簿取新图（design v1 §4 #2）。
struct IngestScreenshotsIntent: AppIntent {
    static let title: LocalizedStringResource = "Hi 收录新截屏"
    static let description = IntentDescription("把新截的屏幕截图存为 ANet Hi 记忆。")
    static var supportedModes: IntentModes { .background }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        let n = try await HiRuntime.shared.ingestScreenshots?() ?? 0
        return .result(value: n)
    }
}

/// 把一段文字存为记忆（Siri / 快捷指令 / 剪贴板）。
struct RememberTextIntent: AppIntent {
    static let title: LocalizedStringResource = "记到 ANet Hi"
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "内容") var text: String

    func perform() async throws -> some IntentResult {
        try HiPaths.spool.write(.init(kind: .text, entry: .shortcut, userText: text))
        return .result()
    }
}

struct HiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartVoiceCaptureIntent(), phrases: ["用 \(.applicationName) 录音", "\(.applicationName) 录音"],
                    shortTitle: "Hi 录音", systemImageName: "waveform")
        AppShortcut(intent: OpenHiNoteIntent(), phrases: ["打开 \(.applicationName) 记一下", "\(.applicationName) 记一下"],
                    shortTitle: "快速文字", systemImageName: "square.and.pencil")
        AppShortcut(intent: IngestScreenshotsIntent(), phrases: ["\(.applicationName) 收录截屏"],
                    shortTitle: "收录截屏", systemImageName: "camera.viewfinder")
        AppShortcut(intent: RememberTextIntent(), phrases: ["记到 \(.applicationName)"],
                    shortTitle: "记一句话", systemImageName: "text.badge.plus")
    }
}
