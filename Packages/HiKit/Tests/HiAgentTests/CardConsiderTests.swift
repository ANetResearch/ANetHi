import Foundation
import Testing
import HiAgentCore
import HiCore
@testable import HiAgent

/// Marks a fixed name and address (the regex layer has no name or address rule), so the guard issues ⟦NAME_1⟧ and ⟦ADDR_1⟧.
private struct NameAddrDetector: PrivacyDetector {
    let id = DetectorID.pii
    func detect(_ text: String) async throws -> [PrivacySpan] {
        var out: [PrivacySpan] = []
        let ns = text as NSString
        for (s, k) in [("Anna Lee", PrivacyKind.name), ("12 Elm Street", .address)] {
            let r = ns.range(of: s)
            if r.location != NSNotFound { out.append(PrivacySpan(range: r.location..<(r.location + r.length), kind: k, source: .pii)) }
        }
        return out
    }
}

@MainActor
private final class ConsiderRig {
    let painter: TestPainter
    let faux: FauxProvider
    let guardValue: RedactingRequestGuard
    let stream: StreamFn
    let model = ModelInfo(id: "deepseek-flash", provider: "deepseek")

    init(_ steps: [FauxStep], painter: TestPainter? = nil) throws {
        self.painter = try painter ?? TestPainter()
        faux = FauxProvider(steps)
        let g = RedactingRequestGuard(ephemeral: SensitivePolicy(), detectors: [RegexDetector(), NameAddrDetector()])
        guardValue = g
        let f = faux
        stream = g.streamFn { m, t, o in await f.stream(model: m, context: TranscriptContext(messages: t.messages, tools: t.tools), options: o) }
    }

    func run(_ moment: CardMoment, context: CardConsiderContext? = nil) async -> CardConsider.Result {
        await CardConsider.run(moment: moment, context: context ?? Self.context, model: model, stream: stream, guard: guardValue, painter: painter)
    }

    static var context: CardConsiderContext {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return CardConsiderContext(now: Date(timeIntervalSince1970: 1_796_371_200), calendar: c, region: "CN", language: "en",
                                   palettesUsed: [.dawn, .rose], subjectsUsed: ["an alarm clock on a sunny sill", "two chairs by an open window"])
    }

    /// Everything the provider was sent, as JSON text.
    var wire: String {
        faux.requests.map { ctx in ctx.messages.map { m -> String in
            switch m {
            case .system(let s): s.content
            case .user(let u): u.content.joinedText
            case .assistant(let a): a.text + a.toolCalls.map { JSONValue.object($0.arguments).canonicalString }.joined()
            case .toolResult(let t): t.content.joinedText
            }
        }.joined(separator: "\n") }.joined(separator: "\n---\n")
    }
}

private func paint(_ scene: String, kind: String = "idea", title: String = "A small idea", palette: String = "harbor", id: String? = nil) -> FauxStep {
    .reply([.toolCall(name: "paint_card", args: ["kind": .string(kind), "scene": .string(scene), "palette": .string(palette), "title": .string(title)], id: id)])
}

private let plan = CardMoment(trigger: .note, itemID: "mem_plan", offered: [.idea, .note], text: "I want to learn watercolor this winter, slowly, one small painting a week.")

@Suite struct CardConsiderTests {
    @MainActor @Test func skipMakesNoCard() async throws {
        let rig = try ConsiderRig([.text("skip")])
        let r = await rig.run(plan)
        #expect(r.outcome == .skip)
        #expect(rig.painter.enqueued.isEmpty)
        #expect(r.sentRequest)
    }

    @MainActor @Test func oneCallOneCardNoSecondTurn() async throws {
        let rig = try ConsiderRig([paint("a jar of brushes beside a sheet of wet paper"), .text("done")])
        let r = await rig.run(plan)
        guard case .painted(let id) = r.outcome else { Issue.record("\(r.outcome)"); return }
        #expect(id.hasPrefix("card_") && id.count == 5 + 24)
        #expect(rig.painter.enqueued.count == 1)
        #expect(rig.faux.consumed == 1, "finishTurn ends the run after the paint: no second LLM turn")
        #expect(rig.painter.cards.row(id)?.itemID == "mem_plan")
        #expect(rig.painter.enqueued.first?.explicit == false)
    }

    @MainActor @Test func invalidThenValid() async throws {
        let rig = try ConsiderRig([paint("a window in Paris at dusk"), paint("a jar of brushes beside a sheet of wet paper")])
        let r = await rig.run(plan)
        #expect(r.calls == 2)
        #expect(rig.painter.enqueued.count == 1)
        if case .painted = r.outcome {} else { Issue.record("\(r.outcome)") }
        // The model saw the reason.
        #expect(rig.faux.requests.count == 2)
        #expect(rig.wire.contains(CardGuard.noNames))
    }

    @MainActor @Test func thirdCallRefused() async throws {
        let rig = try ConsiderRig([paint("a window in Paris at dusk"), paint("a quiet street in tokyo"), paint("a jar of brushes beside a sheet of wet paper"), .text("skip")])
        let r = await rig.run(plan)
        #expect(rig.painter.enqueued.isEmpty)
        #expect(r.outcome == .rejected)
        #expect(r.turns <= CardConsider.maxTurns)
        // The log line carries the fixed reasons only, never the scene.
        #expect(r.reasons.first == CardGuard.noNames)
        #expect(!r.logLine.contains("Paris") && !r.logLine.contains("tokyo") && r.logLine.hasPrefix("rejected ("))
    }

    @MainActor @Test func promptsCarryNoMomentInTheSystemAndNoMonth() async throws {
        let rig = try ConsiderRig([.text("skip")])
        _ = await rig.run(plan)
        #expect(!CardConsider.system.contains("watercolor this winter"))
        let sys = rig.faux.requests.first?.messages.first
        if case .system(let s)? = sys { #expect(!s.content.contains("one small painting a week")) } else { Issue.record("no system message") }
        let msg = CardConsider.message(plan, ConsiderRig.context)
        #expect(msg.contains("Season: winter"))
        #expect(msg.contains("Kinds offered: idea, note"))
        #expect(msg.contains("Palettes used today: dawn, rose"))
        #expect(msg.contains("Subjects used today: an alarm clock on a sunny sill; two chairs by an open window"))
        #expect(msg.contains("Title language: en"))
        let months = ["january", "february", "march", "april", "june", "july", "august", "september", "october", "november", "december"]
        let withoutMoment = msg.replacingOccurrences(of: plan.text, with: "").lowercased()
        #expect(!months.contains { withoutMoment.contains($0) })
        #expect(!withoutMoment.contains("2026"))
    }

    @MainActor @Test func phoneAndEmailNeverLeave() async throws {
        let rig = try ConsiderRig([paint("a teapot by a bright window"), .text("done")])
        let m = CardMoment(trigger: .note, itemID: "mem_tea", offered: [.idea, .note],
                           text: "Tea later with an old friend, she said call 13812345678 or write to anna@example.com, it felt like old times.")
        let r = await rig.run(m)
        #expect(!rig.wire.contains("13812345678"))
        #expect(!rig.wire.contains("anna@example.com"))
        guard case .painted = r.outcome else { Issue.record("\(r.outcome)"); return }
        let body = try #require(try JSONSerialization.jsonObject(with: rig.painter.bodies[0]) as? [String: Any])
        #expect(body["prompt"] as? String == CardStyle.prompt(scene: "a teapot by a bright window", palette: .harbor))
        let raw = String(decoding: rig.painter.bodies[0], as: UTF8.self)
        #expect(!raw.contains("13812345678") && !raw.contains("anna@example.com") && !raw.contains("A small idea"))
    }

    @MainActor @Test(arguments: ["a teacup for ⟦NAME_1⟧ on a sill", "a quiet door at ⟦ADDR_1⟧ in rain", "a letter from ⟦EMAIL_1⟧ on a table"])
    func rehydratedPlaceholdersAreRejected(_ scene: String) async throws {
        let rig = try ConsiderRig([paint(scene), .text("skip")])
        let m = CardMoment(trigger: .note, itemID: "mem_anna", offered: [.idea, .note],
                           text: "Tea with Anna Lee at 12 Elm Street, she wrote from anna@example.com and it felt like old times.")
        let r = await rig.run(m)
        #expect(!rig.wire.contains("Anna Lee") && !rig.wire.contains("12 Elm Street"), "the guard redacted the moment")
        #expect(rig.wire.contains("⟦NAME_1⟧"))
        #expect(r.outcome == .rejected)
        #expect(rig.painter.enqueued.isEmpty)
    }

    @MainActor @Test func twoRunsWithCall1MakeTwoCards() async throws {
        let painter = try TestPainter()
        let a = try ConsiderRig([paint("a jar of brushes beside a sheet of wet paper", id: "call_1")], painter: painter)
        let b = try ConsiderRig([paint("a paper boat on a still puddle", id: "call_1")], painter: painter)
        let ra = await a.run(plan)
        let rb = await b.run(CardMoment(trigger: .note, itemID: "mem_boat", offered: [.idea, .note], text: "Thinking about summers by the water when I was small."))
        guard case .painted(let x) = ra.outcome, case .painted(let y) = rb.outcome else { Issue.record("\(ra.outcome) \(rb.outcome)"); return }
        #expect(x != y)
        #expect(painter.enqueued.count == 2)
        #expect(painter.cards.allRows().count == 2)
    }

    @MainActor @Test func ephemeralGuardWritesNoRedactionRows() async throws {
        let db = try HarnessDatabase(url: nil)
        let rig = try ConsiderRig([paint("a teapot by a bright window"), .text("done")])
        _ = await rig.run(CardMoment(trigger: .note, itemID: "mem_x", offered: [.idea], text: "Call 13812345678 about the trip, Anna Lee is coming too and we are excited."))
        #expect(!rig.guardValue.session.snapshot.isEmpty, "findings exist, in memory only")
        let n = try db.db.query("SELECT count(*) FROM h_redaction").first?.first?.int
        #expect(n == 0)
    }

    @Test func lightStreamUsesAnEphemeralGuard() {
        let (stream, g) = HiKernelFactory.lightStream(auth: { throw ToolFailure("no key in tests") }, transport: { _ in throw ToolFailure("no network") },
                                                      privacy: { HiKernelFactory.PrivacyInputs() })
        _ = stream
        #expect(g.session.snapshot.isEmpty)
    }

    @Test func momentTextLimits() {
        #expect(CardMoment.noteText(String(repeating: "a", count: 2000)).count == 1200)
        let turns = (0..<9).map { (question: "q\($0) " + String(repeating: "x", count: 500), answer: "a\($0) https://x.example/y") }
        let chat = CardMoment.chatText(turns)
        #expect(!chat.contains("q2 ") && chat.contains("q3 ") && chat.contains("q8 "))
        #expect(chat.contains("link") && !chat.contains("https://"))
        let run = CardMoment.runText(goal: "plan a trip" + HiToolSet.attachedContentMarker + "OCR text", result: String(repeating: "r", count: 900))
        #expect(!run.contains("OCR text"))
        #expect(run.count <= "Asked: ".count + 400 + "\nResult: ".count + 600)
    }
}
