import Foundation
import Testing
@testable import HiCore

/// A detector that only knows a name when it is introduced as "Mr. <Name>": it MISSES the bare name later (spec 7.3 item 5).
private struct IntroducedNameDetector: PrivacyDetector {
    let id = DetectorID.lexicon
    func detect(_ text: String) async throws -> [PrivacySpan] {
        let ns = text as NSString
        guard let re = try? NSRegularExpression(pattern: #"Mr\. ([A-Z][a-z]+ [A-Z][a-z]+)"#) else { return [] }
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            let r = $0.range(at: 1); return PrivacySpan(range: r.location..<(r.location + r.length), kind: .name, source: .lexicon)
        }
    }
}

@Suite struct PrivacyRestoreTests {
    @Test func defaultPathIsUnchanged() async throws {
        // The literals below are what the pre-change implementation produced.
        let s = RedactionSession()
        let a = try await s.redact("call 13812345678 or mail a@b.com, again 13812345678")
        #expect(a.text == "call ⟦PHONE_1⟧ or mail ⟦EMAIL_1⟧, again ⟦PHONE_1⟧")
        let b = try await s.redact("also 13900001111")
        #expect(b.text == "also ⟦PHONE_2⟧")
        #expect(s.findings.map(\.placeholder) == ["⟦PHONE_1⟧", "⟦EMAIL_1⟧", "⟦PHONE_2⟧"])
        // no known-first pass: a number the detector misses (spaced in an unrecognised way) stays as it was
        let c = try await s.redact("13 8 1234 5678")
        #expect(c.text.contains("13 8 1234 5678"))
        #expect(Redactor().redact("x 13812345678").text == "x ⟦PHONE_1⟧")
    }

    @Test func restoreKeepsPlaceholdersAndContinuesCounters() async throws {
        let s1 = RedactionSession(restoring: [])
        let t1 = try await s1.redact("Phone 13812345678, other 13900001111, mail x@y.org")
        let saved = s1.snapshot
        #expect(saved.count == 3)
        let s2 = RedactionSession(restoring: saved)
        let t2 = try await s2.redact("Phone 13812345678 and mail x@y.org")
        #expect(t2.text == "Phone ⟦PHONE_1⟧ and mail ⟦EMAIL_1⟧")
        #expect(t1.text.contains("⟦PHONE_1⟧") && t1.text.contains("⟦PHONE_2⟧"))
        let t3 = try await s2.redact("new one 13700002222")
        #expect(t3.text == "new one ⟦PHONE_3⟧", "counters continue after the restored maximum")
        #expect(s2.rehydrate("⟦PHONE_2⟧ and ⟦PHONE_3⟧") == "13900001111 and 13700002222")
    }

    @Test func knownOriginalsFirstCatchesWhatTheDetectorMissedEarlier() async throws {
        let d: [any PrivacyDetector] = [IntroducedNameDetector()]
        let plain = RedactionSession(detectors: d)
        _ = try await plain.redact("Mr. Zhang Wei called")
        let miss = try await plain.redact("Zhang Wei called again")
        #expect(miss.text == "Zhang Wei called again", "default path: the detector misses the bare name")

        let known = RedactionSession(detectors: d, restoring: [])
        let first = try await known.redact("Mr. Zhang Wei called")
        #expect(first.text == "Mr. ⟦NAME_1⟧ called")
        let second = try await known.redact("Zhang Wei called again, zhang wei is not a match")
        #expect(second.text == "⟦NAME_1⟧ called again, zhang wei is not a match")
        // and after a restart the table still protects it
        let restored = RedactionSession(detectors: d, restoring: known.snapshot)
        #expect(try await restored.redact("ask Zhang Wei").text == "ask ⟦NAME_1⟧")
    }

    @Test func knownPhoneMatchesFormattedVariants() async throws {
        let s = RedactionSession(restoring: [PrivacyFinding(kind: .phone, original: "13812345678", placeholder: "⟦PHONE_1⟧")])
        #expect(try await s.redact("dial 138 1234 5678 now").text == "dial ⟦PHONE_1⟧ now")
        #expect(try await s.redact("dial 138-1234-5678 now").text == "dial ⟦PHONE_1⟧ now")
        #expect(try await s.redact("dial 1381234567890 now").text.contains("⟦PHONE_1⟧") == false, "a longer number is a different number")
    }

    @Test func knownOriginalBeatsOverlappingDetectorSpan() async throws {
        let s = RedactionSession(restoring: [PrivacyFinding(kind: .name, original: "Wei", placeholder: "⟦NAME_1⟧")])
        let r = try await s.redact("Wei mailed wei@example.com")
        #expect(r.text.hasPrefix("⟦NAME_1⟧ mailed "))
    }

    @Test func onNewFindingFiresOncePerNewOriginal() async throws {
        let s = RedactionSession(restoring: [])
        let seen = LockedList()
        s.onNewFinding = { seen.add($0.placeholder) }
        _ = try await s.redact("13812345678 and 13812345678 and a@b.com")
        _ = try await s.redact("13812345678 again")
        #expect(seen.items == ["⟦PHONE_1⟧", "⟦EMAIL_1⟧"])
        // restored findings do not fire
        let r = RedactionSession(restoring: s.snapshot)
        let seen2 = LockedList(); r.onNewFinding = { seen2.add($0.placeholder) }
        _ = try await r.redact("13812345678 a@b.com")
        #expect(seen2.items.isEmpty)
    }

    @Test func verifyOutboundStillCatchesKnownOriginals() async throws {
        let s = RedactionSession(restoring: [])
        _ = try await s.redact("card 4111111111111111")
        #expect(throws: OutboundViolation.self) { try s.verifyOutbound(["{\"content\":\"4111111111111111\"}"]) }
        try s.verifyOutbound(["{\"content\":\"⟦CARD_1⟧\"}"])
    }
}

final class LockedList: @unchecked Sendable {
    private let lock = NSLock(); private var a: [String] = []
    func add(_ s: String) { lock.withLock { a.append(s) } }
    var items: [String] { lock.withLock { a } }
}

/// Verbatim copy of `RedactionSession` as it was before WP-B (git 1b4026f), used to show the default path did not move.
private final class LegacySession: @unchecked Sendable {
    private let lock = NSLock()
    private var byOriginal: [String: String] = [:]
    private var byPlaceholder: [String: String] = [:]
    private var counters: [PrivacyKind: Int] = [:]
    func redactSync(_ text: String) -> (text: String, placeholders: [String]) {
        let spans = SpanMerger.merge(RegexDetector().detectSync(text))
        lock.lock(); defer { lock.unlock() }
        let ns = text as NSString
        var out = ""; var cursor = 0; var found: [String] = []
        for s in spans {
            out += ns.substring(with: NSRange(location: cursor, length: s.range.lowerBound - cursor))
            let original = ns.substring(with: NSRange(location: s.range.lowerBound, length: s.range.count))
            let key = RedactionSession.canonicalForTests(original, kind: s.kind)
            let ph: String
            if let p = byOriginal[key] { ph = p } else {
                counters[s.kind, default: 0] += 1
                ph = "⟦\(s.kind.rawValue)_\(counters[s.kind]!)⟧"
                byOriginal[key] = ph; byPlaceholder[ph] = original
            }
            if !found.contains(ph) { found.append(ph) }
            out += ph
            cursor = s.range.upperBound
        }
        out += ns.substring(from: cursor)
        return (out, found)
    }
}

extension RedactionSession {
    static func canonicalForTests(_ s: String, kind: PrivacyKind) -> String { canonical(s, kind: kind) }
}

@Suite struct PrivacyDefaultPathDifferentialTests {
    @Test func newDefaultPathEqualsTheLegacyImplementation() async throws {
        var rng = SystemRandomNumberGenerator()
        let pieces = ["hello", "call", "13812345678", "138 1234 5678", "13900001111", "a@b.com", "X@Y.ORG", "4111111111111111", "4111 1111 1111 1111", "110101199003074515",
                      "sk-abcdefghijklmnopqrstuvwxyz123456", "密码：hunter22", "¥1,200", "2000元", "192.168.1.1", "你好", "world", "E12345678", "（）"]
        let now = RedactionSession()
        let old = LegacySession()
        for i in 0..<400 {
            let n = Int.random(in: 1...6, using: &rng)
            let text = (0..<n).map { _ in pieces.randomElement(using: &rng)! }.joined(separator: [" ", ", ", "\n", ""].randomElement(using: &rng)!)
            let a = i % 2 == 0 ? try await now.redact(text) : now.redactSync(text)
            let b = old.redactSync(text)
            #expect(a.text == b.text, "input \(text.debugDescription)")
            #expect(a.findings.map(\.placeholder) == b.placeholders)
        }
    }
}
