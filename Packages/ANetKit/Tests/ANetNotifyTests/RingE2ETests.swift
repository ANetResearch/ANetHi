import ANetWire
import Foundation
import Testing
@testable import ANetNotify

/// The ring pushes that the relay's end-to-end rig captured (design push-live 7.4 step 5): a real ANet Inbox 0.4.1 sealed them, the real
/// anet-push 0.3.0 sent them to a fake APNs, and `server/push/e2e/ring_test.go` wrote each payload with the ring secret of the
/// simulated phone to `ring-e2e.json`. These tests run the extension's logic on the same bytes. The file is
/// `Tests/RingE2E/ring-e2e.json`, or `$RING_E2E_DIR/ring-e2e.json`; without it the suite is skipped. The secret in it is the rig's
/// own, generated for that run.
struct RingE2ECapture: Decodable {
    struct Push: Decodable {
        let scenario: String
        let at: Int64
        let headers: [String: String]
        let payload: String
        let body: String
    }
    let v: Int
    let secret: String
    let url: String
    let tag: String
    let token_hash: String
    let pushes: [Push]

    static var file: URL {
        if let dir = ProcessInfo.processInfo.environment["RING_E2E_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("ring-e2e.json")
        }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("RingE2E", isDirectory: true).appendingPathComponent("ring-e2e.json")
    }

    static func load() -> RingE2ECapture? {
        guard let raw = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(RingE2ECapture.self, from: raw)
    }
}

@Suite(.enabled(if: RingE2ECapture.load() != nil, "no capture of the relay's ring rig (server/push/scripts/e2e-ring.sh)"))
struct RingE2ETests {
    static let inbox = "5e2e0a41"
    static let computer = "E2E Computer"

    let cap: RingE2ECapture
    let secret: [UInt8]
    let keys: InboxRing.Keys

    init() throws {
        cap = try #require(RingE2ECapture.load())
        secret = try #require(InboxRing.parseKey(cap.secret))
        keys = try InboxRing.derive(secret: secret)
    }

    /// A phone holding this Inbox's ring keys in a fake keychain, with a ledger of its own.
    func phone() throws -> (RingKeyStore, RingLedger) {
        let kc = FakeKeychain()
        let store = RingKeyStore(accessGroup: "TEAM.chat.anet.hi.shared", shim: kc.shim)
        try store.put(inbox: Self.inbox, secret: secret)
        let ledger = RingLedger(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ring-e2e-" + UUID().uuidString, isDirectory: true))
        return (store, ledger)
    }

    static func userInfo(_ p: RingE2ECapture.Push) throws -> [AnyHashable: Any] {
        let obj = try JSONSerialization.jsonObject(with: Data(p.payload.utf8))
        return try #require(obj as? [String: Any])
    }

    /// The body as the Inbox sealed it (the rig's plaintext, padding removed).
    static func body(_ p: RingE2ECapture.Push) throws -> InboxRing.Body {
        try InboxRing.Body.parse(Array(p.body.utf8))
    }

    static func trimmed(_ b: [UInt8]) -> [UInt8] {
        var b = b
        while b.last == 0x20 { b.removeLast() }
        return b
    }

    @Test func theCaptureBelongsToItsSecret() throws {
        #expect(cap.v == 1)
        #expect(InboxRing.tag(secret: secret, url: cap.url) == cap.tag)
        #expect(InboxRing.tokenHash(keys.token) == cap.token_hash)
        // The rig covers every kind of ring.
        let kinds = Set(try cap.pushes.map { try Self.body($0).kind })
        #expect(kinds == ["done", "failed", "ask", "attention", "close"], "kinds \(kinds)")
    }

    @Test func everyPushIsTheFixedPayloadAndOpensToTheBodyTheInboxSealed() throws {
        for p in cap.pushes {
            let info = try Self.userInfo(p)
            #expect(RingRun.isRing(info), "\(p.scenario)")
            let aps = try #require(info["aps"] as? [String: Any])
            let alert = try #require(aps["alert"] as? [String: Any])
            #expect(alert["loc-key"] as? String == "ANET_PUSH_BODY" && alert["title-loc-key"] as? String == "ANET_PUSH_TITLE", "\(p.scenario)")
            #expect(aps["sound"] as? String == "default" && aps["interruption-level"] as? String == "time-sensitive", "\(p.scenario)")
            #expect(aps["mutable-content"] as? Int == 1 && aps["content-available"] as? Int == 1 && aps["thread-id"] as? String == "anet", "\(p.scenario)")
            #expect(Set(info.keys.compactMap { $0 as? String }) == ["aps", "anet"], "\(p.scenario)")
            let anet = try #require(info["anet"] as? [String: Any])
            let c = try #require(anet["c"] as? String), s = try #require(anet["s"] as? String)
            #expect(anet["v"] as? Int == 1 && c.count == 22 && s.count == 2086, "\(p.scenario)")
            #expect(p.headers["apns-collapse-id"] == c && p.headers["apns-push-type"] == "alert" && p.headers["apns-priority"] == "10", "\(p.scenario)")
            #expect(p.headers["apns-topic"] == "chat.anet.hi", "\(p.scenario)")
            // No text of the body in clear.
            let b = try Self.body(p)
            for t in [b.title, b.body] where !t.isEmpty { #expect(!p.payload.contains(t), "\(p.scenario)") }
            // Opens with the seal key, bound to its collapse value.
            let sealed = try #require(InboxRing.decodeSealed(s))
            let plain = try InboxRing.open(key: keys.seal, collapse: c, sealed: sealed)
            #expect(sealed.count == 1564, "\(p.scenario)")   // 1536 bytes of padded body, nonce and tag
            #expect(Self.trimmed(plain) == Self.trimmed(Array(p.body.utf8)), "\(p.scenario)")
            #expect(try InboxRing.Body.parse(plain) == b, "\(p.scenario)")
            #expect(InboxRing.collapse(key: keys.collapse, group: b.group) == c, "\(p.scenario)")
            #expect(throws: (any Error).self) { try InboxRing.open(key: keys.seal, collapse: String(c.reversed()), sealed: sealed) }
        }
    }

    /// What the extension must show for one push, on a phone that has seen nothing before it (design 4.3.5).
    func expect(_ p: RingE2ECapture.Push, _ o: RingRun.Output, previews: Bool, language: String) throws {
        let b = try Self.body(p)
        let zh = language == "zh-Hans"
        let place = zh ? "\(Self.computer) 上的 \(b.agent)" : "\(b.agent) on \(Self.computer)"
        let what = "\(p.scenario), previews \(previews), \(language)"
        #expect(o.thread == "chat.anet.hi.inbox", "\(what)")
        #expect(o.detail == b.kind, "\(what): \(o.detail)")
        switch b.kind {
        case "done", "failed":
            let failed = b.kind == "failed"
            #expect(o.sound && o.level == (failed ? .timeSensitive : .active) && o.category == RingCategory.task, "\(what)")
            if previews {
                let label = failed ? (zh ? "失败" : "Failed") : (zh ? "已完成" : "Finished")
                #expect(o.title == b.title && o.subtitle == "\(label) · \(place)" && o.body == b.body, "\(what): \(o.title) / \(o.subtitle)")
            } else {
                let words = failed ? (zh ? "一个任务失败了。" : "A task failed.") : (zh ? "一个任务已完成。" : "A task finished.")
                #expect(o.title == "ANet Hi" && o.subtitle == "" && o.body == words, "\(what): \(o.body)")
            }
            #expect(o.userInfo["anet.ref"] == RingRefs.task(Self.inbox, b.ref), "\(what)")
            #expect(o.removeLocal == [RingRefs.notice(RingRefs.task(Self.inbox, b.ref))], "\(what)")
        case "ask":
            let a = try #require(b.ask)
            let approval = a.type == "approval"
            #expect(o.sound && o.level == .timeSensitive, "\(what)")
            let allow = previews && !a.clipped && a.risk < 2 && a.form != "plan"
            if approval {
                #expect(o.category == (allow ? RingCategory.approval : RingCategory.approvalHigh), "\(what): \(o.category)")
            } else {
                #expect(o.category == (a.free > 0 && (a.form.isEmpty || a.form == "question") ? RingCategory.questionText : RingCategory.question), "\(what)")
            }
            if previews {
                let title = approval ? (a.form == "plan" ? "Plan to review" : "Approval needed") : "Question"
                if !zh { #expect(o.title == title, "\(what): \(o.title)") }
                #expect(o.subtitle == "\(place) · \(b.title)" && o.body == b.body, "\(what): \(o.subtitle)")
            } else {
                let words = approval ? (zh ? "智能体需要你批准。" : "An agent needs your approval.") : (zh ? "智能体有问题要问你。" : "An agent has a question.")
                #expect(o.title == "ANet Hi" && o.subtitle == "" && o.body == words, "\(what): \(o.body)")
            }
            let ref = RingRefs.request(Self.inbox, b.ref, approval: approval)
            #expect(o.userInfo["anet.ref"] == ref && o.userInfo["anet.ask.id"] == b.ref && o.userInfo["anet.ask.type"] == a.type, "\(what)")
            #expect(o.userInfo["anet.ask.deny"] == String(a.deny) && o.userInfo["anet.ask.free"] == String(a.free), "\(what)")
            #expect(o.userInfo["anet.ask.risk"] == String(a.risk) && o.userInfo["anet.ask.expires"] == String(a.expires), "\(what)")
            #expect(o.removeLocal == [RingRefs.notice(ref)], "\(what)")
        case "attention":
            #expect(o.sound && o.level == .timeSensitive && o.category == RingCategory.task, "\(what)")
            if previews {
                if !zh { #expect(o.title == "Needs you at the computer", "\(what)") }
                #expect(o.subtitle == place && o.body == b.body, "\(what): \(o.subtitle)")
            } else {
                #expect(o.title == "ANet Hi" && o.body == (zh ? "智能体需要你回到电脑前。" : "An agent needs you at the computer."), "\(what)")
            }
            let subject = b.task.isEmpty ? b.ref : b.task
            #expect(o.userInfo["anet.ref"] == (subject.isEmpty ? "" : RingRefs.task(Self.inbox, subject)), "\(what)")
        case "close":
            let c = try #require(b.close)
            #expect(!o.sound && o.level == .passive && o.category == RingCategory.task && o.body == "", "\(what)")
            if !zh {
                let words = switch c.reason {
                case "answered": c.by.isEmpty ? "Answered" : "Answered at \(c.by)"
                case "expired": "Expired"
                default: "Withdrawn"
                }
                #expect(o.title == words, "\(what): \(o.title)")
            }
            #expect(o.subtitle == place, "\(what)")
            #expect(o.removeLocal == [RingRefs.notice(RingRefs.request(Self.inbox, b.ref, approval: true)),
                                      RingRefs.notice(RingRefs.request(Self.inbox, b.ref, approval: false))], "\(what)")
        default:
            Issue.record("\(what): unexpected kind \(b.kind)")
        }
        // Nothing of the payload stays: userInfo is the ring's members and their MAC.
        #expect(o.userInfo["anet.msg"] == b.id && o.userInfo["anet.inbox"] == Self.inbox && o.userInfo["anet.kind"] == b.kind, "\(what)")
        #expect(o.userInfo["anet.s"] == nil && o.userInfo["anet.c"] == nil && o.userInfo["anet.mac"] != nil, "\(what)")
    }

    @Test func theExtensionWordsEveryPushInBothLanguagesWithAndWithoutPreviews() throws {
        for p in cap.pushes {
            for previews in [true, false] {
                for language in ["en", "zh-Hans"] {
                    let (store, ledger) = try phone()
                    let o = RingRun.open(userInfo: try Self.userInfo(p), keys: store, inboxes: [Self.inbox: Self.computer], ledger: ledger,
                                         previews: previews, language: language, now: Date(timeIntervalSince1970: TimeInterval(p.at)))
                    try expect(p, o, previews: previews, language: language)
                    // The app accepts the members only with their MAC, and refuses them once one is changed.
                    let info = try #require(RingInfo.verified(o.userInfo, keys: store), "\(p.scenario)")
                    let id = try Self.body(p).id
                    #expect(info.msg == id)
                    var forged = o.userInfo
                    forged["anet.ref"] = RingRefs.task(Self.inbox, "t-forged")
                    #expect(RingInfo.verified(forged, keys: store) == nil, "\(p.scenario)")
                }
            }
        }
    }

    @Test func onePhoneReceivingTheRunInOrder() throws {
        // One phone receives every push of the run in order, as the rig sent them: no push is taken for a duplicate, each close takes
        // the reference of the request whose ring came before it (same collapse value), and a close never sounds.
        let (store, ledger) = try phone()
        var asks: [String: (collapse: String, ref: String)] = [:]
        for p in cap.pushes {
            let b = try Self.body(p)
            let info = try Self.userInfo(p)
            let c = try #require((info["anet"] as? [String: Any])?["c"] as? String)
            let o = RingRun.open(userInfo: info, keys: store, inboxes: [Self.inbox: Self.computer], ledger: ledger, previews: true, language: "en",
                                 now: Date(timeIntervalSince1970: TimeInterval(p.at)))
            #expect(o.detail == b.kind, "\(p.scenario): \(o.detail)")
            switch b.kind {
            case "ask":
                #expect(asks[b.ref] == nil, "\(p.scenario): two rings for one request")
                asks[b.ref] = (c, try #require(o.userInfo["anet.ref"]))
                #expect(o.category == RingCategory.approval || o.category == RingCategory.approvalHigh || o.category.hasPrefix("chat.anet.hi.inbox.cat.question"))
            case "close":
                let ask = try #require(asks[b.ref], "\(p.scenario): a close without its request's ring")
                #expect(ask.collapse == c, "\(p.scenario): the close does not replace its request's banner")
                #expect(o.userInfo["anet.ref"] == ask.ref, "\(p.scenario)")
                #expect(!o.sound && o.level == .passive)
            default:
                break
            }
        }
        // The two concurrent requests of one task keep banners of their own.
        let collapses = asks.values.map(\.collapse)
        #expect(Set(collapses).count == collapses.count)
        #expect(asks.count >= 2)
        // The same push again is a duplicate: quiet, no actions.
        let last = try #require(cap.pushes.last)
        let again = RingRun.open(userInfo: try Self.userInfo(last), keys: store, inboxes: [Self.inbox: Self.computer], ledger: ledger, previews: true,
                                 language: "en", now: Date(timeIntervalSince1970: TimeInterval(last.at + 5)))
        #expect(again.detail == "duplicate" && !again.sound && again.level == .passive && again.category == RingCategory.task)
        // Long after its sealing the push is stale.
        let (store2, ledger2) = try phone()
        let late = RingRun.open(userInfo: try Self.userInfo(last), keys: store2, inboxes: [Self.inbox: Self.computer], ledger: ledger2, previews: true,
                                language: "en", now: Date(timeIntervalSince1970: TimeInterval(try Self.body(last).sent + 4 * 3600 + 301)))
        #expect(late.detail == "stale" && !late.sound && late.level == .passive)
    }

    @Test func aPhoneWithOtherKeysCannotReadThem() throws {
        let kc = FakeKeychain()
        let store = RingKeyStore(accessGroup: "TEAM.chat.anet.hi.shared", shim: kc.shim)
        try store.put(inbox: Self.inbox, secret: [UInt8](repeating: 7, count: 32))
        for p in cap.pushes {
            let o = RingRun.open(userInfo: try Self.userInfo(p), keys: store, inboxes: [Self.inbox: Self.computer], ledger: nil, previews: true,
                                 language: "en", now: Date(timeIntervalSince1970: TimeInterval(p.at)))
            let text = try Self.body(p).body
            #expect(o.detail == "bad_ring" && !o.sound && o.level == .passive && o.title == "ANet Hi", "\(p.scenario)")
            #expect(text.isEmpty || !o.body.contains(text), "\(p.scenario)")
        }
    }
}
