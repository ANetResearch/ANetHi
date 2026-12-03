import Foundation
import HiCore

// 公开 API（规格 §4、§7、§8.3）：
//   DecisionContextBuilder.build(_:) -> DecisionContext   从会话里活的状态（via、Stage 占用者与年龄、上一次发送、agent、附件与它们的媒体信号、链接、文字）
//                                                        拼出判别的输入。纯函数，无任何 UI / 平台依赖，`DecisionContextTests` 守护。
//   ContextInput / AttachmentSignal / SendRecord / KeptNote   builder 的输入。
//   StageSnapshot / ReplyTarget / StageMapper                 StageOccupant -> 规格 §4 的 stage 取值，以及 reply 要送到哪儿。
//   AttachmentMapping                                        Attachment -> att 词表；链接 -> `域名 · 标题`。

/// reply 的去向：发送时 Stage 上的那个占用者（或刚记下的那条）。
public enum ReplyTarget: Sendable, Equatable {
    case approval(String)
    /// 本机 agent 停在 `ask` 上的那次运行（任务 id）。
    case agentAsk(String)
    /// 本机 agent 正在做（或暂停着）的那次运行（任务 id）：回复 = 改方向（`steer`，文档 17 §4），在下一个回合边界交给它。
    case run(String)
    /// Ask 的回答（条 id）：回复 = 同一线程的追问。
    case answer(String)
    /// 对话回答（chat id）。
    case chat(String)
    /// 刚记下的那条（id）：回复 = 补充 / 更正这条。
    case note(String)
}

public struct StageSnapshot: Sendable, Equatable {
    public var kind: StageKind
    /// 占用者上台的时间；`kind == .empty` 时没有意义。
    public var since: Date?
    public var target: ReplyTarget?

    public init(kind: StageKind = .empty, since: Date? = nil, target: ReplyTarget? = nil) {
        self.kind = kind
        self.since = since
        self.target = target
    }

    public static let empty = StageSnapshot()
}

/// 上一次发送：用户上一次发送所用的模式与时间（含手选）。
public struct SendRecord: Sendable, Equatable {
    public var mode: IntentMode
    public var at: Date
    public init(mode: IntentMode, at: Date) {
        self.mode = mode
        self.at = at
    }
}

/// 刚记下的一条（记下 / 提醒）。`stage = note` 与 reply 的“补充这条”用它。
public struct KeptNote: Sendable, Equatable {
    public var id: String
    public var at: Date
    public init(id: String, at: Date) {
        self.id = id
        self.at = at
    }
}

public enum StageMapper {
    /// Ask 的回答 id 以 `ask_` 开头；对话回答（不入库）用这个前缀。
    public static let chatPrefix = "chat_"
    /// 刚记下的一条在这个时间内仍算“还在眼前”（规格 §4：`stage = note` = 最近几分钟内记下、仍可见）。
    public static let noteWindow: TimeInterval = 600

    /// Stage 占用者 -> 快照。`since` = 占用者上台的时间（调用方记）；`lastKept` 在 Stage 空着（或只有问候 / 通知）且还新时让 stage = note。
    public static func snapshot(occupant: StageOccupant, since: Date?, lastKept: KeptNote?, now: Date) -> StageSnapshot {
        switch occupant {
        case .approval(let a):
            return StageSnapshot(kind: .approval, since: since, target: .approval(a.id))
        case .answer(let a):
            let id = a.entryID ?? ""
            if id.hasPrefix(chatPrefix) { return StageSnapshot(kind: .chat, since: since, target: .chat(id)) }
            return StageSnapshot(kind: .answer, since: since, target: id.isEmpty ? nil : .answer(id))
        case .run(let r):
            switch r.phase {
            // 暂停的运行仍占着 Stage：规格 §4 没有单独的 paused，按"任务在跑"算（"继续"之类的接话走 reply）。
            case .working, .waiting, .paused: return StageSnapshot(kind: .taskRunning, since: since, target: .run(r.id))
            case .asking: return StageSnapshot(kind: .agentAsk, since: since, target: .agentAsk(r.id))
            case .done, .failed, .stopped: return StageSnapshot(kind: .taskDone, since: since)
            }
        case .none, .greeting, .notice, .recording:
            if let k = lastKept, now.timeIntervalSince(k.at) < noteWindow {
                return StageSnapshot(kind: .note, since: k.at, target: .note(k.id))
            }
            return .empty
        }
    }
}

public struct AttachmentSignal: Sendable, Equatable {
    public var kind: AttachmentKind
    /// 图片 / 视频的 OCR 与场景；还没分析完、或不是媒体时 nil。
    public var signals: MediaSignals?
    /// 链接附件的 `域名 · 标题`。
    public var link: String?

    public init(kind: AttachmentKind, signals: MediaSignals? = nil, link: String? = nil) {
        self.kind = kind
        self.signals = signals
        self.link = link
    }
}

public struct ContextInput: Sendable, Equatable {
    public var via: InputVia
    public var stage: StageSnapshot
    public var last: SendRecord?
    public var now: Date
    public var phoneAgent: Bool
    public var computerPaired: Bool
    public var attachments: [AttachmentSignal]
    public var text: String

    public init(via: InputVia = .typed, stage: StageSnapshot = .empty, last: SendRecord? = nil, now: Date = Date(),
                phoneAgent: Bool = false, computerPaired: Bool = false, attachments: [AttachmentSignal] = [], text: String = "") {
        self.via = via
        self.stage = stage
        self.last = last
        self.now = now
        self.phoneAgent = phoneAgent
        self.computerPaired = computerPaired
        self.attachments = attachments
        self.text = text
    }
}

public enum DecisionContextBuilder {
    public static func build(_ i: ContextInput) -> DecisionContext {
        let stageKind = i.stage.kind
        let stageAge: AgeBucket = stageKind == .empty ? .old : (i.stage.since.map { AgeBucket.from(since: $0, now: i.now) } ?? .old)
        let last = i.last
        let lastAge: AgeBucket = last.map { AgeBucket.from(since: $0.at, now: i.now) } ?? .old
        var counts: [AttachmentKind: Int] = [:]
        for a in i.attachments { counts[a.kind, default: 0] += 1 }
        let att = DecisionContext.attachments(counts.map { ($0.key, $0.value) })
        let ocr = MediaOCR.join(i.attachments.compactMap { $0.signals?.ocr })
        let scene = SceneMapper.merge(i.attachments.compactMap { $0.signals?.scene }).map(\.rawValue)
        let link = i.attachments.compactMap(\.link).first ?? ""
        return DecisionContext(via: i.via, stage: stageKind, stageAge: stageAge, last: last?.mode, lastAge: lastAge,
                               agents: AgentAvailability(phone: i.phoneAgent, computer: i.computerPaired),
                               att: att, ocr: ocr, scene: scene, link: link, text: i.text)
    }
}

public enum AttachmentMapping {
    /// 待发送附件 -> att 词表里的类型。`.text`（粘贴的文字）不是附件。
    public static func kind(of a: Attachment, isScreenshot: Bool = false) -> AttachmentKind? {
        switch a {
        case .text: return nil
        case .link: return .link
        case .image: return isScreenshot ? .screenshot : .image
        case .file(let url, let mime):
            let m = (mime ?? "").lowercased()
            let ext = url.pathExtension.lowercased()
            if m.hasPrefix("video/") || ["mov", "mp4", "m4v", "avi", "mkv", "webm"].contains(ext) { return .video }
            if m.hasPrefix("audio/") || ["m4a", "caf", "mp3", "wav", "aac", "aiff", "flac", "opus"].contains(ext) { return .audio }
            if m.hasPrefix("image/") || ["png", "jpg", "jpeg", "heic", "gif", "webp"].contains(ext) { return isScreenshot ? .screenshot : .image }
            return .file
        }
    }

    /// `域名 · 标题`（标题未知时只有域名）。域名去掉 `www.`。
    public static func linkLabel(url: URL, title: String? = nil) -> String {
        var host = url.host ?? url.absoluteString
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? host : "\(host) · \(t)"
    }
}
