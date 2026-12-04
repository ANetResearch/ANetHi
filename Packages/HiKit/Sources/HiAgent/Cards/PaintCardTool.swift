import Foundation
import HiAgentCore
import HiCore

/// The `paint_card` tool (doc 31 section 2.3). The same tool serves the light consider run (2.2) and the owner's task runs (2.5):
/// it validates the **rehydrated** arguments with `CardGuard`, then hands the request to the painter, which gates and enqueues
/// atomically and returns at once. The 45-70 s image call runs elsewhere (D4).
public enum PaintCardTool {
    public static let name = "paint_card"
    public static let considerDescription = "Paint a small watercolor keepsake card for this moment."
    public static let taskDescription = "Paint a small watercolor keepsake card. Use only when the owner asks for a picture or card of something."
    /// Honest: it sends a scene off the phone.
    public static let annotations = ToolAnnotations(readOnly: false, destructive: false, openWorld: true)

    public static let parameters: JSONSchema = .object([
        "kind": .string(enumValues: CardKind.allCases.map(\.rawValue)),
        "scene": .string("One plain English sentence, a single quiet subject", maxLength: 160, minLength: 12),
        "palette": .string(enumValues: CardPalette.allCases.map(\.rawValue)),
        "title": .string("2-4 English words (at most 16 characters) or 2-6 Chinese characters", maxLength: 16, minLength: 2),
        "item_id": .string("Task runs only: a memory id from memory_search or capture_note"),
    ], required: ["kind", "scene", "palette", "title"])

    /// What a call is bound to.
    public struct Binding: Sendable {
        /// Consider run: the moment's item (`CardMoment.itemID`); `item_id` is ignored. nil in task runs.
        public var itemID: String?
        /// The kinds the model may use.
        public var offered: [CardKind]
        /// The moment for rule 8 (the owner's words that were sent).
        public var moment: String
        /// `en` | `zh-Hans`: the title's language.
        public var language: @Sendable () -> String
        /// The run's redaction originals (rule 7).
        public var originals: @Sendable () -> [String]
        /// T5: skip the random gate and the cooldown.
        public var explicit: Bool
        /// T5: the task run's request id (`source_run`); also the card's item when no `item_id` is given.
        public var sourceRun: String?
        /// T3: the conversation's turn ids.
        public var turnIDs: [String]
        /// Task runs: an existing, not deleted memory's text (`userText` + `contentText`), nil when there is none.
        public var resolveItem: (@Sendable (String) -> String?)?

        public init(itemID: String?, offered: [CardKind], moment: String, language: @escaping @Sendable () -> String, originals: @escaping @Sendable () -> [String],
                    explicit: Bool, sourceRun: String? = nil, turnIDs: [String] = [], resolveItem: (@Sendable (String) -> String?)? = nil) {
            self.itemID = itemID; self.offered = offered; self.moment = moment; self.language = language; self.originals = originals
            self.explicit = explicit; self.sourceRun = sourceRun; self.turnIDs = turnIDs; self.resolveItem = resolveItem
        }
    }

    /// `card_` + 24 hex of the call's idempotency key (`hi:` + hash): a replay finds the same card.
    public static func cardID(idempotencyKey: String) -> String { "card_" + HiToolSet.suffix(idempotencyKey) }

    public static func make(description: String, binding b: Binding, painter: any CardPainting) -> HiClosureTool {
        HiClosureTool(name: name, description: description, parameters: parameters, annotations: annotations, replay: .safe, minTrust: .askEveryStep) { c in
            let a = c.arguments
            let kind = a["kind"]?.stringValue ?? ""
            let scene = a["scene"]?.stringValue ?? ""
            let title = a["title"]?.stringValue ?? ""
            guard let palette = CardPalette(rawValue: a["palette"]?.stringValue ?? "") else {
                return HiToolSet.fail("rejected: palette: use one of: " + CardPalette.allCases.map(\.rawValue).joined(separator: ", "))
            }
            var moment = b.moment
            let itemID: String
            if let bound = b.itemID {
                itemID = bound
            } else if let iid = a["item_id"]?.stringValue?.trimmingCharacters(in: .whitespaces), !iid.isEmpty {
                guard let text = b.resolveItem?(iid) else { return HiToolSet.fail("rejected: item_id: no memory with that id") }
                itemID = iid
                moment += "\n" + String(text.prefix(1200))
            } else {
                guard let run = b.sourceRun else { return HiToolSet.fail("rejected: item_id: missing") }
                itemID = run
            }
            let language = b.language()
            if let reason = CardGuard.validate(scene: scene, title: title, kind: kind, language: language, offered: b.offered, moment: moment, originals: b.originals()) {
                return HiToolSet.fail("rejected: " + reason)
            }
            let id = cardID(idempotencyKey: c.idempotencyKey)
            let request = CardPaintRequest(cardID: id, itemID: itemID, scene: CardStyle.trimmedScene(scene), title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                           kind: CardKind(rawValue: kind) ?? b.offered[0], palette: palette, explicit: b.explicit, sourceRun: b.sourceRun,
                                           turnIDs: b.turnIDs, language: language)
            let result = await painter.paint(request)
            let text = result.toolText(requested: id)
            if case .rejected = result { return HiToolSet.fail(text) }
            return HiToolSet.text(text, details: ["card": .string(id)])
        }
    }
}

extension HiToolSet {
    /// `paint_card` in a task run (doc 31 2.5): random gate and cooldown skipped; availability, cap and D10 apply (in the painter).
    /// The moment for rule 8 is the owner's part of the goal plus, when `item_id` is given, that memory's text.
    static func paintCard(_ e: HiToolEnv) -> HiClosureTool? {
        guard let cards = e.cards else { return nil }
        let vault = e.vault
        let binding = PaintCardTool.Binding(
            itemID: nil, offered: CardKind.allCases, moment: String(userGoal(e.run.goal).prefix(1200)), language: e.cardLanguage, originals: e.redactionOriginals,
            explicit: true, sourceRun: e.run.requestID, turnIDs: [],
            resolveItem: { id in
                guard let m = (try? vault.get(id: id)) ?? nil, m.deletedAt == nil else { return nil }
                return [m.userText, m.contentText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
            })
        return PaintCardTool.make(description: PaintCardTool.taskDescription, binding: binding, painter: cards)
    }
}
