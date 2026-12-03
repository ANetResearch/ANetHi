import Foundation
import Testing
@testable import HiIntent

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t: Date
    init(_ t: Date) { self.t = t }
    var now: Date { lock.withLock { t } }
    func advance(days: Double) { lock.withLock { t = t.addingTimeInterval(days * 86_400) } }
    func advance(seconds: Double) { lock.withLock { t = t.addingTimeInterval(seconds) } }
}

private func tempLogURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("hiintent-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("intent-corrections.jsonl")
}

private func close(_ a: Double, _ b: Double, _ eps: Double = 1e-9) -> Bool { abs(a - b) < eps }

@Suite struct PersonalBiasTests {
    @Test func recordMovesChosenUpAndPredictedDown() {
        var b = PersonalBias()
        b.record(predicted: .note, chosen: .chat)
        #expect(close(b[.chat], 0.1))
        #expect(close(b[.note], -0.1))
        #expect(b[.task] == 0)
        b.record(predicted: .chat, chosen: .chat)
        #expect(close(b[.chat], 0.1))
    }

    @Test func clampsToPlusMinusOne() {
        var b = PersonalBias()
        for _ in 0..<50 { b.record(predicted: .note, chosen: .chat) }
        #expect(b[.chat] == 1.0)
        #expect(b[.note] == -1.0)
        for _ in 0..<50 { b.record(predicted: .chat, chosen: .note) }
        #expect(b[.chat] == -1.0)
        #expect(b[.note] == 1.0)
    }

    @Test func decayIsPerDayMultiplicative() {
        var b = PersonalBias()
        b.record(predicted: .note, chosen: .chat)
        let d = b.decayed(days: 1)
        #expect(close(d[.chat], 0.1 * 0.98))
        #expect(close(b.decayed(days: 10)[.note], -0.1 * pow(0.98, 10)))
        #expect(b.decayed(days: 0) == b)
        #expect(b.decayed(days: -3) == b)
    }
}

@Suite struct CorrectionLogTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func appendOnlyJsonlWithRecordFields() throws {
        let url = tempLogURL()
        let clock = TestClock(t0)
        let log = CorrectionLog(url: url, clock: { clock.now })
        #expect(try log.record(body: "via=typed\nmsg=hi", predicted: .note, chosen: .chat))
        clock.advance(seconds: 5)
        #expect(try log.record(body: "second", predicted: .chat, chosen: .task))
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        let recs = log.records()
        #expect(recs.count == 2)
        #expect(recs[0].body == "via=typed\nmsg=hi")
        #expect(recs[0].predicted == .note && recs[0].chosen == .chat)
        #expect(recs[1].at.timeIntervalSince(recs[0].at) == 5)
        let obj = try #require(JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        #expect(Set(obj.keys) == ["body", "predicted", "chosen", "at"])
        // 每行是独立的 JSON（正文里的换行被转义）。
        #expect(!lines[0].contains("\n"))
    }

    @Test func sameModeIsNotLogged() throws {
        let url = tempLogURL()
        let log = CorrectionLog(url: url, clock: { self.t0 })
        #expect(try log.record(body: "x", predicted: .chat, chosen: .chat) == false)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(log.currentBias() == PersonalBias.zero)
    }

    @Test func biasUpdatesAndDecaysWithInjectedClock() throws {
        let url = tempLogURL()
        let clock = TestClock(t0)
        let log = CorrectionLog(url: url, clock: { clock.now })
        try log.record(body: "a", predicted: .note, chosen: .chat)
        #expect(close(log.currentBias()[.chat], 0.1))
        clock.advance(days: 10)
        #expect(close(log.currentBias()[.chat], 0.1 * pow(0.98, 10)))
        #expect(close(log.currentBias()[.note], -0.1 * pow(0.98, 10)))
        // 再记一次：先衰减旧值，再 +0.1
        try log.record(body: "b", predicted: .note, chosen: .chat)
        #expect(close(log.currentBias()[.chat], 0.1 * pow(0.98, 10) + 0.1))
    }

    @Test func clampsAfterManyCorrections() throws {
        let log = CorrectionLog(url: tempLogURL(), clock: { self.t0 })
        for i in 0..<30 { try log.record(body: "\(i)", predicted: .note, chosen: .task) }
        #expect(log.currentBias()[.task] == 1.0)
        #expect(log.currentBias()[.note] == -1.0)
    }

    @Test func reloadReplaysTheLog() throws {
        let url = tempLogURL()
        let clock = TestClock(t0)
        let log = CorrectionLog(url: url, clock: { clock.now })
        try log.record(body: "a", predicted: .note, chosen: .chat)
        clock.advance(days: 3)
        try log.record(body: "b", predicted: .remind, chosen: .chat)
        clock.advance(days: 2)
        let expected = log.currentBias()
        let again = CorrectionLog(url: url, clock: { clock.now })
        #expect(again.records().count == 2)
        for m in IntentMode.allCases { #expect(close(again.currentBias()[m], expected[m]), "\(m)") }
        let manual = (0.1 * pow(0.98, 3) + 0.1) * pow(0.98, 2)
        #expect(close(again.currentBias()[.chat], manual))
    }

    @Test func resetDeletesFileAndZeroesBias() throws {
        let url = tempLogURL()
        let log = CorrectionLog(url: url, clock: { self.t0 })
        try log.record(body: "a", predicted: .note, chosen: .chat)
        log.reset()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(log.currentBias() == PersonalBias.zero)
        #expect(log.records().isEmpty)
        // 重置后可以继续记
        try log.record(body: "b", predicted: .note, chosen: .app)
        #expect(close(log.currentBias()[.app], 0.1))
    }

    @Test func malformedLinesAreSkipped() throws {
        let url = tempLogURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let good = #"{"at":"2027-01-15T08:00:00Z","body":"x","chosen":"chat","predicted":"note"}"#
        try ("not json\n" + good + "\n{\"at\":1}\n\n").write(to: url, atomically: true, encoding: .utf8)
        let log = CorrectionLog(url: url, clock: { ISO8601DateFormatter().date(from: "2027-01-15T08:00:00Z")! })
        #expect(log.records().count == 1)
        #expect(close(log.currentBias()[.chat], 0.1))
    }

    @Test func clockGoingBackwardsDoesNotAmplify() throws {
        let clock = TestClock(t0)
        let log = CorrectionLog(url: tempLogURL(), clock: { clock.now })
        try log.record(body: "a", predicted: .note, chosen: .chat)
        clock.advance(days: -5)
        #expect(close(log.currentBias()[.chat], 0.1))
    }

    @Test func concurrentRecordsAreAllKept() async throws {
        let url = tempLogURL()
        let log = CorrectionLog(url: url, clock: { self.t0 })
        await withTaskGroup(of: Void.self) { g in
            for i in 0..<40 { g.addTask { _ = try? log.record(body: "\(i)", predicted: .note, chosen: .chat) } }
        }
        #expect(log.records().count == 40)
        #expect(log.currentBias()[.chat] == 1.0)
    }
}
