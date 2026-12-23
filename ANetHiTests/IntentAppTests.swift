import AVFoundation
import Foundation
import HiCore
import HiIntent
import HiLLM
import Testing
import UIKit
@testable import ANetHi

// 意图路由在 App 里的部分（意图规格 7、8、9）：媒体信号（真 Vision）、对话回答的状态、提醒调度、文案表、Stage 占用者的年龄、纠正日志的位置。
// 路由本身（模式 -> 动作、Change / 撤销、纠正偏置）在 HiKit 的 `IntentRouterTests`（替身环境）。

// MARK: 渲染测试图 / 视频

private func renderImage(_ lines: [String], size: CGSize = CGSize(width: 1000, height: 640), font: UIFont = .monospacedSystemFont(ofSize: 44, weight: .regular)) -> URL {
    let img = UIGraphicsImageRenderer(size: size).image { ctx in
        UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        for (i, l) in lines.enumerated() { (l as NSString).draw(at: CGPoint(x: 40, y: 40 + CGFloat(i) * 80), withAttributes: [.font: font, .foregroundColor: UIColor.black]) }
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("it-\(UUID().uuidString.prefix(8)).png")
    try? img.pngData()?.write(to: url)
    return url
}

/// 8 秒的小视频，每 2 秒换一张「幻灯片」（前两秒与最后两秒文字相同）：同一页重复出现应只算一次。
private func makeVideo(slides: [[String]], secondsPerSlide: Double = 2, fps: Int32 = 2) async throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("it-\(UUID().uuidString.prefix(8)).mp4")
    let size = CGSize(width: 640, height: 360)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360,
                                                                                   AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 1]])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                                                                                                           kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    var frame: Int64 = 0
    for slide in slides {
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            for (i, l) in slide.enumerated() { (l as NSString).draw(at: CGPoint(x: 30, y: 30 + CGFloat(i) * 70), withAttributes: [.font: UIFont.systemFont(ofSize: 40), .foregroundColor: UIColor.black]) }
        }.cgImage!
        for _ in 0..<Int(secondsPerSlide * Double(fps)) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32ARGB, nil, &pb)
            guard let buf = pb else { continue }
            CVPixelBufferLockBaseAddress(buf, [])
            let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buf), width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buf),
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)
            ctx?.draw(image, in: CGRect(origin: .zero, size: size))
            CVPixelBufferUnlockBaseAddress(buf, [])
            adaptor.append(buf, withPresentationTime: CMTime(value: frame, timescale: fps))
            frame += 1
        }
    }
    input.markAsFinished()
    await writer.finishWriting()
    return url
}

// MARK: 媒体信号

@Suite @MainActor struct MediaAnalyzerTests {
    @Test func englishErrorScreenshotGivesOCRAndTheErrorScene() async {
        let url = renderImage(["Build failed", "error: cannot find 'router' in scope", "HomeComposer.swift:42:13", "Command SwiftCompile failed with a nonzero exit code"])
        let s = await MediaAnalyzer.analyze(imageAt: url)
        #expect(s.ocr.lowercased().contains("build failed"))
        #expect(s.scene.contains(.error))
        #expect(s.scene.count <= 3)
        #expect(s.frames == 1)
    }

    @Test func chineseTextIsRecognised() async {
        let url = renderImage(["订单号 8832-1190", "实付 1280.00", "合计 1280.00"], font: .systemFont(ofSize: 56))
        let s = await MediaAnalyzer.analyze(imageAt: url)
        #expect(s.ocr.contains("订单") || s.ocr.contains("实付") || s.ocr.contains("合计"), "zh-Hans OCR returned: \(s.ocr)")
    }

    @Test func receiptTextGivesTheReceiptScene() async {
        let url = renderImage(["Corner Cafe", "Coffee 3.50", "Bagel 4.25", "Tax 0.62", "Total 8.37"])
        let s = await MediaAnalyzer.analyze(imageAt: url)
        #expect(s.scene.contains(.receipt), "scenes: \(s.scene), ocr: \(s.ocr)")
    }

    @Test func aBlankImageHasNoTextAndNoCrash() async {
        let s = await MediaAnalyzer.analyze(imageAt: renderImage([]))
        #expect(s.ocr.isEmpty)
    }

    @Test func aMissingFileIsEmptyNotAnError() async {
        let s = await MediaAnalyzer.analyze(imageAt: URL(fileURLWithPath: "/nonexistent/x.png"))
        #expect(s.isEmpty)
    }

    @Test func theTimeLimitReturnsTheFallbackWithoutWaitingForTheWork() async {
        let t0 = Date()
        let r = await MediaAnalyzer.withLimit(0.1, fallback: "late") { try? await Task.sleep(for: .seconds(2)); return "done" }
        #expect(r == "late")
        #expect(Date().timeIntervalSince(t0) < 1.0)
        let ok = await MediaAnalyzer.withLimit(2, fallback: "late") { "done" }
        #expect(ok == "done")
    }

    @Test func videoKeyframesAreOCRedAndDuplicateSlidesCountOnce() async throws {
        let url = try await makeVideo(slides: [["Welcome to Hi", "Agenda today"], ["Budget review", "Q3 numbers"], ["Welcome to Hi", "Agenda today"]], secondsPerSlide: 2)
        let s = await MediaAnalyzer.analyze(videoAt: url)
        #expect(s.frames > 1 && s.frames <= 6, "frames: \(s.frames)")
        let lower = s.ocr.lowercased()
        #expect(lower.contains("welcome") && lower.contains("budget"), "ocr: \(s.ocr)")
        #expect(lower.components(separatedBy: "welcome").count - 1 == 1, "the repeated slide must be listed once: \(s.ocr)")
    }
}

// MARK: 对话回答

nonisolated final class Box<T>: @unchecked Sendable { var value: T; init(_ v: T) { value = v } }

@Suite @MainActor struct ChatThreadTests {
    private func box(_ provider: BrainBox.ChatProvider?) -> BrainBox {
        let b = BrainBox()
        b.chatOverride = provider
        return b
    }

    private func script(_ chunks: [String], delayMs: Int = 5) -> BrainBox.ChatProvider {
        { _, _, _ in AsyncStream { c in
            Task { for ch in chunks { try? await Task.sleep(for: .milliseconds(delayMs)); c.yield(.text(ch)) }; c.yield(.privacy(used: 0, redacted: 2, blocked: 0, model: "x")); c.finish() }
        } }
    }

    private func until(_ ok: @MainActor () -> Bool) async {
        for _ in 0..<300 { if ok() { return }; try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func streamsAnAnswerAndFinishesWithoutTouchingMemory() async {
        let t = ChatThread(box: box(script(["Hello ", "there."])))
        let id = t.start("hi", context: nil)
        #expect(id.hasPrefix(StageMapper.chatPrefix))
        #expect(t.current?.phase == .thinking)
        await until { t.current?.phase == .done }
        #expect(t.current?.answer == "Hello there." && t.current?.redacted == 2)
        #expect(t.turn(id)?.keptID == nil)
    }

    @Test func recentFinishedTurnsAreTheContextOfTheNextOne() async {
        let seen = Box<[HiBrain.ChatTurn]>([])
        let ctxSeen = Box<String?>(nil)
        let provider: BrainBox.ChatProvider = { turns, _, ctx in
            seen.value = turns; ctxSeen.value = ctx
            return AsyncStream { c in c.yield(.text("ok")); c.finish() }
        }
        let t = ChatThread(box: box(provider))
        t.start("first", context: nil)
        await until { t.current?.phase == .done }
        t.start("second", context: "image 1: Order 8832")
        await until { t.turns.count == 2 && t.current?.phase == .done }
        #expect(seen.value == [HiBrain.ChatTurn(user: "first", assistant: "ok")])
        #expect(ctxSeen.value == "image 1: Order 8832")
    }

    @Test func noModelFailsHonestly() async {
        let t = ChatThread(box: box(nil))
        t.start("hi", context: nil)
        #expect(t.current?.phase == .failed(.noModel))
    }

    @Test func aFailureBeforeAnyTextIsAFailureAndAfterSomeTextIsKeptAsDone() async {
        let early: BrainBox.ChatProvider = { _, _, _ in AsyncStream { c in c.yield(.failed(.offline)); c.finish() } }
        let a = ChatThread(box: box(early)); a.start("x", context: nil)
        await until { if case .failed = a.current?.phase { true } else { false } }
        #expect(a.current?.phase == .failed(.offline))
        let late: BrainBox.ChatProvider = { _, _, _ in AsyncStream { c in c.yield(.text("partial")); c.yield(.failed(.other)); c.finish() } }
        let b = ChatThread(box: box(late)); b.start("x", context: nil)
        await until { b.current?.phase == .done }
        #expect(b.current?.answer == "partial")
    }

    @Test func cancelDropsTheTurnAndStopKeepsWhatArrived() async {
        let slow = box(script(Array(repeating: "x", count: 50), delayMs: 40))
        let t = ChatThread(box: slow)
        let id = t.start("q", context: nil)
        await until { !(t.current?.answer.isEmpty ?? true) }
        t.stop(id)
        let kept = t.current?.answer ?? ""
        #expect(t.current?.phase == .stopped && !kept.isEmpty)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(t.current?.answer == kept, "no more text after stop")
        t.cancel(id)
        #expect(t.turns.isEmpty)
    }

    @Test func retryRestartsTheLastFailedQuestion() async {
        let t = ChatThread(box: box(nil))
        t.start("again?", context: nil)
        t.retryLast()
        #expect(t.turns.count == 1 && t.current?.question == "again?")
    }

    @Test func onlyAFewTurnsStayInMemory() async {
        let t = ChatThread(box: box(nil))
        for i in 0..<20 { t.start("q\(i)", context: nil) }
        #expect(t.turns.count == ChatThread.keepTurns)
    }

}

// MARK: 提醒 / 文案 / Stage / 纠正日志

@Suite @MainActor struct IntentSurfaceTests {
    @Test func fixtureSchedulerHonoursPermissionAndCancel() async {
        let on = FixtureReminderScheduler(granted: true)
        #expect(await on.schedule(id: "a", text: "t", due: Self.due(60), alarm: false) == .scheduled)
        #expect(on.scheduled["a"] != nil)
        on.cancel(id: "a")
        #expect(on.scheduled["a"] == nil)
        let off = FixtureReminderScheduler(granted: false)
        #expect(await off.schedule(id: "a", text: "t", due: Self.due(1), alarm: false) == .denied)
        #expect(off.scheduled.isEmpty)
        // Round 6: the words asked for an alarm: set when alarms are allowed; otherwise a notification, said honestly.
        #expect(await on.schedule(id: "b", text: "t", due: Self.due(60), alarm: true) == .alarm)
        on.alarmsGranted = false
        #expect(await on.schedule(id: "c", text: "t", due: Self.due(60), alarm: true) == .alarmOff)
    }

    static func due(_ s: TimeInterval) -> ReminderDue {
        ReminderDue(date: Date().addingTimeInterval(s), whenKey: "", hasTimeOfDay: true, isDeadline: false, after: s)
    }

    /// Round 6: a duration said reads back as said right after the send ("Reminder in 30 seconds" / "30 秒后提醒你"); the line that
    /// stays on afterwards says the clock time instead (a duration would go stale).
    @Test func shortReminderReceiptsReadAsSaid() {
        let was = LanguageStore.current
        defer { LanguageStore.current = was; LanguageModel.shared.refresh() }
        let at = Date()
        var o = IntentOutcome(mode: .remind, kind: .todo(.scheduled(at.addingTimeInterval(30))), predicted: .remind, isManual: false, at: at, body: "")
        o.reminderAfter = 30
        LanguageStore.current = .en; LanguageModel.shared.refresh()
        #expect(IntentCopy.line(for: o).map(V4.render) == "Reminder in 30 seconds")
        let stays = IntentCopy.line(for: o, relative: false).map(V4.render) ?? ""
        #expect(stays.hasPrefix("Reminder ") && !stays.contains("seconds"))
        var a = o; a.kind = .todo(.alarm(at.addingTimeInterval(60))); a.reminderAfter = 60
        #expect(IntentCopy.line(for: a).map(V4.render) == "Alarm in 1 minute")
        LanguageStore.current = .zhHans; LanguageModel.shared.refresh()
        #expect(IntentCopy.line(for: o).map(V4.render) == "30 秒后提醒你")
        var m = o; m.reminderAfter = 300
        #expect(IntentCopy.line(for: m).map(V4.render) == "5 分钟后提醒你")
    }

    @Test func everyModeAndOutcomeHasCopyInBothLanguages() {
        let outcomes: [IntentOutcome.Kind] = [.kept, .todo(.scheduled(Date())), .todo(.notificationsOff(Date())), .todo(.failed(Date())), .todo(.noTime),
                                              .todo(.alarm(Date())), .todo(.alarmOff(Date())), .asking, .answering,
                                              .task(.phone), .task(.computer), .task(.queuedForPairing), .approval(nil), .answered, .followUp(chat: true), .amended,
                                              .command(.openPage(.memory)), .command(.deleteLastKept), .notCommand, .undone, .nothingToUndo]
        for lang in [AppLanguage.en, .zhHans] {
            let was = LanguageStore.current
            LanguageStore.current = lang; LanguageModel.shared.refresh()
            defer { LanguageStore.current = was; LanguageModel.shared.refresh() }
            for m in IntentMode.allCases {
                let l = IntentCopy.label(m, place: .phone)
                #expect(!l.isEmpty && !l.hasPrefix("mode."), "\(m) \(lang)")
            }
            #expect(IntentCopy.label(.task, place: .computer) != IntentCopy.label(.task, place: .phone))
            for k in outcomes {
                let o = IntentOutcome(id: UUID(), mode: .note, kind: k, predicted: .note, isManual: false, at: Date(), body: "", noteID: nil, undoable: false, persists: false, place: nil)
                let s = IntentCopy.line(for: o).map(V4.render) ?? ""
                #expect(!s.isEmpty && !s.hasPrefix("intent.out"), "\(k) \(lang): \(s)")
                #expect(!s.contains("%@") && !s.contains("%lld"))
            }
        }
    }

    @Test func englishWordsAreTheOnesInTheSpec() {
        let was = LanguageStore.current
        LanguageStore.current = .en; LanguageModel.shared.refresh()
        defer { LanguageStore.current = was; LanguageModel.shared.refresh() }
        #expect(IntentCopy.label(.note) == "Keep" && IntentCopy.label(.remind) == "Remind" && IntentCopy.label(.recall) == "Recall")
        #expect(IntentCopy.label(.chat) == "Chat" && IntentCopy.label(.reply) == "Reply" && IntentCopy.label(.app) == "App")
        #expect(IntentCopy.label(.task, place: .phone) == "Task · phone" && IntentCopy.label(.task, place: .computer) == "Task · computer")
        LanguageStore.current = .zhHans; LanguageModel.shared.refresh()
        #expect(IntentCopy.label(.note) == "记下" && IntentCopy.label(.remind) == "提醒" && IntentCopy.label(.recall) == "回忆" && IntentCopy.label(.chat) == "聊聊")
        #expect(IntentCopy.label(.task, place: .phone) == "任务 · 这台手机" && IntentCopy.label(.task, place: .computer) == "任务 · 电脑")
    }

    @Test func reminderTimeReadsLikeSpeech() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 21, minute: 10))!      // 周四晚上
        func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
        let was = LanguageStore.current
        defer { LanguageStore.current = was; LanguageModel.shared.refresh() }
        LanguageStore.current = .en; LanguageModel.shared.refresh()
        #expect(IntentCopy.time(at(3, 22, 30), now: now, calendar: cal).hasPrefix("today at 10:30"))
        #expect(IntentCopy.time(at(4, 8), now: now, calendar: cal).hasPrefix("tomorrow at 8:00"))
        #expect(IntentCopy.time(at(5, 9), now: now, calendar: cal).hasPrefix("Saturday at 9:00"))
        #expect(IntentCopy.time(at(20, 9), now: now, calendar: cal).hasPrefix("Dec 20 at 9:00"))
        LanguageStore.current = .zhHans; LanguageModel.shared.refresh()
        #expect(IntentCopy.time(at(4, 8), now: now, calendar: cal) == "明天 8:00")
        #expect(IntentCopy.time(at(3, 15), now: now, calendar: cal) == "今天 15:00")
        #expect(IntentCopy.time(at(5, 9), now: now, calendar: cal) == "周六 9:00")
        let o = IntentOutcome(id: UUID(), mode: .remind, kind: .todo(.scheduled(at(4, 8))), predicted: .remind, isManual: false, at: now, body: "")
        #expect(IntentCopy.line(for: o).map(V4.render) == "明天 8:00 提醒你")
    }

    @Test func traceForAnOutcomeOpensTheKeptNote() {
        let o = IntentOutcome(id: UUID(), mode: .note, kind: .kept, predicted: .note, isManual: false, at: Date(), body: "", noteID: "mem_7", undoable: true, persists: false, place: nil)
        let t = IntentCopy.trace(for: o)
        #expect(t?.entryID == "mem_7" && t?.glyph == .note && t?.id.hasPrefix("intent:") == true)
        let failed = IntentOutcome(id: UUID(), mode: .note, kind: .failed(.save), predicted: .note, isManual: false, at: Date(), body: "", noteID: nil, undoable: false, persists: false, place: nil)
        #expect(IntentCopy.trace(for: failed) == nil)
    }

    @Test func stageAgeOnlyRestartsWhenTheOccupantChanges() {
        let s = StageState()
        var now = Date(timeIntervalSince1970: 1_000_000)
        s.clock = { now }
        let a = StageAnswer(entryID: "chat_1", question: "q", text: "", phase: .thinking(step: 3, notes: 0))
        s.occupant = .answer(a)
        let t0 = s.occupantSince
        now = now.addingTimeInterval(30)
        var streaming = a; streaming.text = "partial"; streaming.phase = .streaming
        s.occupant = .answer(streaming)
        #expect(s.occupantSince == t0, "streaming text is the same occupant")
        s.occupant = .answer(StageAnswer(entryID: "chat_2", question: "q2", phase: .done))
        #expect(s.occupantSince == now)
        now = now.addingTimeInterval(10)
        s.occupant = .none
        #expect(s.occupantSince == now)
    }

    @Test func correctionLogLivesInApplicationSupportAndIsExcludedFromBackup() throws {
        let real = NoteSession.correctionLogURL(fixture: false)
        #expect(real.lastPathComponent == "intent-corrections.jsonl")
        #expect(real.path.contains("Application Support"))
        let fixture = NoteSession.correctionLogURL(fixture: true)
        #expect(fixture.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        // 写一条：文件在、已排除出备份。
        let log = CorrectionLog(url: fixture)
        _ = try log.record(body: "via=typed\nmsg=x", predicted: .note, chosen: .chat)
        let v = try fixture.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(v.isExcludedFromBackup == true)
        log.reset()
        #expect(!FileManager.default.fileExists(atPath: fixture.path))
    }

    @Test func ocrIsTheSharedConfiguration() {
        let r = ScreenshotIngestor.textRequest()
        #expect(r.recognitionLevel == .accurate && r.usesLanguageCorrection)
        #expect(r.recognitionLanguages.map(\.maximalIdentifier).contains { $0.hasPrefix("zh") } && r.recognitionLanguages.map(\.maximalIdentifier).contains { $0.hasPrefix("en") })
    }
}
