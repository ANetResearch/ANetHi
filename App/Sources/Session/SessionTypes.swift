import Foundation
import HiCore
import HiDesign
import HiIntent
import SwiftUI

// UX v3 契约类型（WP0 拥有；WP1/2/3 只读）。

/// `+` 菜单的六行（§5.4）。
enum AttachVerb: String, CaseIterable, Sendable, Identifiable {
    case photo, screenshot, tell, camera, paste, link
    var id: String { rawValue }
    var labelKey: String { "attach." + (self == .screenshot ? "shot" : rawValue) }
}

/// 需要 UI 呈现的系统选择器。`NoteSession.attach(_:)` 设置，`HomeComposer` 呈现后调用 `session.pickerHandled()`。
enum PickerRequest: Equatable, Sendable { case photos, screenshots, camera }

/// 一次发送的回执（`send()` 返回）：做了什么（`IntentOutcome`）与文字。`id` 是已落盘的条 id（记下 / 提醒），其余没有。
struct SendReceipt: Equatable, Sendable {
    var id: String?
    var mode: IntentMode
    var text: String
    var at: Date
}

/// 按住松手保存的语音：5 秒内可 `session.undoVoice()`。
struct VoiceUndo: Equatable, Sendable {
    var id: String
    var expiresAt: Date
}

/// 跨 WP 的导航请求。**WP2/WP3 发出，`V4Root` / `HomeStage` 消费并清空**（`session.route`）。
enum ShellRoute: Equatable, Sendable {
    /// 打开配对流程（`Pair now`）。
    case pairing
    /// 回到首页并打开某条的 Peek（Memory 结果点击）。消费者：`HomeStage`。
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

    // MARK: Links and notification taps (ia-spec 3.9, lane ia-h3). Consumer: `V4Root`.
    /// Opens a screen of the tab navigation through `MenuState.open(route:)` (a task from a link or a notification).
    case open(Route)
    /// Opens a request through `MenuState.openRequest(_:)`: its task with the request in view, or All requests. An empty id opens
    /// All requests.
    case request(String)
}

/// 需要给用户看一句话的瞬时状态。**用 key 而不是已渲染的字符串**，所以语言实时切换时也对。
/// 文案在 V3Thread 表：`err.save` / `nothing.paste` / `perm.mic.denied`…（`.text` 例外，是引擎给的现成字符串）。
enum SessionNotice: Equatable, Sendable {
    case saveFailed
    case nothingToPaste
    case micDenied
    /// The camera is off for Hi (+ > Camera): the Stage shows "Camera is off." with Open Settings (round 5 review).
    case cameraDenied
    case cameraUnavailable
    case voiceStartFailed
    case noSpace
    case text(String)

    var threadKey: String? {
        switch self {
        case .saveFailed: "err.save"
        case .nothingToPaste: "nothing.paste"
        case .micDenied: "perm.mic.denied"
        case .cameraDenied: nil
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

/// 待发送的附件（输入区上方一行行文字 + `x`）。`signals` = 加入时在本机读出的 OCR / 场景（意图规格 7），缓存在这里，发送时只读。
struct PendingAttachment: Identifiable {
    var id = UUID().uuidString
    var title: String
    var icon: LucideIcon
    var value: Attachment
    /// 来自「截图」入口（或截图相册）：att 词表里是 `screenshot` 而不是 `image`。
    var isScreenshot = false
    var signals: MediaSignals?
    /// 正在分析（OCR / 分类）；发送时最多等一小会儿。
    var analyzing = false
}

struct ScrollRequest: Equatable {
    var id: String
    var anchor: UnitPoint
    var animated: Bool
    var token: Int
}
