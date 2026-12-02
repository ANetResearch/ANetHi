import Foundation

/// UX v3 P12 / §3.6 / §12：Hi 很少说话。纯值策略（时间、状态都注入），可单测。
///
/// 规则：
/// 1. 每次**冷启**（或在后台超过 30 分钟再回前台）至多一句问候；距上一句问候不满 30 分钟不再说。
/// 2. 经小组件 / 返回点击 / 分享 / 控制中心进入（`.viaCapture`）不问候。
/// 3. 任何一次「Hi 主动说话」（问候、一次性提示、引导条）后 90 秒内保持安静。
/// 4. 绝不重复上一句；最近 3 句内的文案也不再选；问句型问候在最近 3 句都是陈述句、且每 4 句至多一次时才出现。
/// 5. 问候是临时的，**不写入记忆库**（调用方只在内存里显示一个会话）。
/// 6. `Quiet greeting` 设置开启时不问候（高风险等待仍由等待条说话，见 §7.2）。
/// 7. 高风险审批在等待：不用泛泛的问候，等待条本身就是 Hi 的第一句（`.none(.highRiskWaitingSpeaks)`）。
public struct GreetingPolicy: Equatable, Sendable, Codable {
    public static let minGap: TimeInterval = 30 * 60
    public static let backgroundThreshold: TimeInterval = 30 * 60
    public static let unsolicitedCooldown: TimeInterval = 90

    public enum Trigger: Equatable, Sendable {
        /// 冷启。
        case coldOpen
        /// 回到前台；`awayFor` = 在后台多久。
        case foreground(awayFor: TimeInterval)
        /// 从小组件 / 返回点击 / 分享 / 控制中心 / Siri 直接进来采集。
        case viaCapture
    }

    public enum Reason: String, Equatable, Sendable {
        case quietGreeting, viaCapture, notAnOpen, tooSoon, cooldown90, highRiskWaitingSpeaks, busy
        /// 这个时段的文案都刚说过：宁可安静，也不重复。
        case noFreshText
    }

    public enum Action: String, Equatable, Sendable, Codable { case none, review, pairNow, switchToChinese }

    /// 一句问候：V3Thread 表里的 key + 参数 + 可选的 caption / 动作。
    public struct Greeting: Equatable, Sendable, Codable {
        public enum Arg: Equatable, Sendable, Codable { case int(Int), text(String) }
        public var key: String
        public var args: [Arg]
        /// 问候下面的 caption（V3Thread key），如 `task.queued.sub`。
        public var captionKey: String?
        public var action: Action
        /// 是否问句型（用于「最近 3 句都是陈述句」规则）。
        public var isQuestion: Bool
        /// 首次启动：用 `display` 字号而不是 `hero`。
        public var isFirstRun: Bool
        public init(key: String, args: [Arg] = [], captionKey: String? = nil, action: Action = .none, isQuestion: Bool = false, isFirstRun: Bool = false) {
            self.key = key; self.args = args; self.captionKey = captionKey; self.action = action; self.isQuestion = isQuestion; self.isFirstRun = isFirstRun
        }
    }

    public enum Decision: Equatable, Sendable {
        case none(Reason)
        case greet(Greeting)
    }

    public struct Context: Sendable {
        public var now: Date
        public var calendar: Calendar
        public var trigger: Trigger
        public var isFirstRun: Bool
        public var quietGreeting: Bool
        /// 高风险审批在等待：代理名。
        public var highRiskWaiting: String?
        public var lowWaitingCount: Int
        /// 未配对时留着的任务数（`QUEUED`）。
        public var queuedCount: Int
        public var isPaired: Bool
        public var keptToday: Int
        /// 离开期间有结果回来的数量。
        public var cameBack: Int
        /// 正在录音 / 有别的东西在占着页面。
        public var isBusy: Bool
        /// 调试：强制使用某个 key（`-HiGreeting`）。
        public var forcedKey: String?
        public var isEmptyAfterDeleteAll: Bool

        public init(now: Date, calendar: Calendar = .current, trigger: Trigger = .coldOpen, isFirstRun: Bool = false, quietGreeting: Bool = false,
                    highRiskWaiting: String? = nil, lowWaitingCount: Int = 0, queuedCount: Int = 0, isPaired: Bool = false, keptToday: Int = 0,
                    cameBack: Int = 0, isBusy: Bool = false, forcedKey: String? = nil, isEmptyAfterDeleteAll: Bool = false) {
            self.now = now; self.calendar = calendar; self.trigger = trigger; self.isFirstRun = isFirstRun; self.quietGreeting = quietGreeting
            self.highRiskWaiting = highRiskWaiting; self.lowWaitingCount = lowWaitingCount; self.queuedCount = queuedCount; self.isPaired = isPaired
            self.keptToday = keptToday; self.cameBack = cameBack; self.isBusy = isBusy; self.forcedKey = forcedKey; self.isEmptyAfterDeleteAll = isEmptyAfterDeleteAll
        }
    }

    // MARK: 状态

    public struct Record: Equatable, Sendable, Codable {
        public var at: Date
        public var key: String
        public var isQuestion: Bool
    }

    /// 最近的问候（新在后，最多 8 条）。
    public private(set) var history: [Record] = []
    /// 最近一次 Hi 主动说话（问候 / 提示 / 引导）的时间。
    public private(set) var lastUnsolicitedAt: Date?

    public init() {}

    public mutating func recordGreeting(_ g: Greeting, at: Date) {
        history.append(Record(at: at, key: g.key, isQuestion: g.isQuestion))
        if history.count > 8 { history.removeFirst(history.count - 8) }
        lastUnsolicitedAt = at
    }

    /// 一次性提示（`tip.tap`）、引导条等也算「主动说话」，让 90 秒冷却生效。
    public mutating func recordUnsolicited(at: Date) { lastUnsolicitedAt = at }

    // MARK: 决策

    public func decide(_ c: Context) -> Decision {
        if let forced = c.forcedKey { return .greet(Self.catalog(forced, c)) }
        if c.isFirstRun { return .greet(Greeting(key: "hero.first", captionKey: "first.sub", action: .switchToChinese, isFirstRun: true)) }
        switch c.trigger {
        case .viaCapture: return .none(.viaCapture)
        case .foreground(let away) where away <= Self.backgroundThreshold: return .none(.notAnOpen)
        default: break
        }
        if c.highRiskWaiting != nil { return .none(.highRiskWaitingSpeaks) }
        if c.quietGreeting { return .none(.quietGreeting) }
        if c.isBusy { return .none(.busy) }
        if let last = history.last, c.now.timeIntervalSince(last.at) < Self.minGap { return .none(.tooSoon) }
        if let u = lastUnsolicitedAt, c.now.timeIntervalSince(u) < Self.unsolicitedCooldown { return .none(.cooldown90) }

        // 状态型问候优先（它们是事实，不是寒暄）。
        if c.isEmptyAfterDeleteAll { return .greet(Greeting(key: "hero.empty")) }
        if c.lowWaitingCount > 0 { return .greet(Greeting(key: "hero.waiting.low", action: .review)) }
        if c.queuedCount > 0, !c.isPaired {
            return .greet(Greeting(key: "hero.queued", args: [.int(c.queuedCount)], captionKey: "task.queued.sub", action: .pairNow))
        }
        if c.cameBack > 0 { return .greet(Greeting(key: "hero.back", args: [.int(c.cameBack)])) }

        // 寒暄：按时段选；排除最近 3 句；问句规则。
        let recentKeys = Set(history.suffix(3).map(\.key))
        let allowQuestion = history.suffix(3).allSatisfy { !$0.isQuestion } && history.suffix(4).filter(\.isQuestion).isEmpty
        var pool = Self.timeOfDayPool(c.now, c.calendar)
        if c.keptToday >= 3 { pool.append(Greeting(key: "hero.count", args: [.int(c.keptToday)])) }
        var candidates = pool.filter { !recentKeys.contains($0.key) && (allowQuestion || !$0.isQuestion) }
        if candidates.isEmpty { candidates = pool.filter { !$0.isQuestion && $0.key != history.last?.key } }
        if candidates.isEmpty { return .none(.noFreshText) }
        // 确定性轮换：以「自纪元起的小时数」选，同一时刻同一输入给同一结果（测试稳定）。
        let hour = Int(c.now.timeIntervalSinceReferenceDate / 3600)
        return .greet(candidates[abs(hour) % candidates.count])
    }

    // MARK: 文案目录

    static func timeOfDayPool(_ now: Date, _ cal: Calendar) -> [Greeting] {
        let h = cal.component(.hour, from: now)
        switch h {
        case 5..<12: return [Greeting(key: "hero.morning"), Greeting(key: "hero.morning2", isQuestion: true)]
        case 12..<17: return [Greeting(key: "hero.afternoon"), Greeting(key: "hero.afternoon2", isQuestion: true)]
        case 17..<22: return [Greeting(key: "hero.evening"), Greeting(key: "hero.evening2", isQuestion: true)]
        default: return [Greeting(key: "hero.late"), Greeting(key: "hero.late2")]
        }
    }

    /// 调试强制 key 的参数补全。
    static func catalog(_ key: String, _ c: Context) -> Greeting {
        switch key {
        case "hero.first": Greeting(key: key, captionKey: "first.sub", action: .switchToChinese, isFirstRun: true)
        case "hero.count": Greeting(key: key, args: [.int(max(c.keptToday, 3))])
        case "hero.back": Greeting(key: key, args: [.int(max(c.cameBack, 2))])
        case "hero.queued": Greeting(key: key, args: [.int(max(c.queuedCount, 2))], captionKey: "task.queued.sub", action: .pairNow)
        case "hero.waiting.low": Greeting(key: key, action: .review)
        case "hero.waiting.high": Greeting(key: key, args: [.text(c.highRiskWaiting ?? "Research")], action: .review)
        case "hero.morning2", "hero.afternoon2", "hero.evening2": Greeting(key: key, isQuestion: true)
        default: Greeting(key: key)
        }
    }

    // MARK: 持久化（App Group）

    private static let storeKey = "greeting.state"

    public static func load() -> GreetingPolicy {
        guard let d = HiSharedDefaults.store.data(forKey: storeKey), let p = try? JSONDecoder().decode(GreetingPolicy.self, from: d) else { return GreetingPolicy() }
        return p
    }

    public func save() {
        if let d = try? JSONEncoder().encode(self) { HiSharedDefaults.store.set(d, forKey: Self.storeKey) }
    }
}
