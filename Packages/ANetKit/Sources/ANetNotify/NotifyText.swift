import Foundation

/// Which words the extension shows, decided from what the mailbox holds. Pure; the words themselves come from `NotifyStrings`.
public struct NotifyPlan: Equatable, Sendable {
    public enum Title: Equatable, Sendable { case app, peer(String) }
    public enum Body: Equatable, Sendable { case generic, kind(PeekedMessage.Kind), many(Int) }
    public var title: Title
    public var body: Body
    public init(title: Title, body: Body) { self.title = title; self.body = body }
    public static let generic = NotifyPlan(title: .app, body: .generic)
}

public enum NotifyText {
    /// - nothing opened (no keys, offline, nothing found): the generic text, same as the relay's own alert (`ANET_PUSH_*`);
    /// - one sender: their name (as the owner named them) and what kind of thing it is, or "N new messages" for several;
    /// - several senders or an unknown sender: the app name and a count.
    public static func plan(_ items: [PeekedMessage], peers: [String: String]) -> NotifyPlan {
        let shown = items.filter { $0.kind != .other }
        guard !shown.isEmpty else { return NotifyPlan(title: .app, body: .generic) }
        let senders = Set(shown.map(\.fromAID))
        if senders.count == 1, let aid = senders.first, let name = peers[aid], !name.isEmpty {
            let t = NotifyPlan.Title.peer(String(name.prefix(40)))
            if shown.count == 1 { return NotifyPlan(title: t, body: .kind(shown[0].kind)) }
            let kinds = Set(shown.map(\.kind))
            return kinds.count == 1 ? NotifyPlan(title: t, body: .kind(shown[0].kind)) : NotifyPlan(title: t, body: .many(shown.count))
        }
        return shown.count == 1 ? NotifyPlan(title: .app, body: .generic) : NotifyPlan(title: .app, body: .many(shown.count))
    }
}

/// Words of the extension: `Resources/Notify.xcstrings`, en and zh-Hans, picked by the app's own language (App Group `ui.language`),
/// not the system's, like every other surface of the app.
public enum NotifyStrings {
    public static func bundle(language: String?, base: Bundle? = nil) -> Bundle {
        let base = base ?? .module
        let l = (language == "zh-Hans") ? "zh-Hans" : "en"
        return base.path(forResource: l, ofType: "lproj").flatMap(Bundle.init(path:)) ?? base
    }

    static func string(_ key: String, _ b: Bundle) -> String { NSLocalizedString(key, tableName: "Notify", bundle: b, value: key, comment: "") }

    public static func content(_ plan: NotifyPlan, language: String?, base: Bundle? = nil) -> (title: String, body: String) {
        let b = bundle(language: language, base: base)
        let title: String
        switch plan.title {
        case .app: title = string("notify.title", b)
        case .peer(let n): title = n
        }
        let body: String
        switch plan.body {
        case .generic: body = string("notify.generic", b)
        case .kind(let k): body = string("notify.kind." + k.rawValue, b)
        case .many(let n): body = String(format: string("notify.many", b), Int64(n))
        }
        return (title, body)
    }
}
