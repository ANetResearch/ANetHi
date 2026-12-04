#if DEBUG
import Foundation
import HiCore
import Observation

/// Debug-only card store (doc 31, 3.4): `-HiCards <variant>` installs it in `CardStores.shared.current` during `DebugScenes.bootstrap()`
/// (via `CardScenes.register()`), so the live store is never created. Pictures are the four sample cards, downscaled to 512 px JPEG
/// (`App/Resources/DebugCards/card-fixture-*.jpg`, excluded from Release by cards-core's `EXCLUDED_SOURCE_FILE_NAMES`).
///
/// Item ids bind lazily: the fixture vault does not exist yet at bootstrap, so cards start with `mem_fixture_<n>` placeholders
/// (they tap to nothing) and `bind(_:)` swaps in notes of the open vault with a matching kind the first time a view reads the store.
/// The talk card binds to a `chat_` id. `paintAgain` paints for 3 s, then shows the same picture under a new versioned URL.
///
/// | Variant | Content |
/// |---|---|
/// | `fixture` | today: remind, idea, talk; yesterday: note + idea; 2 days ago: 6 cards (full rhythm) |
/// | `fixture-painting` | today: 2 ready + 1 painting; privacy line pending |
/// | `fixture-one` | today: 1 ready |
/// | `fixture-failed` | today: remind ready, idea failed, talk ready (the failed one shows on Moments only) |
/// | `fixture-cap` | `fixture`, 6 attempts today, availability `cap` |
/// | `fixture-off` | no cards, availability `off` |
/// | `fixture-nokey` | `fixture`, availability `noKey` |
/// | `fixture-empty` | no cards, availability `ready` |
/// | `fixture-many` | 60 days x 1-6 cards (Moments performance) |
@MainActor @Observable
final class FixtureCardStore: CardStore {
    static let variants = ["fixture", "fixture-painting", "fixture-one", "fixture-failed", "fixture-cap", "fixture-off", "fixture-nokey", "fixture-empty", "fixture-many"]

    let variant: String
    private var cards: [HiCard]
    private var removed: Set<String> = []
    /// Painting cards cancelled by `remove`: they come back as `failed`.
    private var cancelled: Set<String> = []
    private var versions: [String: Int] = [:]
    private let base: CardAvailability
    @ObservationIgnored private var bound = false
    @ObservationIgnored private var paints: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let calendar = Calendar.current

    private(set) var attemptsToday: Int
    let dailyCap = 6
    private(set) var needsPrivacyNote: Bool

    var availability: CardAvailability { base == .ready && attemptsToday >= dailyCap ? .cap : base }

    private var visible: [HiCard] { cards.filter { !removed.contains($0.id) }.sorted { $0.createdAt < $1.createdAt } }

    var today: [HiCard] { visible.filter { calendar.isDateInToday($0.createdAt) } }

    var days: [CardDay] {
        let groups = Dictionary(grouping: visible) { calendar.startOfDay(for: $0.createdAt) }
        return groups.keys.sorted(by: >).map { d in CardDay(id: Self.dayID(d), date: d, cards: groups[d] ?? []) }
    }

    init(variant: String, now: Date = Date()) {
        self.variant = variant
        let zh = LanguageStore.current == .zhHans
        let start = Calendar.current.startOfDay(for: now)
        var made: [HiCard] = []
        var n = 0
        func at(_ dayOffset: Int, _ h: Int, _ m: Int) -> Date {
            Calendar.current.date(byAdding: DateComponents(day: -dayOffset, hour: h, minute: m), to: start) ?? start
        }
        func add(_ s: Sample, _ date: Date, state: CardState = .ready) {
            n += 1
            let item = s.kind == .talk ? "chat_fixture_\(n)" : "mem_fixture_\(n)"
            made.append(HiCard(id: Self.cardID(n), itemID: item, title: zh ? s.zh : s.en, kind: s.kind, palette: s.palette, state: state,
                               imageURL: state == .painting || state == .failed ? nil : Self.imageURL(s.image), createdAt: date))
        }
        let full = ["fixture", "fixture-cap", "fixture-nokey"].contains(variant)
        switch variant {
        case _ where full:
            add(.remind, at(0, 7, 10)); add(.idea, at(0, 11, 30)); add(.talk, at(0, 15, 20))
            add(.note, at(1, 21, 40)); add(.ideaB, at(1, 9, 15))
            for (i, s) in [Sample.morning, .walk, .garden, .window, .teaB, .evening].enumerated() { add(s, at(2, 8 + 2 * i, 5)) }
        case "fixture-painting":
            add(.remind, at(0, 7, 10)); add(.idea, at(0, 11, 30)); add(.talk, at(0, 15, 20), state: .painting)
        case "fixture-one":
            add(.remind, at(0, 7, 10))
        case "fixture-failed":
            add(.remind, at(0, 7, 10)); add(.idea, at(0, 11, 30), state: .failed); add(.talk, at(0, 15, 20))
        case "fixture-many":
            let pool: [Sample] = [.remind, .idea, .talk, .note, .morning, .walk, .garden, .window, .teaB, .evening, .ideaB]
            for d in 0..<60 {
                let count = 1 + (d * 5 + 3) % 6
                for k in 0..<count { add(pool[(d * 3 + k) % pool.count], at(d, 7 + 2 * k, 10)) }
            }
        default: break      // fixture-off, fixture-empty
        }
        cards = made
        switch variant {
        case "fixture-cap": base = .ready; attemptsToday = 6
        case "fixture-off": base = .off; attemptsToday = 0
        case "fixture-nokey": base = .noKey; attemptsToday = 3
        default: base = .ready; attemptsToday = made.filter { Calendar.current.isDate($0.createdAt, inSameDayAs: now) }.count
        }
        needsPrivacyNote = variant == "fixture-painting"
    }

    // MARK: Lazy binding

    /// Swaps the `mem_fixture_<n>` placeholders for notes in the open vault with a matching kind (3.4), once; no-op until the vault
    /// has notes. The fixture vaults keep reminders and ideas as text lines, so the kind is read from the words: a remind card binds to
    /// a line that asks to be reminded, an idea card to an idea line, a note card to any other line; with no match, any unused line.
    func bind(_ session: NoteSession) {
        guard !bound else { return }
        let lines: [(id: String, text: String)] = session.entries.compactMap { if case .line(let l) = $0 { (l.id, l.text) } else { nil } }
        guard !lines.isEmpty else { return }
        bound = true
        var used: Set<String> = []
        for (k, c) in cards.enumerated() where c.itemID.hasPrefix("mem_fixture_") {
            let pick = lines.first { Self.kind(ofLine: $0.text) == c.kind && !used.contains($0.id) }
                ?? lines.first { Self.kind(ofLine: $0.text) == c.kind }
                ?? lines.first { !used.contains($0.id) }
                ?? lines[k % lines.count]
            cards[k].itemID = pick.id
            used.insert(pick.id)
        }
    }

    /// The card kind a fixture line reads as (Debug binding only).
    static func kind(ofLine text: String) -> CardKind {
        let t = text.lowercased()
        if t.contains("remind") || t.contains("提醒") { return .remind }
        if t.hasPrefix("idea") || t.hasPrefix("想法") { return .idea }
        return .note
    }

    // MARK: CardStore

    func paintAgain(_ id: String) {
        guard availability == .ready, let i = cards.firstIndex(where: { $0.id == id }), cards[i].state != .painting, !removed.contains(id) else { return }
        attemptsToday += 1
        cards[i].state = .painting
        let image = Self.sample(for: cards[i])
        paints[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled, let j = self.cards.firstIndex(where: { $0.id == id }) else { return }
            let v = (self.versions[id] ?? 0) + 1
            self.versions[id] = v
            self.cards[j].imageURL = Self.versionedCopy(image, id: id, version: v) ?? Self.imageURL(image)
            self.cards[j].state = .ready
            self.paints[id] = nil
        }
    }

    func remove(_ id: String) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        if cards[i].state == .painting {
            paints[id]?.cancel(); paints[id] = nil
            cancelled.insert(id)
        }
        removed.insert(id)
    }

    func restore(_ id: String) {
        guard removed.remove(id) != nil else { return }
        if cancelled.remove(id) != nil, let i = cards.firstIndex(where: { $0.id == id }) { cards[i].state = .failed }
    }

    func privacyNoteShown() { needsPrivacyNote = false }

    // MARK: Samples

    struct Sample {
        var kind: CardKind, palette: CardPalette, en: String, zh: String, image: String
        static let remind = Sample(kind: .remind, palette: .dawn, en: "Early start", zh: "早起出发", image: "remind")
        static let idea = Sample(kind: .idea, palette: .harbor, en: "A small idea", zh: "一个小念头", image: "idea")
        static let talk = Sample(kind: .talk, palette: .rose, en: "Afternoon tea", zh: "午后的茶", image: "talk")
        static let note = Sample(kind: .note, palette: .ink, en: "Night garage", zh: "夜里的车库", image: "note")
        static let ideaB = Sample(kind: .idea, palette: .sage, en: "Seeds to plant", zh: "想种的花", image: "idea")
        static let morning = Sample(kind: .remind, palette: .honey, en: "Quiet morning", zh: "安静的早晨", image: "remind")
        static let walk = Sample(kind: .note, palette: .dusk, en: "Rainy walk", zh: "雨中散步", image: "note")
        static let garden = Sample(kind: .idea, palette: .sage, en: "Small garden", zh: "小花园", image: "idea")
        static let window = Sample(kind: .talk, palette: .harbor, en: "Window light", zh: "窗边的光", image: "talk")
        static let teaB = Sample(kind: .talk, palette: .rose, en: "Tea for two", zh: "两杯茶", image: "talk")
        static let evening = Sample(kind: .note, palette: .autumn, en: "Slow evening", zh: "慢慢的傍晚", image: "note")
    }

    private static func sample(for c: HiCard) -> String {
        switch c.kind { case .remind: "remind"; case .idea: "idea"; case .talk: "talk"; case .note: "note" }
    }

    static func imageURL(_ name: String) -> URL? { Bundle.main.url(forResource: "card-fixture-" + name, withExtension: "jpg") }

    /// `tmp/card-fixture-<id>-<n>.jpg`: a new file name for every new picture, as the live store does (doc 31 D7).
    private static func versionedCopy(_ name: String, id: String, version: Int) -> URL? {
        guard let src = imageURL(name) else { return nil }
        let dst = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("card-fixture-\(id)-\(version).jpg")
        try? FileManager.default.removeItem(at: dst)
        do { try FileManager.default.copyItem(at: src, to: dst) } catch { return nil }
        return dst
    }

    static func cardID(_ n: Int) -> String { "card_" + String(format: "%024x", n) }

    static func dayID(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
#endif
