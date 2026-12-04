import Foundation

/// When a moment is even offered to the consider run (doc 31 section 2.1, D5, D10). Pure: time, randomness and the detectors are injected.
public enum CardPolicy {
    /// Pass probability of the random gate by today's attempts n (0...5).
    public static let gate: [Double] = [0.90, 0.70, 0.55, 0.40, 0.30, 0.20]
    public static let dailyCap = 6
    /// Since the last paint was **enqueued** (T1-T4 only).
    public static let cooldown: TimeInterval = 20 * 60
    /// D10: at most this many cards painting at once.
    public static let maxPainting = 3
    /// Pending moments older than this are dropped; at most `maxPending` are kept.
    public static let pendingMaxAge: TimeInterval = 6 * 3600
    public static let maxPending = 3
    /// Settle before a consider run (2.1).
    public static let noteSettle: TimeInterval = 8
    public static let runSettle: TimeInterval = 3
    /// T3 (c): a conversation counts as ended this long after its last turn finished.
    public static let chatIdle: TimeInterval = 15 * 60
    /// The consider run's wall clock budget.
    public static let considerBudget: TimeInterval = 25

    /// The trigger points of 2.1.
    public enum Trigger: String, Sendable, Codable, CaseIterable {
        /// T1 note kept.
        case note
        /// T2 reminder.
        case remind
        /// T3 chat conversation ended.
        case chat
        /// T4 local task run done.
        case run
        /// T5 a task run called `paint_card` itself (no pre-gate; listed for completeness).
        case explicit
    }

    public enum Decision: Sendable, Equatable {
        case consider
        case skip(String)
    }

    /// The inputs of the local pre-gate, cheap first (2.1 steps 1-5).
    public struct Gate: Sendable {
        public var trigger: Trigger
        public var availability: CardAvailability
        public var considerInFlight = false
        public var lastEnqueuedAt: Date?
        public var now: Date
        public var paintingCount = 0
        public var attemptsToday = 0
        /// The owner's words only (2.1 step 3).
        public var text: String
        /// The item was written by the agent (`entry == .agent`), or carries attachments without owner text (T1-T3).
        public var notOwnerWords = false
        public init(trigger: Trigger, availability: CardAvailability, considerInFlight: Bool = false, lastEnqueuedAt: Date? = nil, now: Date,
                    paintingCount: Int = 0, attemptsToday: Int = 0, text: String, notOwnerWords: Bool = false) {
            self.trigger = trigger; self.availability = availability; self.considerInFlight = considerInFlight; self.lastEnqueuedAt = lastEnqueuedAt
            self.now = now; self.paintingCount = paintingCount; self.attemptsToday = attemptsToday; self.text = text; self.notOwnerWords = notOwnerWords
        }
    }

    /// The local pre-gate. `detectors` are the regex layer (plus the model when ready); `random` returns a value in 0..<1.
    public static func shouldConsider(_ g: Gate, detectors: [any PrivacyDetector] = [RegexDetector()], random: () -> Double) -> Decision {
        // 1. availability
        guard g.availability == .ready else { return .skip(g.availability.rawValue) }
        if g.attemptsToday >= dailyCap { return .skip("cap") }
        // 2. in flight, cooldown, D10
        if g.considerInFlight { return .skip("busy") }
        if let last = g.lastEnqueuedAt, g.now.timeIntervalSince(last) < cooldown, g.now >= last { return .skip("cooldown") }
        if g.paintingCount >= maxPainting { return .skip("busy") }
        // 3. eligibility
        if g.notOwnerWords && g.trigger != .run { return .skip("ineligible") }
        guard isEligible(g.text, trigger: g.trigger) else { return .skip("ineligible") }
        // 4. sensitive skip (nothing is sent)
        if isSensitive(g.text, detectors: detectors) { return .skip("sensitive") }
        // 5. random gate
        guard passesGate(attempts: g.attemptsToday, random: random()) else { return .skip("random") }
        return .consider
    }

    public static func passesGate(attempts: Int, random: Double) -> Bool {
        guard attempts >= 0, attempts < gate.count else { return false }
        return random < gate[attempts]
    }

    /// 2.1 step 3: enough owner words to carry a feeling.
    public static func isEligible(_ raw: String, trigger: Trigger) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isBareURL(text) else { return false }
        let weighted = StageScale.weightedLength(text)
        if trigger == .remind { return weighted >= 6 }
        guard weighted >= 20 else { return false }
        let han = text.unicodeScalars.filter { CardGuard.isHan($0) }.count
        let latinWords = text.split(whereSeparator: { $0.isWhitespace }).filter { $0.contains(where: { $0.isLetter && $0.isASCII }) }.count
        guard latinWords >= 4 || han >= 8 else { return false }
        let digits = text.filter(\.isNumber).count
        let letters = text.filter(\.isLetter).count
        guard letters > 0, Double(digits) / Double(letters) <= 0.2 else { return false }
        return true
    }

    public static func isBareURL(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(where: \.isWhitespace) else { return false }
        return t.contains("://") || t.lowercased().hasPrefix("www.")
    }

    /// 2.1 step 4: any credential, identity or finance finding skips the moment locally.
    public static func isSensitive(_ text: String, detectors: [any PrivacyDetector] = [RegexDetector()]) -> Bool {
        let r = RedactionSession(policy: SensitivePolicy(), detectors: detectors).redactSync(text)
        return r.findings.contains { [.credential, .identity, .finance].contains($0.kind.family) }
    }

    /// URLs inside a moment become the word `link` (2.2).
    public static func replacingURLs(_ text: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #"(?:https?://|www\.)\S+"#, options: [.caseInsensitive]) else { return text }
        return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "link")
    }

    // MARK: offered kinds (2.1 table)

    public static func offered(for trigger: Trigger, text: String) -> [CardKind] {
        switch trigger {
        case .note: StageScale.weightedLength(text) >= 160 ? [.note, .idea] : [.idea, .note]
        case .remind: [.remind]
        case .chat: [.talk]
        case .run: [.talk, .idea]
        case .explicit: CardKind.allCases
        }
    }

    // MARK: time words for the user message (2.2)

    /// `yyyy-MM-dd` in the given calendar's time zone (the cap's local day).
    public static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// morning 5-11, afternoon 12-16, evening 17-21, night 22-4.
    public static func partOfDay(_ date: Date, calendar: Calendar) -> String {
        switch calendar.component(.hour, from: date) {
        case 5...11: "morning"
        case 12...16: "afternoon"
        case 17...21: "evening"
        default: "night"
        }
    }

    public static let southernRegions: Set<String> = ["AU", "NZ", "AR", "CL", "UY", "ZA", "BR", "PE", "BO", "PY"]

    /// From the local month; flipped for southern-hemisphere regions.
    public static func season(month: Int, region: String?) -> String {
        let north: String = switch month {
        case 12, 1, 2: "winter"
        case 3, 4, 5: "spring"
        case 6, 7, 8: "summer"
        default: "autumn"
        }
        guard let region, southernRegions.contains(region.uppercased()) else { return north }
        switch north {
        case "winter": return "summer"
        case "summer": return "winter"
        case "spring": return "autumn"
        default: return "spring"
        }
    }
}
