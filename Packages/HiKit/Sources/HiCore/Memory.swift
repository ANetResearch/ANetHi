import Foundation

/// 一条个人记忆。所有采集入口（录音、截屏、录屏、拍照、分享、文字）最终都落成 MemoryItem。
public struct MemoryItem: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var kind: Kind
    public var capturedAt: Date
    public var entry: Entry
    /// 系统生成的标题（R3：用户永不被要求命名）。
    public var title: String
    /// 用户亲自键入或口述的文字。只有这部分可以成为给 Agent 的指令。
    public var userText: String?
    /// 第三方内容（网页正文、OCR、他人发言转写）。永远是数据，不是指令。
    public var contentText: String?
    public var sourceApp: String?
    public var url: String?
    public var assets: [Asset]
    public var privacy: PrivacyLevel
    public var status: Status
    /// 软删除时间（5 秒撤销后保留 7 天再物理删除）。nil = 未删除。
    public var deletedAt: Date?

    public init(
        id: String = MemoryItem.newID(),
        kind: Kind,
        capturedAt: Date = Date(),
        entry: Entry,
        title: String = "",
        userText: String? = nil,
        contentText: String? = nil,
        sourceApp: String? = nil,
        url: String? = nil,
        assets: [Asset] = [],
        privacy: PrivacyLevel = .local,
        status: Status = .captured,
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.capturedAt = capturedAt
        self.entry = entry
        self.title = title
        self.userText = userText
        self.contentText = contentText
        self.sourceApp = sourceApp
        self.url = url
        self.assets = assets
        self.privacy = privacy
        self.status = status
        self.deletedAt = deletedAt
    }

    public enum Kind: String, Codable, Sendable, CaseIterable {
        case text, voice, screenshot, screenNarration = "screen_narration", photo, link, file, agentResult = "agent_result"
    }

    /// 从哪个入口进来的（用于自检与统计，不展示给用户）。
    public enum Entry: String, Codable, Sendable {
        case hiInput = "hi_input", shareExtension = "share_ext", control, actionButton = "action_button"
        case shortcut, screenshotAutomation = "screenshot_automation", photoLibrary = "photo_library"
        case screenCapture = "screen_capture", camera, agent
    }

    public enum Status: String, Codable, Sendable {
        case captured, processing, ready, failed
    }

    public struct Asset: Codable, Sendable, Hashable {
        public var role: Role
        /// 相对 Vault 文件目录的路径。
        public var path: String
        public var mime: String
        public var bytes: Int64
        public var sha256: String?

        public init(role: Role, path: String, mime: String, bytes: Int64, sha256: String? = nil) {
            self.role = role
            self.path = path
            self.mime = mime
            self.bytes = bytes
            self.sha256 = sha256
        }

        public enum Role: String, Codable, Sendable {
            case original, keyframe, thumbnail, transcript
            /// A Markdown or HTML document the agent wrote for this note (doc ux-v4/34): at most one per note, `NoteDocument`.
            case document
        }
    }

    /// 时间有序、可在设备上生成的 ID（毫秒时间戳 + 随机），排序即时间序。
    public static func newID(date: Date = Date()) -> String {
        let ms = UInt64(date.timeIntervalSince1970 * 1000)
        let rand = UInt64.random(in: 0..<(1 << 40))
        return "mem_" + String(ms, radix: 36).leftPadded(to: 9) + String(rand, radix: 36).leftPadded(to: 8)
    }
}

/// 隐私分级（见 design v1 §2、v0 §7）。默认 L0：不离开手机。
public enum PrivacyLevel: Int, Codable, Sendable, Comparable, CaseIterable {
    case local = 0       // L0 Local Only
    case redacted = 1    // L1 脱敏后可外发
    case trusted = 2     // L2 原文给受信任的自有 Agent
    case shareable = 3   // L3 可分享

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

extension String {
    func leftPadded(to n: Int, with c: Character = "0") -> String {
        count >= n ? self : String(repeating: c, count: n - count) + self
    }
}
