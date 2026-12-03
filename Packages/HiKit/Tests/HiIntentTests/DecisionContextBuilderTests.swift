import Foundation
import HiCore
import Testing
@testable import HiIntent

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@Suite struct DecisionContextBuilderTests {
    @Test func plainTypedTextOnAnEmptyStage() {
        let c = DecisionContextBuilder.build(ContextInput(now: t0, text: "停车在B2-35"))
        #expect(c.via == .typed && c.stage == .empty && c.last == nil && c.agents == .unavailable)
        #expect(c.att.isEmpty && c.ocr.isEmpty && c.scene.isEmpty && c.link.isEmpty)
        #expect(c.body == "via=typed stage=none last=none agents=none\nmsg=停车在B2-35")
    }

    @Test func stageAgeAndLastAgeAreBucketed() {
        let i = ContextInput(via: .voice,
                             stage: StageSnapshot(kind: .answer, since: t0.addingTimeInterval(-30)),
                             last: SendRecord(mode: .recall, at: t0.addingTimeInterval(-300)),
                             now: t0, phoneAgent: true, computerPaired: false, text: "再详细点")
        let c = DecisionContextBuilder.build(i)
        #expect(c.via == .voice)
        #expect(c.stage == .answer && c.stageAge == .now)
        #expect(c.last == .recall && c.lastAge == .min)
        #expect(c.agents == .phone)
        #expect(c.body.hasPrefix("via=voice stage=answer/now last=recall/min agents=phone"))
        // 更久：hour / old
        let c2 = DecisionContextBuilder.build(ContextInput(stage: StageSnapshot(kind: .approval, since: t0.addingTimeInterval(-3600)),
                                                           last: SendRecord(mode: .note, at: t0.addingTimeInterval(-86_400)), now: t0, text: "好"))
        #expect(c2.stageAge == .hour && c2.lastAge == .old)
    }

    @Test func emptyStageIgnoresAgeEvenWithASince() {
        let c = DecisionContextBuilder.build(ContextInput(stage: StageSnapshot(kind: .empty, since: t0.addingTimeInterval(-5)), now: t0, text: "x"))
        #expect(c.stage == .empty && c.stageAge == .old)
        #expect(c.body.contains("stage=none "))
    }

    @Test func agentsFromPhoneAndComputer() {
        for (p, c, want) in [(false, false, AgentAvailability.unavailable), (true, false, .phone), (false, true, .computer), (true, true, .both)] {
            #expect(DecisionContextBuilder.build(ContextInput(now: t0, phoneAgent: p, computerPaired: c, text: "x")).agents == want)
        }
    }

    @Test func attachmentsCountAndOrderCanonically() {
        let atts = [AttachmentSignal(kind: .screenshot), AttachmentSignal(kind: .image), AttachmentSignal(kind: .image), AttachmentSignal(kind: .link, link: "example.com · Hello")]
        let c = DecisionContextBuilder.build(ContextInput(now: t0, attachments: atts, text: ""))
        #expect(c.att == ["image*2", "screenshot", "link"])
        #expect(c.link == "example.com · Hello")
        #expect(c.body.contains("att=image*2,screenshot,link"))
        #expect(c.body.contains("link=example.com · Hello"))
        #expect(c.body.hasSuffix("msg="))
    }

    @Test func mediaSignalsJoinOCRAndSceneAcrossAttachments() {
        let a = AttachmentSignal(kind: .screenshot, signals: MediaSignals(ocr: "Error 500\nretry later", scene: [.error]))
        let b = AttachmentSignal(kind: .image, signals: MediaSignals(ocr: "retry later\nTotal 12.50", scene: [.error, .receipt, .document, .person]))
        let c = DecisionContextBuilder.build(ContextInput(now: t0, attachments: [a, b], text: "怎么办"))
        // 行去重，首次出现的顺序
        #expect(c.ocr == "Error 500\nretry later\nTotal 12.50")
        #expect(c.scene == ["error", "receipt", "document"])      // 去重、至多 3
        #expect(c.body.contains("ocr=\"Error 500 / retry later / Total 12.50\""))
        #expect(c.body.contains("scene=error,receipt,document"))
    }

    @Test func attachmentStillAnalysingContributesOnlyItsKind() {
        let c = DecisionContextBuilder.build(ContextInput(now: t0, attachments: [AttachmentSignal(kind: .video, signals: nil)], text: ""))
        #expect(c.att == ["video"] && c.ocr.isEmpty && c.scene.isEmpty)
    }

    @Test func longTextAndOCRAreTruncatedBySerializerNotBuilder() {
        let long = String(repeating: "字", count: 300)
        let c = DecisionContextBuilder.build(ContextInput(now: t0, attachments: [AttachmentSignal(kind: .image, signals: MediaSignals(ocr: String(repeating: "a", count: 400)))], text: long))
        #expect(c.text.unicodeScalars.count == 300)
        #expect(c.body.unicodeScalars.count < 700)
        #expect(c.body.contains("…"))
    }

    // MARK: Stage 映射

    private func answer(_ id: String?, phase: StageAnswer.Phase = .done) -> StageOccupant { .answer(StageAnswer(entryID: id, question: "q", phase: phase)) }

    @Test func occupantsMapToStageKinds() {
        func snap(_ o: StageOccupant, kept: KeptNote? = nil) -> StageSnapshot { StageMapper.snapshot(occupant: o, since: t0, lastKept: kept, now: t0.addingTimeInterval(5)) }
        #expect(snap(.none).kind == .empty)
        #expect(snap(.greeting(.text("hi"))).kind == .empty)
        #expect(snap(.recording(StageRecording())).kind == .empty)
        let a = snap(.approval(StageApproval(id: "ap1", sentence: "ok?", createdAt: t0)))
        #expect(a.kind == .approval && a.target == .approval("ap1") && a.since == t0)
        let ask = snap(answer("ask_1"))
        #expect(ask.kind == .answer && ask.target == .answer("ask_1"))
        let chat = snap(answer("chat_9", phase: .streaming))
        #expect(chat.kind == .chat && chat.target == .chat("chat_9"))
        #expect(snap(.run(StageRun(id: "loc_1", task: "t", phase: .working))).kind == .taskRunning)
        #expect(snap(.run(StageRun(id: "loc_1", task: "t", phase: .working))).target == .run("loc_1"), "a reply redirects the running task")
        #expect(snap(.run(StageRun(id: "loc_1", task: "t", phase: .waiting))).kind == .taskRunning)
        #expect(snap(.run(StageRun(id: "loc_1", task: "t", phase: .paused))).target == .run("loc_1"))
        #expect(snap(.run(StageRun(id: "loc_1", task: "t", phase: .done))).target == nil, "a finished run cannot be redirected (G5)")
        let q = snap(.run(StageRun(id: "loc_1", task: "t", phase: .asking(question: "which?"))))
        #expect(q.kind == .agentAsk && q.target == .agentAsk("loc_1"))
        #expect(snap(.run(StageRun(id: "loc_1", task: "t", phase: .done))).kind == .taskDone)
        #expect(snap(.run(StageRun(id: "loc_1", task: "t", phase: .failed(reason: nil)))).kind == .taskDone)
    }

    @Test func aRecentKeptNoteIsTheStageWhenNothingElseIs() {
        let kept = KeptNote(id: "mem_1", at: t0)
        let s = StageMapper.snapshot(occupant: .none, since: nil, lastKept: kept, now: t0.addingTimeInterval(120))
        #expect(s.kind == .note && s.target == .note("mem_1") && s.since == t0)
        // 够久之后不再算
        #expect(StageMapper.snapshot(occupant: .none, since: nil, lastKept: kept, now: t0.addingTimeInterval(601)).kind == .empty)
        // 有答案在场：答案优先
        #expect(StageMapper.snapshot(occupant: answer("ask_1"), since: t0, lastKept: kept, now: t0.addingTimeInterval(10)).kind == .answer)
    }

    @Test func builderUsesTheNoteAgeFromItsKeptTime() {
        let kept = KeptNote(id: "mem_1", at: t0.addingTimeInterval(-90))
        let stage = StageMapper.snapshot(occupant: .none, since: nil, lastKept: kept, now: t0)
        let c = DecisionContextBuilder.build(ContextInput(stage: stage, now: t0, text: "改成4点"))
        #expect(c.stage == .note && c.stageAge == .min)
    }

    // MARK: 附件词表

    @Test func attachmentKinds() {
        let u = { (s: String) in URL(string: "file:///tmp/" + s)! }
        #expect(AttachmentMapping.kind(of: .text("x")) == nil)
        #expect(AttachmentMapping.kind(of: .link(URL(string: "https://a.b")!)) == .link)
        #expect(AttachmentMapping.kind(of: .image(u("a.jpg"))) == .image)
        #expect(AttachmentMapping.kind(of: .image(u("a.png")), isScreenshot: true) == .screenshot)
        #expect(AttachmentMapping.kind(of: .file(u("a.mov"), mime: nil)) == .video)
        #expect(AttachmentMapping.kind(of: .file(u("a.bin"), mime: "video/mp4")) == .video)
        #expect(AttachmentMapping.kind(of: .file(u("a.m4a"), mime: nil)) == .audio)
        #expect(AttachmentMapping.kind(of: .file(u("a.pdf"), mime: "application/pdf")) == .file)
    }

    @Test func linkLabelIsDomainAndTitle() {
        #expect(AttachmentMapping.linkLabel(url: URL(string: "https://www.example.com/a/b?q=1")!) == "example.com")
        #expect(AttachmentMapping.linkLabel(url: URL(string: "https://example.com/a")!, title: "  Hello  ") == "example.com · Hello")
    }
}
