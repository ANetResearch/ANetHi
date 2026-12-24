import ANetWire
import Foundation
import Security
import Testing
@testable import ANetNotify

/// A phone with one paired Inbox whose ring keys are in a fake keychain, a ledger in a temporary directory, and the Inbox's name.
struct RingRig {
    static let inbox = "1a2b3c4d"
    static let now = Date(timeIntervalSince1970: 1_766_570_100)
    static var nowS: Int64 { Int64(now.timeIntervalSince1970) }
    let kc = FakeKeychain()
    let keys: RingKeyStore
    let ledger: RingLedger
    let k: InboxRing.Keys
    var inboxes = [RingRig.inbox: "Office Mac"]

    init(secret: [UInt8] = [UInt8](0..<32)) throws {
        keys = RingKeyStore(accessGroup: "TEAM.chat.anet.hi.shared", shim: kc.shim)
        ledger = RingLedger(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ring-ledger-" + UUID().uuidString, isDirectory: true))
        k = try InboxRing.derive(secret: secret)
        try keys.put(inbox: Self.inbox, seal: k.seal, collapse: k.collapse)
    }

    /// The payload of the relay's ring push for `b`, sealed under this rig's key (`group`: another collapse group, for a mismatch).
    func push(_ b: InboxRing.Body, keys: InboxRing.Keys? = nil, group: String? = nil) throws -> [AnyHashable: Any] {
        let k = keys ?? self.k
        let c = InboxRing.collapse(key: k.collapse, group: group ?? b.group)
        let s = try InboxRing.seal(key: k.seal, collapse: c, body: b.encoded())
        return ["aps": ["alert": ["loc-key": "ANET_PUSH_BODY", "title-loc-key": "ANET_PUSH_TITLE"], "content-available": 1, "mutable-content": 1, "sound": "default"],
                "anet": ["c": c, "s": B64URL.encode(s), "v": 1]]
    }

    func run(_ info: [AnyHashable: Any], previews: Bool = true, language: String? = "en", now: Date = RingRig.now, noKeys: Bool = false) -> RingRun.Output {
        RingRun.open(userInfo: info, keys: noKeys ? nil : keys, inboxes: inboxes, ledger: ledger, previews: previews, language: language, now: now)
    }

    static func done(id: String = "r-k3m5n7p2q4r6s8t2", sent: Int64 = RingRig.nowS) -> InboxRing.Body {
        InboxRing.Body(id: id, kind: "done", ref: "t-a2b3c4d5e6f7g2h3", at: sent - 1, sent: sent, title: "Fix the flaky login test",
                       body: "The test waited on a stale fixture; it is fixed and all 214 tests pass.", agent: "Claude Code")
    }
    static func failed() -> InboxRing.Body {
        InboxRing.Body(id: "r-f6g7h2j3k4m5n6p7", kind: "failed", ref: "t-b3c4d5e6f7g2h3j4", at: nowS, sent: nowS, title: "Upgrade the build tools",
                       body: "Claude Code stopped: the API returned an error (overloaded).", agent: "Claude Code")
    }
    static func ask(id: String = "a-m2n3p4q5r6s7t2u3", type: String = "approval", form: String = "", risk: Int = 1, free: Int = 0, clipped: Bool = false,
                    body: String = "Bash: npm test -- --runInBand", expires: Int64 = RingRig.nowS + 1800) -> InboxRing.Body {
        InboxRing.Body(id: id, kind: "ask", ref: id, task: "t-a2b3c4d5e6f7g2h3", at: nowS, sent: nowS, title: "Fix the flaky login test", body: body, agent: "Claude Code",
                       ask: InboxRing.Ask(type: type, form: form, risk: risk, deny: type == "approval" ? 1 : 2, free: free, expires: expires, clipped: clipped))
    }
    static func attention() -> InboxRing.Body {
        InboxRing.Body(id: "n-z2a3b4c5d6e7f2g3", kind: "attention", ref: "t-a2b3c4d5e6f7g2h3", task: "t-a2b3c4d5e6f7g2h3", at: nowS, sent: nowS,
                       title: "Fix the flaky login test", body: "Claude Code needs your attention", agent: "Claude Code")
    }
    static func close(ref: String = "a-m2n3p4q5r6s7t2u3", reason: String = "answered", by: String = "Terminal") -> InboxRing.Body {
        InboxRing.Body(id: "c-p3q4r5s6t7u2v3w4", kind: "close", ref: ref, at: nowS + 60, sent: nowS + 61, agent: "Claude Code",
                       close: InboxRing.Close(reason: reason, by: by))
    }
}

@Suite struct RingRunWordsTests {
    @Test func doneAndFailedWithPreviewsInBothLanguages() throws {
        let rig = try RingRig()
        let d = rig.run(try rig.push(RingRig.done()))
        #expect(d.title == "Fix the flaky login test" && d.subtitle == "Finished · Claude Code on Office Mac")
        #expect(d.body.hasPrefix("The test waited") && d.sound && d.level == .active && d.category == RingCategory.task && d.thread == "chat.anet.hi.inbox")
        #expect(d.detail == "done" && d.removeLocal == ["chat.anet.hi.inbox.inbt_1a2b3c4d_t-a2b3c4d5e6f7g2h3"])
        let rig2 = try RingRig()
        let f = rig2.run(try rig2.push(RingRig.failed()), language: "zh-Hans")
        #expect(f.title == "Upgrade the build tools" && f.subtitle == "失败 · Office Mac 上的 Claude Code" && f.level == .timeSensitive && f.sound)
        let rig3 = try RingRig()
        #expect(rig3.run(try rig3.push(RingRig.done()), language: "zh-Hans").subtitle == "已完成 · Office Mac 上的 Claude Code")
    }

    @Test func withPreviewsOffOnlyTheKindIsShown() throws {
        let cases: [(InboxRing.Body, String, String)] = [
            (RingRig.done(), "A task finished.", "一个任务已完成。"),
            (RingRig.failed(), "A task failed.", "一个任务失败了。"),
            (RingRig.ask(), "An agent needs your approval.", "智能体需要你批准。"),
            (RingRig.ask(type: "choice", form: "question", risk: 0, free: 40), "An agent has a question.", "智能体有问题要问你。"),
            (RingRig.ask(type: "context", risk: 1), "An agent has a question.", "智能体有问题要问你。"),
            (RingRig.attention(), "An agent needs you at the computer.", "智能体需要你回到电脑前。"),
        ]
        for (b, en, zh) in cases {
            for (lang, want) in [("en", en), ("zh-Hans", zh)] {
                let rig = try RingRig()
                let o = rig.run(try rig.push(b), previews: false, language: lang)
                #expect(o.title == "ANet Hi" && o.subtitle == "" && o.body == want, "\(b.kind) \(lang)")
                #expect(!o.body.contains("Fix the flaky") && !o.body.contains("npm"))
            }
        }
    }

    @Test func requestsWithPreviews() throws {
        let rig = try RingRig()
        let a = rig.run(try rig.push(RingRig.ask()))
        #expect(a.title == "Approval needed" && a.subtitle == "Claude Code on Office Mac · Fix the flaky login test" && a.body == "Bash: npm test -- --runInBand")
        #expect(a.level == .timeSensitive && a.sound && a.category == RingCategory.approval)
        #expect(a.removeLocal == ["chat.anet.hi.inbox.inba_1a2b3c4d_a-m2n3p4q5r6s7t2u3"])
        let p = try RingRig()
        #expect(p.run(try p.push(RingRig.ask(form: "plan", clipped: true))).title == "Plan to review")
        let q = try RingRig()
        let qo = q.run(try q.push(RingRig.ask(type: "choice", form: "question", risk: 0, free: 40, clipped: true)), language: "zh-Hans")
        #expect(qo.title == "问题" && qo.category == RingCategory.questionText && qo.removeLocal == ["chat.anet.hi.inbox.inbq_1a2b3c4d_a-m2n3p4q5r6s7t2u3"])
        let at = try RingRig()
        let ao = at.run(try at.push(RingRig.attention()))
        #expect(ao.title == "Needs you at the computer" && ao.subtitle == "Claude Code on Office Mac" && ao.level == .timeSensitive)
        #expect(ao.userInfo["anet.ref"] == "inbt_1a2b3c4d_t-a2b3c4d5e6f7g2h3")
    }

    @Test func closeRingsReplaceTheRequestQuietly() throws {
        for (reason, by, en, zh) in [("answered", "Terminal", "Answered at Terminal", "已在 Terminal 上回答"), ("answered", "", "Answered", "已回答"),
                                     ("expired", "", "Expired", "已过期"), ("cancelled", "ANet One", "Withdrawn", "已撤回")] {
            for previews in [true, false] {
                let rig = try RingRig()
                let o = rig.run(try rig.push(RingRig.close(reason: reason, by: by)), previews: previews)
                #expect(o.title == en && o.subtitle == "Claude Code on Office Mac" && o.body == "" && !o.sound && o.level == .passive && o.category == RingCategory.task)
                #expect(o.removeLocal == ["chat.anet.hi.inbox.inba_1a2b3c4d_a-m2n3p4q5r6s7t2u3", "chat.anet.hi.inbox.inbq_1a2b3c4d_a-m2n3p4q5r6s7t2u3"])
                let rz = try RingRig()
                #expect(rz.run(try rz.push(RingRig.close(reason: reason, by: by)), previews: previews, language: "zh-Hans").title == zh)
            }
        }
        // The close of a question that rang carries the question's reference.
        let rig = try RingRig()
        _ = rig.run(try rig.push(RingRig.ask(type: "choice", form: "question", risk: 0, free: 40)))
        #expect(rig.run(try rig.push(RingRig.close())).userInfo["anet.ref"] == "inbq_1a2b3c4d_a-m2n3p4q5r6s7t2u3")
        let known = try #require(RingInfo.read(rig.run(try rig.push(RingRig.close())).userInfo))
        #expect(known.refs.first == "inbq_1a2b3c4d_a-m2n3p4q5r6s7t2u3")
    }

    @Test func aCloseRingWithoutItsRequestsRingStandsForTheApprovalAndTheQuestion() throws {
        // An offline phone receives only the close of a question (the ask and the close share one collapse value): the ledger has no
        // entry for the request, so the close names the approval form and stands for the question of the same id too.
        let rig = try RingRig()
        let o = rig.run(try rig.push(RingRig.close()))
        let info = try #require(RingInfo.read(o.userInfo))
        #expect(info.ref == "inba_1a2b3c4d_a-m2n3p4q5r6s7t2u3")
        #expect(info.refs == ["inba_1a2b3c4d_a-m2n3p4q5r6s7t2u3", "inbq_1a2b3c4d_a-m2n3p4q5r6s7t2u3"])
        #expect(o.removeLocal.contains("chat.anet.hi.inbox.inbq_1a2b3c4d_a-m2n3p4q5r6s7t2u3"))
        // Any other ring stands for its own reference only.
        let d = try RingRig()
        #expect(try #require(RingInfo.read(d.run(try d.push(RingRig.done())).userInfo)).refs.count == 1)
        #expect(RingRefs.counterpart("inbq_k_a-1") == "inba_k_a-1" && RingRefs.counterpart("inba_k_a-1") == "inbq_k_a-1")
        #expect(RingRefs.counterpart("inbt_k_t-1") == nil && RingRefs.counterpart("") == nil)
    }

    @Test func theComputerIsNamedFromThePhonesOwnRecord() throws {
        var rig = try RingRig()
        // A body that tries to name a computer has no member for it: only `ring-inboxes.json` names one.
        let b = RingRig.done()
        var text = String(decoding: b.encoded(), as: UTF8.self)
        text.removeLast()
        text += #","host":"Someone else's PC","computer":"Someone else's PC"}"#
        let c = InboxRing.collapse(key: rig.k.collapse, group: b.group)
        let s = try InboxRing.seal(key: rig.k.seal, collapse: c, body: Array(text.utf8))
        let push: [AnyHashable: Any] = ["anet": ["c": c, "s": B64URL.encode(s), "v": 1]]
        let o = rig.run(push)
        #expect(o.subtitle == "Finished · Claude Code on Office Mac" && !"\(o)".contains("Someone else"))
        // Without a recorded name, the agent alone.
        rig.inboxes = [:]
        let rig2 = rig
        #expect(rig2.run(try rig2.push(RingRig.done(id: "r-2"))).subtitle == "Finished · Claude Code")
    }

    @Test func charactersABannerMustNotRenderAreReplacedAndClipTheRequest() throws {
        let rig = try RingRig()
        let o = rig.run(try rig.push(RingRig.ask(body: "Bash: mv report\u{202E}gnp.exe /tmp")))
        #expect(o.body == "Bash: mv report\u{FFFD}gnp.exe /tmp" && o.category == RingCategory.approvalHigh)
    }
}

@Suite struct RingRunCategoryTests {
    @Test func allowOnlyWithPreviewsAWholeRequestBelowHighRiskAndNotAPlan() throws {
        func cat(_ b: InboxRing.Body, previews: Bool = true) throws -> String { let r = try RingRig(); return r.run(try r.push(b), previews: previews).category }
        #expect(try cat(RingRig.ask()) == RingCategory.approval)
        #expect(try cat(RingRig.ask(), previews: false) == RingCategory.approvalHigh)
        #expect(try cat(RingRig.ask(clipped: true)) == RingCategory.approvalHigh)
        #expect(try cat(RingRig.ask(risk: 2)) == RingCategory.approvalHigh)
        #expect(try cat(RingRig.ask(form: "plan")) == RingCategory.approvalHigh)
        #expect(try cat(RingRig.ask(expires: RingRig.nowS - 1)) == RingCategory.task)                  // expired: no actions
        #expect(try cat(RingRig.ask(type: "choice", form: "question", risk: 0, free: 40)) == RingCategory.questionText)
        #expect(try cat(RingRig.ask(type: "choice", form: "", risk: 0, free: 40)) == RingCategory.questionText)
        #expect(try cat(RingRig.ask(type: "choice", form: "multi", risk: 0, free: 40)) == RingCategory.question)
        #expect(try cat(RingRig.ask(type: "choice", form: "question", risk: 0, free: 0)) == RingCategory.question)
        #expect(try cat(RingRig.ask(type: "context")) == RingCategory.question)
        #expect(try cat(RingRig.done()) == RingCategory.task && cat(RingRig.attention()) == RingCategory.task && cat(RingRig.close()) == RingCategory.task)
    }
}

@Suite struct RingRunChecksTests {
    @Test func aCollapseValueOfAnotherGroupIsUnreadable() throws {
        let rig = try RingRig()
        let o = rig.run(try rig.push(RingRig.done(), group: "a-m2n3p4q5r6s7t2u3"))
        #expect(o.detail == "bad_ring" && !o.sound && o.level == .passive && o.body == "A notification could not be read" && o.category == RingCategory.task)
        #expect(rig.ledger.failures().count == 1 && rig.ledger.entry(inbox: RingRig.inbox, id: RingRig.done().id) == nil)
    }

    @Test func badSizeAndBadRingAreSilentAndCounted() throws {
        let rig = try RingRig()
        var bad = try rig.push(RingRig.done())
        bad["anet"] = ["c": "short", "s": "x"]
        let o = rig.run(bad, language: "zh-Hans")
        #expect(o.detail == "bad_size" && !o.sound && o.level == .passive && o.body == "有一条通知无法读取")
        let other = try InboxRing.derive(secret: [UInt8](repeating: 9, count: 32))
        let o2 = rig.run(try rig.push(RingRig.done(), keys: other))
        #expect(o2.detail == "bad_ring" && !o2.sound)
        #expect(rig.ledger.failures().count == 2)
        // A body that opens but breaks the contract (v 2) is unreadable too.
        let v2 = InboxRing.Body(v: 2, id: "r-1", kind: "done", ref: "t-1", at: 5, sent: RingRig.nowS)
        #expect(rig.run(try rig.push(v2)).detail == "bad_ring")
    }

    @Test func lockedKeychainMissingKeysAndNoEntitlementKeepTheSoundAndTheSealedText() throws {
        let rig = try RingRig()
        let push = try rig.push(RingRig.done())
        let anet = try #require(push["anet"] as? [String: Any])
        rig.kc.failWith = errSecInteractionNotAllowed
        let locked = rig.run(push)
        #expect(locked.detail == "locked" && locked.sound && locked.title == "ANet Hi" && locked.body == "A task finished or needs you" && locked.category == RingCategory.task)
        #expect(locked.userInfo["anet.s"] == anet["s"] as? String && locked.userInfo["anet.c"] == anet["c"] as? String && locked.userInfo["anet.fail"] == "locked")
        #expect(locked.thread == "chat.anet.hi.inbox")
        rig.kc.failWith = nil
        let none = try RingRig()
        try none.keys.remove(inbox: RingRig.inbox)
        let n = none.run(try none.push(RingRig.done()), language: "zh-Hans")
        #expect(n.detail == "no_keys" && n.sound && n.body == "有任务完成或需要你处理" && n.userInfo["anet.s"] != nil)
        #expect(rig.run(push, noKeys: true).detail == "entitlement")
        rig.kc.failWith = errSecMissingEntitlement
        #expect(rig.run(push).detail == "entitlement")
        rig.kc.failWith = nil
        #expect(rig.ledger.failures().count == 0)
        let ph = RingRun.placeholder(userInfo: push, language: "en")
        #expect(ph.sound && ph.body == "A task finished or needs you" && ph.userInfo["anet.s"] != nil)
    }

    @Test func aStaleRingIsPassiveWithoutActions() throws {
        let rig = try RingRig()
        let old = RingRig.ask(expires: RingRig.nowS + 86_400)
        var b = old; b.sent = RingRig.nowS - InboxRing.ttlS - InboxRing.skewS - 1
        let o = rig.run(try rig.push(b))
        #expect(o.detail == "stale" && !o.sound && o.level == .passive && o.category == RingCategory.task && o.subtitle.hasPrefix("Earlier notification"))
        // Within the window it is fresh.
        let rig2 = try RingRig()
        var f = old; f.sent = RingRig.nowS - InboxRing.ttlS - InboxRing.skewS
        #expect(rig2.run(try rig2.push(f)).detail == "ask")
    }

    @Test func aDuplicateIsQuiet() throws {
        let rig = try RingRig()
        #expect(rig.run(try rig.push(RingRig.done())).sound)
        let again = rig.run(try rig.push(RingRig.done()), now: RingRig.now.addingTimeInterval(600))
        #expect(again.detail == "duplicate" && !again.sound && again.level == .passive && again.subtitle.hasPrefix("Earlier notification"))
        #expect(again.removeLocal.isEmpty)
        #expect(rig.ledger.entry(inbox: RingRig.inbox, id: RingRig.done().id)?.sound == true)   // the first delivery's record stays
    }

    @Test func anAskAfterItsCloseIsShownClosed() throws {
        let rig = try RingRig()
        _ = rig.run(try rig.push(RingRig.close(reason: "answered", by: "ANet One")))
        let o = rig.run(try rig.push(RingRig.ask()))
        #expect(o.detail == "closed" && o.title == "Answered at ANet One" && !o.sound && o.level == .passive && o.category == RingCategory.task)
    }

    @Test func anExpiredRequestSaysSo() throws {
        let rig = try RingRig()
        let o = rig.run(try rig.push(RingRig.ask(expires: RingRig.nowS - 5)))
        #expect(o.detail == "expired" && o.body == "This request has expired" && !o.sound && o.level == .passive)
    }

    @Test func theBurstRule() throws {
        let rig = try RingRig()
        #expect(rig.run(try rig.push(RingRig.done(id: "r-1"))).sound)
        // A result 5 s after a result: silent. A request after it: sounds (higher urgency).
        #expect(!rig.run(try rig.push(RingRig.done(id: "r-2")), now: RingRig.now.addingTimeInterval(5)).sound)
        #expect(rig.run(try rig.push(RingRig.ask()), now: RingRig.now.addingTimeInterval(6)).sound)
        // A failure 3 s after the request: silent (same urgency); 20 s after: sounds.
        #expect(!rig.run(try rig.push(RingRig.failed()), now: RingRig.now.addingTimeInterval(9)).sound)
        #expect(rig.run(try rig.push(RingRig.attention()), now: RingRig.now.addingTimeInterval(30)).sound)
        // A result after a request within 15 s: silent.
        #expect(!rig.run(try rig.push(RingRig.done(id: "r-3")), now: RingRig.now.addingTimeInterval(35)).sound)
        // A ring delivered in the foreground made no sound: the next one is not silenced by it.
        let fg = try RingRig()
        _ = fg.run(try fg.push(RingRig.done(id: "r-1")))
        fg.ledger.markNotSounded(inbox: RingRig.inbox, id: "r-1")
        #expect(fg.ledger.entry(inbox: RingRig.inbox, id: "r-1")?.sound == false && fg.ledger.lastSound() == nil)
        #expect(fg.run(try fg.push(RingRig.done(id: "r-2")), now: RingRig.now.addingTimeInterval(3)).sound)
    }

    @Test func theLedgerHoldsOneFilePerEntry() throws {
        let rig = try RingRig()
        _ = rig.run(try rig.push(RingRig.ask()))
        _ = rig.run(try rig.push(RingRig.close()), now: RingRig.now.addingTimeInterval(60))
        let files = try FileManager.default.contentsOfDirectory(atPath: rig.ledger.dir.path).sorted()
        #expect(files.filter { $0.hasPrefix("m-") }.count == 2 && files.filter { $0.hasPrefix("c-") }.count == 1 && files.contains("last-sound"))
        #expect(files.allSatisfy { $0.count == 34 || $0 == "last-sound" })
        let e = try #require(rig.ledger.entry(inbox: RingRig.inbox, id: "a-m2n3p4q5r6s7t2u3"))
        #expect(e.ref == "inba_1a2b3c4d_a-m2n3p4q5r6s7t2u3" && e.kind == "ask" && e.sent == RingRig.nowS && e.sound)
        #expect(rig.ledger.closed(inbox: RingRig.inbox, ref: "a-m2n3p4q5r6s7t2u3")?.by == "Terminal")
        #expect(rig.ledger.rang(inbox: RingRig.inbox, id: "a-m2n3p4q5r6s7t2u3") && !rig.ledger.rang(inbox: "ffffffff", id: "a-m2n3p4q5r6s7t2u3"))
        #expect(rig.ledger.prune(now: Date().addingTimeInterval(RingLedger.keep + 60)) == 3)
        #expect(!rig.ledger.rang(inbox: RingRig.inbox, id: "a-m2n3p4q5r6s7t2u3"))
    }

    @Test func aRingOfAKindThisVersionDoesNotKnowGetsTheGenericWords() throws {
        let rig = try RingRig()
        let b = InboxRing.Body(id: "x-k3m5n7p2q4r6s8t2", kind: "later", ref: "", at: RingRig.nowS, sent: RingRig.nowS, agent: "Claude Code", urgency: 2)
        let o = rig.run(try rig.push(b))
        #expect(o.detail == "later" && o.body == "You have new activity" && o.category == RingCategory.task && o.userInfo["anet.ref"] == "")
    }

    @Test func thePreviousKeysOpenARingDuringARotation() throws {
        let rig = try RingRig()
        try rig.keys.keepPrevious(inbox: RingRig.inbox)
        let next = try InboxRing.derive(secret: [UInt8](repeating: 5, count: 32))
        try rig.keys.put(inbox: RingRig.inbox, seal: next.seal, collapse: next.collapse)
        #expect(try rig.keys.sets().map(\.previous) == [false, true])
        #expect(rig.run(try rig.push(RingRig.done(id: "r-old"))).detail == "done")
        #expect(rig.run(try rig.push(RingRig.done(id: "r-new"), keys: next)).detail == "done")
        try rig.keys.dropPrevious(inbox: RingRig.inbox)
        #expect(rig.run(try rig.push(RingRig.done(id: "r-old2"))).detail == "bad_ring")
    }
}

@Suite struct RingInfoTests {
    @Test func theAppActsOnlyOnReferencesWhoseMACVerifies() throws {
        let rig = try RingRig()
        let o = rig.run(try rig.push(RingRig.ask()))
        let info = try #require(RingInfo.verified(o.userInfo, keys: rig.keys))
        #expect(info.ref == "inba_1a2b3c4d_a-m2n3p4q5r6s7t2u3" && info.msg == "a-m2n3p4q5r6s7t2u3" && info.inbox == RingRig.inbox && info.kind == "ask")
        #expect(info.ask == RingInfo.Ask(id: "a-m2n3p4q5r6s7t2u3", type: "approval", form: "", risk: 1, deny: 1, free: 0, expires: RingRig.nowS + 1800))
        var forged = o.userInfo; forged["anet.ref"] = "inba_1a2b3c4d_a-other"
        #expect(RingInfo.verified(forged, keys: rig.keys) == nil)
        var risk = o.userInfo; risk["anet.ask.risk"] = "0"
        #expect(RingInfo.verified(risk, keys: rig.keys) == nil)
        var extra = o.userInfo; extra["anet.extra"] = "1"
        #expect(RingInfo.verified(extra, keys: rig.keys) == nil)
        var noMAC = o.userInfo; noMAC["anet.mac"] = nil
        #expect(RingInfo.verified(noMAC, keys: rig.keys) == nil)
        // A forged reference with a MAC under another key: refused.
        let other = try InboxRing.derive(secret: [UInt8](repeating: 9, count: 32))
        let f = RingInfo(ref: "inba_1a2b3c4d_a-x", msg: "a-x", inbox: RingRig.inbox, kind: "ask").userInfo(collapseKey: other.collapse)
        #expect(RingInfo.verified(f, keys: rig.keys) == nil)
        // A failure banner carries no references.
        rig.kc.failWith = errSecInteractionNotAllowed
        let locked = rig.run(try rig.push(RingRig.done()))
        rig.kc.failWith = nil
        #expect(RingInfo.verified(locked.userInfo, keys: rig.keys) == nil && RingInfo.read(locked.userInfo) == nil)
    }

    @Test func aFailureBannerIsReopenedOnceTheKeysAreReadable() throws {
        let rig = try RingRig()
        rig.kc.failWith = errSecInteractionNotAllowed
        let locked = rig.run(try rig.push(RingRig.ask()))
        #expect(RingRun.reopen(userInfo: locked.userInfo, keys: rig.keys, ledger: rig.ledger) == nil)      // still locked
        rig.kc.failWith = nil
        let r = try #require(RingRun.reopen(userInfo: locked.userInfo, keys: rig.keys, ledger: rig.ledger))
        #expect(r == RingRun.Reopened(inbox: RingRig.inbox, kind: "ask", id: "a-m2n3p4q5r6s7t2u3", subject: "a-m2n3p4q5r6s7t2u3",
                                        ref: "inba_1a2b3c4d_a-m2n3p4q5r6s7t2u3"))
        #expect(rig.ledger.entry(inbox: RingRig.inbox, id: "a-m2n3p4q5r6s7t2u3") == nil)                  // nothing recorded
        // Sealed under another key, or bound to another collapse value: not reopened.
        var other = locked.userInfo; other["anet.c"] = String(repeating: "A", count: 22)
        #expect(RingRun.reopen(userInfo: other, keys: rig.keys, ledger: rig.ledger) == nil)
        #expect(RingRun.reopen(userInfo: ["anet.fail": "locked"], keys: rig.keys, ledger: rig.ledger) == nil)
    }

    @Test func refsAreThoseOfHiCore() {
        // The same literal strings as HiCore's `InboxRefs` (asserted there too, `InboxRingTests.refsAreThoseOfTheExtension`).
        #expect(RingRefs.task("1a2b3c4d", "t-1") == "inbt_1a2b3c4d_t-1")
        #expect(RingRefs.request("1a2b3c4d", "a-1", approval: true) == "inba_1a2b3c4d_a-1")
        #expect(RingRefs.request("1a2b3c4d", "a-1", approval: false) == "inbq_1a2b3c4d_a-1")
        #expect(RingRefs.notice("inbt_1a2b3c4d_t-1") == "chat.anet.hi.inbox.inbt_1a2b3c4d_t-1")
    }

    @Test func theMailboxPathClearsWhatAPayloadSet() {
        let info: [AnyHashable: Any] = ["aps": ["alert": "x"], "anet": ["s": "x"], "anet.ref": "inba_k_a-1", "anet.mac": "m", "other": 1]
        let s = NotifyRun.scrub(info)
        #expect(Set(s.keys.compactMap { $0 as? String }) == ["aps", "other"])
    }

    @Test func previewsAreOnUnlessTurnedOff() throws {
        let d = try #require(UserDefaults(suiteName: "ring-prefs-" + UUID().uuidString))
        #expect(RingPrefs.previews(defaults: d))
        RingPrefs.setPreviews(false, defaults: d)
        #expect(!RingPrefs.previews(defaults: d))
        #expect(RingPrefs.previews(defaults: nil))
    }

    @Test func inboxNamesRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ring-inboxes-\(UUID().uuidString).json")
        try RingInboxes.write(["1a2b3c4d": "Office Mac"], to: url)
        #expect(RingInboxes.read(from: url) == ["1a2b3c4d": "Office Mac"])
        #expect(RingInboxes.read(from: nil).isEmpty)
    }

    @Test func theKeyStoreUsesItsOwnServiceAndTheSharedGroup() throws {
        let rig = try RingRig()
        #expect(rig.kc.groups == ["TEAM.chat.anet.hi.shared"])
        #expect(Set(rig.kc.items.keys) == ["seal.1a2b3c4d", "col.1a2b3c4d"])
        #expect(try rig.keys.inboxes() == ["1a2b3c4d"])
        try rig.keys.put(inbox: "99887766", secret: [UInt8](repeating: 1, count: 32))
        try rig.keys.keepPrevious(inbox: "99887766")
        #expect(try rig.keys.inboxes() == ["1a2b3c4d", "99887766"])
        #expect(try rig.keys.sets().count == 3)
        try rig.keys.remove(inbox: "99887766")
        #expect(try rig.keys.inboxes() == ["1a2b3c4d"])
    }
}
