import Foundation
import HiCore
import HiDesign
import SwiftUI

// UX v3 契约类型（WP0 拥有；WP1/2/3 只读）。

/// 发送意图（§5.2）。输入行的意图行三个词，发送键发出当前选中的那个。
enum SendIntent: String, CaseIterable, Sendable, Identifiable {
    case keep, ask, handOver
    var id: String { rawValue }
    /// V3Composer 表里的 key（`intent.keep` / `intent.ask` / `intent.hand`）。
    var labelKey: String {
        switch self { case .keep: "intent.keep"; case .ask: "intent.ask"; case .handOver: "intent.hand" }
    }
}

/// `+` 菜单的六行（§5.4）。
enum AttachVerb: String, CaseIterable, Sendable, Identifiable {
    case photo, screenshot, tell, camera, paste, link
    var id: String { rawValue }
    var labelKey: String { "attach." + (self == .screenshot ? "shot" : rawValue) }
}

/// 需要 UI 呈现的系统选择器。`NoteSession.attach(_:)` 设置，`ComposerZone` 呈现后调用 `session.pickerHandled()`。
enum PickerRequest: Equatable, Sendable { case photos, screenshots, camera }

/// 一次发送的回执（`send()` 返回；`id` 是已落盘的条 id，Ask / 交给代理没有）。
struct SendReceipt: Equatable, Sendable {
    var id: String?
    var intent: SendIntent
    var text: String
    var at: Date
}

/// 按住松手保存的语音：5 秒内可 `session.undoVoice()`。
struct VoiceUndo: Equatable, Sendable {
    var id: String
    var expiresAt: Date
}

/// 抽屉里的目的地（§6.2：三个标签 + 一个齿轮）。
enum StripDestination: String, CaseIterable, Hashable, Sendable {
    case memory, tasks, agents, settings
    /// V3Strip 表里的标题 key。
    var titleKey: String { "tab." + rawValue }
}

/// 跨 WP 的导航请求。**WP1/WP2 发出，WP3（`HiRootView`）消费并清空**（`session.route`）。
enum ShellRoute: Equatable, Sendable {
    case openStrip
    case closeStrip
    case tab(StripDestination)
    /// 打开配对流程（`Pair now`）。
    case pairing
    /// 回到便笺并滚到某条（Memory 结果点击）。
    case note(jumpTo: String)
    /// Memory 页打开到某一天（日标记点击）。
    case memory(day: Date)

    // MARK: UX v4（WP0 加入，冻结）。消费者各自只清除自己处理的路由（`session.routeHandled()`）。
    /// 左侧菜单。消费者：`V4Root`（WP3）。
    case openMenu
    case closeMenu
    /// 切到某个兄弟页 / 回首页。消费者：`V4Root`（WP3）。
    case go(MenuDestination)
    /// 打开某条的 Peek 抽屉（Trace 点按 / Memory 行）。消费者：`HomeStage`（WP2）。
    case peek(String)
    /// 日历抽屉。消费者：`V4Root`（WP3）。
    case calendar
    /// 搜索抽屉（可带初始查询）。消费者：`V4Root`（WP3）。
    case search(String?)
    /// 回首页并把这句话当作 Ask 发送（搜索里的 "Ask Hi: …"）。消费者：`HomeStage`（WP2）。
    case ask(String)
}

/// 需要给用户看一句话的瞬时状态。**用 key 而不是已渲染的字符串**，所以语言实时切换时也对。
/// 文案在 V3Thread 表：`err.save` / `nothing.paste` / `perm.mic.denied`…（`.text` 例外，是引擎给的现成字符串）。
enum SessionNotice: Equatable, Sendable {
    case saveFailed
    case nothingToPaste
    case micDenied
    case cameraUnavailable
    case voiceStartFailed
    case noSpace
    case text(String)

    var threadKey: String? {
        switch self {
        case .saveFailed: "err.save"
        case .nothingToPaste: "nothing.paste"
        case .micDenied: "perm.mic.denied"
        case .noSpace: "err.nospace"
        case .voiceStartFailed: "err.voice"
        case .cameraUnavailable: "err.camera"
        case .text: nil
        }
    }
}

/// 搜索 / Memory 结果的一行。
struct MemoryHit: Identifiable, Equatable, Sendable {
    var id: String
    var at: Date
    var kind: MemoryItem.Kind
    var text: String
}

/// 粘贴结果。
enum PasteOutcome: Equatable, Sendable { case attached, appendedText, nothing }

/// 待发送的附件（输入区上方一行行文字 + `x`）。
struct PendingAttachment: Identifiable {
    var id = UUID().uuidString
    var title: String
    var icon: LucideIcon
    var value: Attachment
}

struct ScrollRequest: Equatable {
    var id: String
    var anchor: UnitPoint
    var animated: Bool
    var token: Int
}
