import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

/// A painter over a real `CardVault` that runs the real atomic gate (`CardPaintGate`) on the main actor, like `LiveCardStore`,
/// and records what would go to the image service (the body is rebuilt from the row, as the painter session does).
@MainActor final class TestPainter: CardPainting {
    let cards: CardVault
    var availability: CardAvailability = .ready
    var now: Date
    private(set) var enqueued: [CardPaintRequest] = []
    private(set) var bodies: [Data] = []
    let client = GravitexClient(baseURL: "https://img.example", model: nil)!

    init(now: Date = Date(timeIntervalSince1970: 1_796_371_200)) throws {
        let v = try Vault(directory: FileManager.default.temporaryDirectory.appendingPathComponent("pc-\(UUID())"))
        cards = CardVault(vault: v)
        self.now = now
    }

    func paint(_ r: CardPaintRequest) async -> CardPaintResult {
        let res = CardPaintGate.admit(r, cards: cards, availability: availability, now: now)
        if case .painting(let id) = res, let row = cards.row(id) {
            enqueued.append(r)
            bodies.append(client.body(scene: row.scene, palette: row.palette))
        }
        return res
    }

    var day: String { CardPolicy.dayKey(now, calendar: cards.calendar) }
}

private func call(_ t: any HiTool, _ args: JSONObject, key: String = "hi:" + String(repeating: "ab", count: 32)) async throws -> AgentToolResult {
    guard case .result(let r) = try await t.execute(ToolInvocation(toolCallId: "call_1", arguments: args, idempotencyKey: key)) else { throw ToolFailure("parked") }
    return r
}

private let good: JSONObject = ["kind": "idea", "scene": "a jar of brushes beside a sheet of wet paper", "palette": "harbor", "title": "A small idea"]

@Suite struct PaintCardToolTests {
    @MainActor func tools(_ rig: HubRig, painter: (any CardPainting)?, origin: HarnessOrigin = .user, tainted: Bool = false, goal: String = "paint me a card of my watercolor plan",
                          originals: [String] = []) -> [any HiTool] {
        var e = rig.env(RunContext(runID: "run1", sessionID: "sess", requestID: "loc_req1", origin: origin, trustCap: 2, tainted: tainted, goal: goal))
        e.cards = painter
        e.redactionOriginals = { originals }
        return HiToolSet.make(e)
    }

    @MainActor @Test func validCallEnqueuesOnceWithTheExactPrompt() async throws {
        let rig = try HubRig(); let p = try TestPainter()
        let t = try #require(tools(rig, painter: p).first { $0.name == "paint_card" })
        #expect(t.annotations == ToolAnnotations(readOnly: false, destructive: false, openWorld: true))
        #expect(t.replay == .safe && t.minTrust == .askEveryStep)
        #expect(!HiToolSet.effectFreeTools.contains("paint_card"))
        #expect(HiToolSet.phrase(for: "paint_card") == "paint a picture card")
        let key = "hi:" + String(repeating: "cd", count: 32)
        let r = try await call(t, good, key: key)
        let id = "card_" + String(repeating: "cd", count: 12)
        #expect(r.content.joinedText == "painting: " + id)
        #expect(!r.isError)
        #expect(p.enqueued.count == 1)
        let body = try #require(try JSONSerialization.jsonObject(with: p.bodies[0]) as? [String: Any])
        #expect(body["prompt"] as? String == CardStyle.prompt(scene: "a jar of brushes beside a sheet of wet paper", palette: .harbor))
        #expect(p.cards.row(id)?.sourceRun == "loc_req1", "source_run recorded")
        #expect(p.cards.row(id)?.itemID == "loc_req1", "no item_id: the card belongs to the run")
        // Replay with the same key: found, not enqueued again.
        let again = try await call(t, good, key: key)
        #expect(again.content.joinedText == "painting: " + id)
        #expect(p.enqueued.count == 1)
        // Another call for the same item: one live card per item.
        let other = try await call(t, good, key: "hi:" + String(repeating: "ef", count: 32))
        #expect(other.content.joinedText == "exists: " + id)
        #expect(p.enqueued.count == 1)
    }

    @MainActor @Test func rejectionsReturnTheirReason() async throws {
        let rig = try HubRig(); let p = try TestPainter()
        let t = try #require(tools(rig, painter: p).first { $0.name == "paint_card" })
        let cases: [(JSONObject, String)] = [
            (["kind": "idea", "scene": "a window in Paris at dusk", "palette": "dusk", "title": "Quiet dusk"], "rejected: " + CardGuard.noNames),
            (["kind": "idea", "scene": "a cafe sign that says hello", "palette": "dusk", "title": "Quiet dusk"], "rejected: " + CardGuard.noWriting),
            (["kind": "idea", "scene": "a hospital window at dawn", "palette": "dusk", "title": "Quiet dusk"], "rejected: " + CardGuard.noSensitive),
            (["kind": "idea", "scene": "parked at level B2 again", "palette": "dusk", "title": "Quiet dusk"], "rejected: " + CardGuard.plainWords),
            (["kind": "idea", "scene": "a jar of brushes on a desk", "palette": "dusk", "title": "Meeting at 3"], "rejected: " + CardGuard.titleEnglish),
            (["kind": "idea", "scene": "a jar of brushes on a desk", "palette": "dusk", "title": "早起出发"], "rejected: " + CardGuard.titleLanguage),
            (["kind": "idea", "scene": "a jar of brushes on a desk", "palette": "dusk", "title": "Quiet dusk", "item_id": "mem_none"], "rejected: item_id: no memory with that id"),
        ]
        for (args, want) in cases {
            let r = try await call(t, args)
            #expect(r.isError, "\(want)")
            #expect(r.content.joinedText == want)
        }
        #expect(p.enqueued.isEmpty)
    }

    @MainActor @Test func capSkips() async throws {
        let rig = try HubRig(); let p = try TestPainter()
        try p.cards.setAttempts(6, on: p.day)
        let t = try #require(tools(rig, painter: p).first { $0.name == "paint_card" })
        let r = try await call(t, good)
        #expect(r.content.joinedText == "skipped: daily limit")
        #expect(!r.isError)
        p.availability = .off
        #expect(try await call(t, good, key: "hi:" + String(repeating: "11", count: 32)).content.joinedText == "skipped: cards are off")
    }

    @MainActor @Test func toolAbsentWhereItMustBe() throws {
        let rig = try HubRig(); let p = try TestPainter()
        func has(_ ts: [any HiTool]) -> Bool { ts.contains { $0.name == "paint_card" } }
        #expect(has(tools(rig, painter: p)))
        #expect(!has(tools(rig, painter: nil)))
        for o in [HarnessOrigin.peer(aid: "a", role: .owner), .wake, .share, .intent] { #expect(!has(tools(rig, painter: p, origin: o)), "\(o)") }
        #expect(!has(tools(rig, painter: p, tainted: true)))
        #expect(!has(tools(rig, painter: p, goal: "summarise this" + HiToolSet.attachedContentMarker + "some OCR text")))
    }

    @MainActor @Test func rehydratedOriginalIsRejected() async throws {
        let rig = try HubRig(); let p = try TestPainter()
        let t = try #require(tools(rig, painter: p, originals: ["Anna"]).first { $0.name == "paint_card" })
        let r = try await call(t, ["kind": "idea", "scene": "anna's teacup on a sill", "palette": "rose", "title": "Quiet tea"])
        #expect(r.isError && r.content.joinedText.hasPrefix("rejected: scene:"))
        #expect(p.enqueued.isEmpty)
    }

    @MainActor @Test func itemIDMustBeAnExistingMemory() async throws {
        let rig = try HubRig(); let p = try TestPainter()
        try rig.vault.upsert(MemoryItem(id: "mem_plan", kind: .text, entry: .hiInput, userText: "I want to learn watercolor this winter"))
        let t = try #require(tools(rig, painter: p).first { $0.name == "paint_card" })
        var args = good; args["item_id"] = "mem_plan"
        let r = try await call(t, args)
        #expect(r.content.joinedText.hasPrefix("painting: "))
        #expect(p.enqueued.first?.itemID == "mem_plan" && p.enqueued.first?.sourceRun == "loc_req1" && p.enqueued.first?.explicit == true)
    }

    @MainActor @Test func policyAllowsUnlockedAndBlocksLocked() throws {
        let rig = try HubRig(); let p = try TestPainter()
        let t = try #require(tools(rig, painter: p).first { $0.name == "paint_card" })
        #expect(PolicyEngine.ownerConsented == ["paint_card"])
        #expect(PolicyEngine.authorize(tool: t, args: [:], effectiveTrust: .askEveryStep, tainted: false, locked: false) == .allow)
        #expect(PolicyEngine.authorize(tool: t, args: [:], effectiveTrust: .askEveryStep, tainted: false, locked: true) == .block(reason: "Hi is locked"))
        #expect(PolicyEngine.authorize(tool: t, args: [:], effectiveTrust: .lookOnly, tainted: false, locked: false) == .block(reason: "Tool paint_card not found"))
    }

    /// Five attempts already (cap minus one); a task-run call and a consider call start together: exactly one is enqueued.
    @MainActor @Test func capRace() async throws {
        let rig = try HubRig(); let p = try TestPainter()
        try p.cards.setAttempts(5, on: p.day)
        let task = try #require(tools(rig, painter: p).first { $0.name == "paint_card" })
        let consider = PaintCardTool.make(description: PaintCardTool.considerDescription,
                                          binding: .init(itemID: "mem_other", offered: [.idea, .note], moment: "I want to learn watercolor", language: { "en" },
                                                         originals: { [] }, explicit: false), painter: p)
        async let a = call(task, good, key: "hi:" + String(repeating: "aa", count: 32))
        async let b = call(consider, good, key: "hi:" + String(repeating: "bb", count: 32))
        let texts = try await [a.content.joinedText, b.content.joinedText]
        #expect(texts.filter { $0.hasPrefix("painting: ") }.count == 1, "\(texts)")
        #expect(texts.filter { $0 == "skipped: daily limit" }.count == 1, "\(texts)")
        #expect(p.enqueued.count == 1)
        #expect(p.cards.attempts(on: p.day) == 6)
    }
}
