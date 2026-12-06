import Foundation
import Testing
@testable import HiCore

/// Round 7 voice (docs/design/ux-v4/36-round7.md): when "say one thing" is over. Fixtures run at 10 Hz on injected time; the
/// "intent model" is a closure that answers at once (on the device it takes milliseconds, well inside the 0.3 s stability wait).
@Suite struct UtteranceEndpointerTests {
    typealias V = UtteranceEndpointer.Verdict

    /// A scripted person: `say` reveals the words over `seconds` at speaking level; `pause` is quiet. Records every decision that is
    /// not `keepListening`, with its time.
    struct Person {
        var e: UtteranceEndpointer
        var t: Double = 0
        var said = ""
        var level: Float = 0.5
        var quiet: Float = 0.02
        var classify: (String) -> V? = { _ in nil }
        var classified: [String] = []
        var events: [(UtteranceEndpointer.Decision, Double)] = []

        init(config: UtteranceEndpointer.Config = .init(), classify: @escaping (String) -> V? = { _ in nil }) {
            e = UtteranceEndpointer(startedAt: 0, config: config)
            self.classify = classify
        }

        mutating func tick(level l: Float) {
            let d = e.feed(at: t, level: l, transcript: said)
            if d != .keepListening { events.append((d, t)) }
            if let s = e.textToClassify(at: t) {
                classified.append(s)
                if let v = classify(s) { e.setVerdict(v, for: s) }
            }
            t += 0.1
        }

        /// Speaks `words` (split into units: words for English, characters for Chinese) evenly over `seconds`, after what was said.
        mutating func say(_ words: String, over seconds: Double, level l: Float? = nil) {
            let english = words.contains(" ")
            let units: [String] = english ? words.split(separator: " ").map(String.init) : words.map(String.init)
            let base = said.isEmpty ? "" : said + (english ? " " : "")
            let steps = max(1, Int((seconds / 0.1).rounded()))
            for i in 0..<steps {
                let upto = Int((Double(i + 1) / Double(steps) * Double(units.count)).rounded(.up))
                said = base + units.prefix(upto).joined(separator: english ? " " : "")
                tick(level: l ?? level)
            }
        }

        mutating func pause(_ seconds: Double, level l: Float? = nil) {
            for _ in 0..<Int((seconds / 0.1).rounded()) { tick(level: l ?? quiet) }
        }

        var first: (UtteranceEndpointer.Decision, Double)? { events.first }
        func time(of d: UtteranceEndpointer.Decision) -> Double? { events.first { $0.0 == d }?.1 }
        func when(_ match: (UtteranceEndpointer.Decision) -> Bool) -> Double? { events.first { match($0.0) }?.1 }
    }

    static func heard(_ d: UtteranceEndpointer.Decision) -> Bool { if case .heard = d { true } else { false } }

    /// A stand-in for the intent model: these two requests are complete and confident; anything else is unsure.
    static let model: @Sendable (String) -> V? = { s in
        let k = UtteranceShape.key(s)
        if k == UtteranceShape.key("30秒后提醒我") || k == UtteranceShape.key("帮我调研一下康冠科技，形成一份报告") { return .complete }
        if k == UtteranceShape.key("remind me in 30 seconds") { return .complete }
        return .uncertain
    }

    // MARK: fixtures

    /// Complete command: "30秒后提醒我", then quiet. Heard about 0.7 s after the last word, then the 1.2 s window, then commit.
    @Test func completeCommandEndsAfterAShortPause() {
        var p = Person(classify: Self.model)
        p.pause(0.3)
        p.say("30秒后提醒我", over: 1.2)
        let lastWord = p.t - 0.1
        p.pause(4)
        let heard = try! #require(p.when(Self.heard))
        #expect(p.events.first?.0 == .heard(.complete))
        #expect(heard - lastWord >= 0.69 && heard - lastWord <= 0.85, "heard \(heard - lastWord) s after the last word")
        let commit = try! #require(p.time(of: .commit))
        #expect(abs(commit - heard - 1.2) < 0.051)
        #expect(p.classified.last == "30秒后提醒我")
    }

    @Test func researchRequestIsCompleteToo() {
        var p = Person(classify: Self.model)
        p.say("帮我调研一下康冠科技，", over: 1.6)
        p.say("形成一份报告", over: 1.0)
        let lastWord = p.t - 0.1
        p.pause(3)
        let heard = try! #require(p.when(Self.heard))
        #expect(heard - lastWord < 0.86)
    }

    /// The pause after the comma in the same request is "unfinished" (2 s): a 1.2 s breath there does not end it.
    @Test func pauseAfterACommaDoesNotEnd() {
        var p = Person(classify: Self.model)
        p.say("帮我调研一下康冠科技，", over: 1.6)
        p.pause(1.6)
        #expect(p.events.isEmpty, "\(p.events)")
        p.say("形成一份报告", over: 1.0)
        p.pause(3)
        #expect(p.when(Self.heard) != nil)
    }

    /// Unfinished sentence: ends on "and" / "然后": waits 2 s, not 0.7.
    @Test func unfinishedSentenceWaitsLonger() {
        for words in ["remind me to call mom and", "明天开会然后"] {
            var p = Person(classify: { _ in .complete })        // even a confident model does not end it early
            p.say(words, over: 1.5)
            let lastWord = p.t - 0.1
            p.pause(1.8)
            #expect(p.events.isEmpty, "\(words): \(p.events)")
            p.pause(2)
            let heard = try! #require(p.when(Self.heard))
            #expect(heard - lastWord >= 1.99 && heard - lastWord < 2.2, "\(words): \(heard - lastWord)")
            #expect(p.events.first?.0 == .heard(.unfinished))
        }
    }

    /// Unsure (no verdict, or the model is not confident): 1.5 s.
    @Test func uncertainWaitsOneAndAHalfSeconds() {
        var p = Person(classify: Self.model)
        p.say("I think the thing with the budget", over: 2)
        let lastWord = p.t - 0.1
        p.pause(3)
        let heard = try! #require(p.when(Self.heard))
        #expect(heard - lastWord >= 1.49 && heard - lastWord < 1.7)
        #expect(p.events.first?.0 == .heard(.uncertain))
    }

    /// Long dictation (a memo: the model calls it a note, which is never "complete"): 40 s of talking with 1.2 s breaths between
    /// sentences never ends; past 20 s of talking the silence needed widens from 1.5 to 2.5 s.
    @Test func longDictationIsNeverCutAndWidens() {
        var p = Person(classify: { _ in .uncertain })
        for i in 0..<10 {
            p.say("sentence number \(i) goes on for a while", over: 3)
            p.pause(1.2)
        }
        #expect(p.events.isEmpty, "\(p.events)")
        #expect(abs(p.e.silenceNeeded - 2.5) < 0.001)
        p.pause(1.0)                                            // 2.2 s in total: still listening
        #expect(p.events.isEmpty)
        p.pause(0.5)
        #expect(p.when(Self.heard) != nil)
    }

    /// Continuous speech never ends, however long, with or without a verdict.
    @Test func continuousSpeechNeverEnds() {
        var p = Person(classify: { _ in .complete })
        p.say(String(repeating: "word ", count: 400), over: 120)
        #expect(p.events.isEmpty)
        // A quiet speaker (never loud): new words alone keep it going.
        var q = Person(classify: { _ in .complete })
        q.say(String(repeating: "安静的说话 ", count: 60).replacingOccurrences(of: " ", with: ""), over: 30, level: 0.05)
        #expect(q.events.isEmpty, "\(q.events)")
    }

    /// Pause mid-thought: "remind me to" ... (1.6 s) ... "call mom at six". The verdict for the first part is thrown away by the
    /// new words; it ends once, after the whole thought.
    @Test func pauseMidThoughtThenFinish() {
        var p = Person(classify: { s in UtteranceShape.key(s).contains("six") ? .complete : .uncertain })
        p.say("remind me to", over: 1)
        p.pause(1.6)
        #expect(p.events.isEmpty)
        p.say("call mom at six", over: 1.2)
        let lastWord = p.t - 0.1
        p.pause(3)
        #expect(p.events.map(\.0).filter(Self.heard).count == 1)
        let heard = try! #require(p.when(Self.heard))
        #expect(heard - lastWord < 0.86)
    }

    // MARK: the resume window

    /// Too early: heard, then the person goes on inside 1.2 s: `.resume`, same recording, and it ends again after the rest.
    @Test func talkingAgainInsideTheWindowResumes() {
        var p = Person(classify: { _ in .complete })
        p.say("remind me in 30 seconds", over: 1.2)
        p.pause(0.9)                                           // heard at ~0.7 s
        #expect(p.when(Self.heard) != nil)
        p.say("to drink water", over: 1)
        #expect(p.time(of: .resume) != nil)
        #expect(p.time(of: .commit) == nil)
        p.pause(3)
        #expect(p.events.map(\.0).filter(Self.heard).count == 2)
        #expect(p.time(of: .commit) != nil)
    }

    /// A single click or cough in the window does not resume; recognizer punctuation does not either.
    @Test func aClickOrPunctuationDoesNotResume() {
        var p = Person(classify: { _ in .complete })
        p.say("remind me in 30 seconds", over: 1.2)
        p.pause(0.8)
        #expect(p.when(Self.heard) != nil)
        p.tick(level: 0.8)                                     // one loud sample
        p.said += "."                                          // the recognizer adds a full stop
        p.pause(1.5)
        #expect(p.time(of: .resume) == nil)
        #expect(p.time(of: .commit) != nil)
    }

    /// A tap on the mic in the window continues, and gives time: nothing ends early until new words arrive.
    @Test func tapInsideTheWindowContinuesWithTime() {
        var p = Person(classify: { _ in .complete })
        p.say("remind me in 30 seconds", over: 1.2)
        p.pause(0.8)
        #expect(p.e.isHeard)
        p.e.resumeByTap(at: p.t)
        #expect(p.e.phase == .listening)
        p.pause(1.9)
        #expect(p.events.map(\.0).filter(Self.heard).count == 1, "the tap gave the person more time: \(p.events)")
        p.say("to drink water", over: 1)
        p.pause(1.0)
        #expect(p.events.map(\.0).filter(Self.heard).count == 2)
    }

    // MARK: keep listening, no speech, noise

    @Test func keepListeningNeverEnds() {
        var p = Person(classify: { _ in .complete })
        p.say("30秒后提醒我", over: 1)
        p.e.keepListening()
        p.pause(30)
        #expect(p.events.isEmpty)
        // Nothing said at all: no "nothing said" ending either.
        var q = Person()
        q.e.keepListening()
        q.pause(20)
        #expect(q.events.isEmpty)
    }

    @Test func silenceFromTheStartKeepsNothing() {
        var p = Person()
        p.pause(10)
        #expect(p.first?.0 == .endNoSpeech)
        #expect(abs((p.first?.1 ?? 0) - 5) < 0.11)
        #expect(!p.e.heardSpeech)
    }

    @Test func noisyRoomIsNotSpeech() {
        var p = Person()
        // Steady fan noise at 0.11 (just under the absolute threshold): the floor rises to it, so 0.2 is not speech either.
        p.pause(2, level: 0.11)
        p.pause(4, level: 0.2)
        #expect(p.first?.0 == .endNoSpeech)
        // Real speech over the noise still counts.
        var q = Person()
        q.pause(2, level: 0.11)
        q.tick(level: 0.6)
        #expect(q.e.heardSpeech)
    }

    /// The verdict only counts for the words it was made for, and each still partial is classified once.
    @Test func verdictIsForThoseWordsOnly() {
        var e = UtteranceEndpointer(startedAt: 0)
        _ = e.feed(at: 0, level: 0.5, transcript: "remind me")
        #expect(e.textToClassify(at: 0.1) == nil)               // not still yet
        _ = e.feed(at: 0.35, level: 0.02, transcript: "remind me")
        #expect(e.textToClassify(at: 0.35) == "remind me")
        #expect(e.textToClassify(at: 0.4) == nil)               // once
        e.setVerdict(.complete, for: "remind me")
        #expect(e.currentVerdict == .complete)
        _ = e.feed(at: 0.5, level: 0.02, transcript: "Remind me.")   // punctuation only: same words
        #expect(e.currentVerdict == .complete)
        _ = e.feed(at: 0.6, level: 0.5, transcript: "Remind me to")
        #expect(e.currentVerdict == .unfinished)                // and the shape says so
        _ = e.feed(at: 0.7, level: 0.5, transcript: "Remind me to call")
        #expect(e.currentVerdict == nil)
    }

    @Test func shapeOfAnUnfinishedEnd() {
        for s in ["call mom and", "remind me to", "I want the", "明天然后", "帮我", "我想", "买牛奶，", "the plan:", "um"] {
            #expect(UtteranceShape.looksUnfinished(s), "\(s)")
        }
        for s in ["30秒后提醒我", "帮我调研一下康冠科技，形成一份报告", "好的", "是的", "remind me in 30 seconds", "call mom at six.", "停车在B2-35", ""] {
            #expect(!UtteranceShape.looksUnfinished(s), "\(s)")
        }
        #expect(UtteranceShape.key("Remind me, in 30 s.") == "remindmein30s")
    }
}
