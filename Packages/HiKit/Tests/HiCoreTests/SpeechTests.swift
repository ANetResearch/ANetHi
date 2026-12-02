import AVFoundation
import Foundation
import Testing
@testable import HiCore

@Suite struct StableTextTests {
    @Test func finalCommitsAndClearsVolatile() {
        var s = StableText()
        s.volatile("hello wor")
        s.final("hello world ")
        #expect(s.committed == "hello world " && s.shown.isEmpty && s.fullText == "hello world ")
    }

    @Test func firmPrefixNeedsTwoAgreeingUpdates() {
        var s = StableText()
        s.volatile("Okay so the KV")
        #expect(s.firm.isEmpty)                       // 只见一次：全是尾巴
        s.volatile("Okay so the KV Cache hit")
        #expect(s.firm == "Okay so the KV" && s.tail == " Cache hit")
        s.volatile("Okay so the KV Cache hit rate")
        #expect(s.firm == "Okay so the KV Cache hit")
        #expect(s.stableText == "Okay so the KV Cache hit")
    }

    @Test func neverShrinksOnTailRetraction() {
        var s = StableText()
        s.volatile("went up after we")
        #expect(s.volatile("went up after w") == false)
        #expect(s.shown == "went up after we")
        // 真正改字（不是前缀）会更新，且 firm 缩回公共前缀
        #expect(s.volatile("went up after me") == true)
        #expect(s.shown == "went up after me")
    }

    @Test func commitAllCarriesOverOnLanguageSwitch() {
        var s = StableText()
        s.final("你好，")
        s.volatile("今天")
        s.commitAll()
        #expect(s.committed == "你好，今天" && s.shown.isEmpty)
    }
}

@Suite struct LexiconTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func doc(_ t: String, daysAgo: Double = 1) -> Lexicon.Doc { .init(text: t, date: now.addingTimeInterval(-daysAgo * 86_400)) }

    @Test func latinRunsInChineseTextBecomeTerms() {
        let docs = [doc("今天讨论 KV Cache 命中率"), doc("KV Cache 提升了 37%"), doc("让 Agent 跑一下"), doc("Agent 完成了")]
        let t = Lexicon.terms(from: docs, now: now)
        #expect(t.contains("KV Cache") && t.contains("Agent"))
    }

    @Test func englishProseOnlyKeepsTechnicalLooking() {
        let docs = [doc("The meeting went well and we talked about iPhone 13 and AutoDL pricing"),
                    doc("Another meeting about iPhone 13 and AutoDL")]
        let t = Lexicon.terms(from: docs, now: now)
        #expect(t.contains("AutoDL") && !t.contains(where: { $0.lowercased() == "meeting" }))
    }

    @Test func singleMentionOldDocIsBelowThreshold() {
        #expect(Lexicon.terms(from: [doc("看看 Zephyr", daysAgo: 400)], now: now).isEmpty)
    }

    @Test func pinnedFirstAndLimitHonoured() {
        let docs = (0..<30).map { doc("测试 Term\($0) 和 Term\($0)x", daysAgo: 1) } + (0..<30).map { doc("再测 Term\($0)", daysAgo: 1) }
        let t = Lexicon.terms(from: docs, pinned: ["Pinned One"], limit: 10, now: now)
        #expect(t.first == "Pinned One" && t.count == 10)
    }
}

@Suite struct FuzzyFixTests {
    private let vocab = ["KV Cache", "Agent", "AutoDL"]

    @Test func kvCashBecomesKVCache() {
        let r = FuzzyFix.apply("今天看 KVcash 命中率", vocabulary: vocab)
        #expect(r.text == "今天看 KV Cache 命中率")
        #expect(r.fixes == [.init(from: "KVcash", to: "KV Cache")])
    }

    @Test func egentBecomesAgent() {
        let r = FuzzyFix.apply("让 egent 去跑一下", vocabulary: vocab)
        #expect(r.text == "让 Agent 去跑一下")
    }

    @Test func spacedAndCaseVariantsAreNormalisedForTechnicalTerms() {
        #expect(FuzzyFix.apply("看 kv cache 的命中", vocabulary: vocab).text == "看 KV Cache 的命中")
        #expect(FuzzyFix.apply("用 autodl 跑", vocabulary: vocab).text == "用 AutoDL 跑")
    }

    @Test func plainWordsAreNotCapitalised() {
        // "agent" 本身是词典词，且术语不是技术写法 -> 不动
        #expect(FuzzyFix.apply("my agent is here", vocabulary: ["Agent"]).fixes.isEmpty)
    }

    @Test func dictionaryWordsAreKept() {
        let r = FuzzyFix.apply("the cash is here 现金", vocabulary: vocab, isDictionaryWord: { $0 == "cash" || $0 == "the" || $0 == "is" || $0 == "here" })
        #expect(r.fixes.isEmpty)
    }

    @Test func lowConfidenceOverridesDictionary() {
        let r = FuzzyFix.apply("看 KVcash 吧", vocabulary: vocab, isDictionaryWord: { _ in true }, lowConfidence: { _ in true })
        #expect(r.text == "看 KV Cache 吧")
    }

    @Test func farStringsAreUntouched() {
        #expect(FuzzyFix.apply("看 banana 吧", vocabulary: vocab).fixes.isEmpty)
        #expect(FuzzyFix.apply("看看", vocabulary: vocab).fixes.isEmpty)
    }
}

@Suite struct SmartFixPolicyTests {
    @Test func validatesFromToAndPlaceholders() {
        let text = "我们用 cube cache 做了 egent 的缓存"
        let json = #"{"fixes":[{"from":"cube cache","to":"KV Cache"},{"from":"nowhere","to":"x"},{"from":"egent","to":"⟦ID_1⟧"},{"from":"egent","to":"Agent"}]}"#
        let ok = SmartFixPolicy.validate(json, in: text)
        #expect(ok == [.init(from: "cube cache", to: "KV Cache"), .init(from: "egent", to: "Agent")])
        #expect(SmartFixPolicy.apply(ok, to: text) == "我们用 KV Cache 做了 Agent 的缓存")
    }

    @Test func rejectsRunawayReplacementsAndGarbage() {
        #expect(SmartFixPolicy.validate(#"{"fixes":[{"from":"ab","to":"a very long replacement sentence"}]}"#, in: "ab").isEmpty)
        #expect(SmartFixPolicy.validate("not json", in: "ab").isEmpty)
    }

    @Test func gating() {
        let long = String(repeating: "x", count: 40)
        #expect(SmartFixPolicy.shouldRun(enabled: true, online: true, lowPower: false, text: long, suspectCount: 1, hasUserEdit: false))
        #expect(!SmartFixPolicy.shouldRun(enabled: false, online: true, lowPower: false, text: long, suspectCount: 1, hasUserEdit: false))
        #expect(!SmartFixPolicy.shouldRun(enabled: true, online: false, lowPower: false, text: long, suspectCount: 1, hasUserEdit: false))
        #expect(!SmartFixPolicy.shouldRun(enabled: true, online: true, lowPower: true, text: long, suspectCount: 1, hasUserEdit: false))
        #expect(!SmartFixPolicy.shouldRun(enabled: true, online: true, lowPower: false, text: "short", suspectCount: 1, hasUserEdit: false))
        #expect(!SmartFixPolicy.shouldRun(enabled: true, online: true, lowPower: false, text: long, suspectCount: 0, hasUserEdit: false))
        #expect(!SmartFixPolicy.shouldRun(enabled: true, online: true, lowPower: false, text: long, suspectCount: 1, hasUserEdit: true))
    }

    @Test func suspectsSkipKnownAndDictionary() {
        let text = "talk about cache and Zorblax and KV Cache"
        let s = SmartFixPolicy.suspects(in: text, vocabulary: ["Cache"], isDictionaryWord: { ["talk", "about", "and"].contains($0) })
        #expect(s.map { String(text[$0]) } == ["Zorblax"])
    }
}

@Suite struct IntentRulesTests {
    private let cmd: (String) -> Bool = { $0.lowercased().hasPrefix("send ") || $0.hasPrefix("发") }

    @Test func questionMarksAndWords() {
        #expect(IntentRules.predict("anything?", hasAgent: false, looksLikeCommand: cmd) == .ask)
        #expect(IntentRules.predict("what did I decide", hasAgent: false, looksLikeCommand: cmd) == .ask)
        #expect(IntentRules.predict("上周有什么安排", hasAgent: false, looksLikeCommand: cmd) == .ask)
        #expect(IntentRules.predict("明天开会吗", hasAgent: false, looksLikeCommand: cmd) == .ask)
        #expect(IntentRules.predict("你好？", hasAgent: false, looksLikeCommand: cmd) == .ask)
    }

    @Test func commandsNeedAnAgent() {
        #expect(IntentRules.predict("send Mia the quote", hasAgent: true, looksLikeCommand: cmd) == .handOver)
        #expect(IntentRules.predict("send Mia the quote", hasAgent: false, looksLikeCommand: cmd) == .keep)
    }

    @Test func plainTextKeeps() {
        #expect(IntentRules.predict("Pricing page looks good", hasAgent: true, looksLikeCommand: cmd) == .keep)
        #expect(IntentRules.predict("   ", hasAgent: true, looksLikeCommand: cmd) == .keep)
        // 词边界：isn't 不是疑问词 "is"；"dog" 里没有 "do"
        #expect(IntentRules.predict("dog park tomorrow", hasAgent: false, looksLikeCommand: cmd) == .keep)
    }
}

@Suite struct TapPipelineTests {
    private func sine(frames: Int, rate: Double) -> AVAudioPCMBuffer {
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
        b.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames { b.floatChannelData![0][i] = 0.3 * sinf(Float(i) * 2 * .pi * 440 / Float(rate)) }
        return b
    }

    @Test func convertsAndFeedsAllThreeExits() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tp-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let inFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
        let aFmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false)!
        let p = try TapPipeline(input: inFmt, fileURL: url, analyzerFormat: aFmt)
        let fed = NSLock(); nonisolated(unsafe) var fedFrames = 0; nonisolated(unsafe) var levels: [Float] = []
        p.setSink { b in fed.withLock { fedFrames += Int(b.pcm.frameLength) } }
        p.onLevel = { l in fed.withLock { levels.append(l) } }
        for _ in 0..<12 { p.handle(sine(frames: 4096, rate: 48_000)) }
        let dur = p.close()
        // 12 × 4096 / 48000 ≈ 1.024 s（转换器有少量启动延迟，容忍 ±5%）
        #expect(abs(dur - 1.024) < 0.06)
        #expect(fed.withLock { fedFrames } > 14_000 && fed.withLock { fedFrames } < 17_000)
        #expect(fed.withLock { levels.count } == 12 && fed.withLock { levels.allSatisfy { $0 > 0.2 } })
        let f = try AVAudioFile(forReading: url)
        #expect(f.length > 14_000)
        #expect(p.writeErrors == 0)
    }

    @Test func lateAnalyzerReplaysBacklogInOrder() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tp-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let inFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
        let aFmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false)!
        let p = try TapPipeline(input: inFmt, fileURL: url, analyzerFormat: nil, wantsAnalyzer: true)
        for _ in 0..<5 { p.handle(sine(frames: 4096, rate: 48_000)) }          // 分析器还没来
        let lock = NSLock(); nonisolated(unsafe) var frames = 0
        let overflowed = p.attachAnalyzer(format: aFmt) { b in lock.withLock { frames += Int(b.pcm.frameLength) } }
        let afterAttach = lock.withLock { frames }
        #expect(!overflowed && afterAttach > 5 * 1300)                         // 5 × 1365 ≈ 6.8k 帧被补喂
        p.handle(sine(frames: 4096, rate: 48_000))
        #expect(lock.withLock { frames } > afterAttach)                        // 之后实时跟上
        p.close()
    }

    @Test func rebuildSurvivesInputFormatChange() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tp-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let p = try TapPipeline(input: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!, fileURL: url, analyzerFormat: nil)
        p.handle(sine(frames: 4096, rate: 48_000))
        p.rebuild(input: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!)
        p.handle(sine(frames: 4096, rate: 16_000))
        #expect(p.close() > 0.3)
    }
}
