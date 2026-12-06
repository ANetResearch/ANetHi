import Foundation

/// When "say one thing" is over (round 7, docs/design/ux-v4/36-round7.md, voice): a tapped Home mic recording and an "Ask Hi"
/// capture (Action Button, Control, Siri) end by themselves once the person has finished. Pure value, time injected by the caller,
/// unit-tested. Replaces round 5's `SpeechEndpointer` (silence only, 1 to 2 s).
///
/// Three signals, fed at about 10 Hz:
/// - **Voice activity.** The mic level against a noise floor that falls at once and rises slowly, only on samples that are not
///   speech (a fan is not talking; talking never raises it).
/// - **The live transcript.** New words count as speech (a quiet speaker who never crosses the level threshold). The recognizer
///   writes words a little after they were said, so a word counts as speech `recognizerLag` before it arrived. A revision that adds
///   nothing (punctuation, a corrected word) is not speech but makes the transcript unstable.
/// - **The intent model on the partial transcript.** Once the transcript has not changed for `stableFor`, the caller is asked to
///   classify it (`textToClassify`) and answers with a `Verdict` (`setVerdict`). A verdict only counts for the very text it was
///   made for; any new word throws it away.
///
/// Silence needed before "heard" (after the last speech):
/// | the words so far | silence |
/// |---|---|
/// | a complete, confident request ("30秒后提醒我", "帮我调研一下康冠科技，形成一份报告") | `completeSilence` 0.7 s |
/// | no verdict yet, or the model is unsure | `uncertainSilence` 1.5 s |
/// | clearly unfinished: ends on "and", "然后", "的", a comma (`UtteranceShape`), or the model says so | `unfinishedSilence` 2.0 s |
/// | talking for more than `longTalk` (20 s): all of the above plus | `longTalkExtra` 1.0 s |
/// The transcript must also have been still for `stableFor`. Continuous speech never ends: every loud sample and every new word
/// restarts the wait.
///
/// After "heard" the microphone keeps running for `resumeWindow`: talking again inside it (new words, or `resumeSpeech` of loud
/// level) is `.resume` and the same recording simply continues; otherwise `.commit` (stop, save, route). A tap on the mic inside the
/// window is the caller's `resumeByTap`. Nothing said within `noSpeechTimeout` of the start: `.endNoSpeech` (keep nothing).
/// `keepListening()` ("Keep listening" under the live words) turns all of this off for the rest of the recording.
public struct UtteranceEndpointer: Sendable {
    public struct Config: Equatable, Sendable {
        public var noSpeechTimeout: TimeInterval = 5
        public var completeSilence: TimeInterval = 0.7
        public var uncertainSilence: TimeInterval = 1.5
        public var unfinishedSilence: TimeInterval = 2.0
        public var longTalk: TimeInterval = 20
        public var longTalkExtra: TimeInterval = 1.0
        /// The partial transcript has not changed for this long: classify it, and it may end.
        public var stableFor: TimeInterval = 0.3
        /// Words arrive about this much after they were said.
        public var recognizerLag: TimeInterval = 0.4
        public var resumeWindow: TimeInterval = 1.2
        /// Loud for this long inside the resume window = talking again (one click or cough is not).
        public var resumeSpeech: TimeInterval = 0.2
        /// Level (0...1, `TapPipeline.level`) that is speech even in a silent room (about -38 dBFS).
        public var speechLevel: Float = 0.12
        /// Speech must also be this many times the noise floor.
        public var overFloor: Float = 3
        public init() {}
    }

    public enum Verdict: String, Equatable, Sendable {
        /// A whole, confident request: end after a short pause.
        case complete
        /// The model is not sure what this is (or what it is is not complete yet, e.g. a reminder without a time).
        case uncertain
        /// Clearly more to come.
        case unfinished
    }

    public enum Phase: Equatable, Sendable {
        case listening
        /// The person seems done: the recording look is gone, the mic still runs until `resumeWindow` is over.
        case heard(at: TimeInterval)
        /// Committed or ended for good: feeding does nothing more.
        case over
    }

    public enum Decision: Equatable, Sendable {
        case keepListening
        /// Nothing was said: stop and keep nothing.
        case endNoSpeech
        /// Leave the recording look (light haptic); keep the mic running for the resume window.
        case heard(Verdict?)
        /// Spoke again inside the window: the same recording continues.
        case resume
        /// The window is over: stop, save, route.
        case commit
    }

    public let config: Config
    public let startedAt: TimeInterval
    public private(set) var phase: Phase = .listening
    /// Off after "Keep listening": the recording only ends when the person ends it.
    public private(set) var autoEnd = true
    public private(set) var firstSpeechAt: TimeInterval?
    /// The last moment that was speech (loud, or a word minus the recognizer's lag).
    public private(set) var lastSpeechAt: TimeInterval?
    public private(set) var floor: Float?
    /// The model's last verdict and the words (`UtteranceShape.key`) it was made for.
    public private(set) var verdict: (text: String, verdict: Verdict)?
    private var text = ""
    private var key = ""
    private var lastChangeAt: TimeInterval
    private var requested: String?
    private var loudSince: TimeInterval?
    private var heardKey = ""
    /// After a tap to continue: the person wants to say more, so nothing ends early until new words arrive.
    private var expectMore = false

    public init(startedAt: TimeInterval, config: Config = Config()) {
        self.startedAt = startedAt
        self.config = config
        lastChangeAt = startedAt
    }

    public var heardSpeech: Bool { firstSpeechAt != nil }
    public var isHeard: Bool { if case .heard = phase { true } else { false } }

    /// What the words so far say about being finished: the lexical shape first, then the model's verdict on exactly this text.
    public var currentVerdict: Verdict? {
        if expectMore || UtteranceShape.looksUnfinished(text) { return .unfinished }
        guard let v = verdict, v.text == key else { return nil }
        return v.verdict
    }

    /// Silence needed now to call it heard.
    public var silenceNeeded: TimeInterval {
        var s: TimeInterval
        switch currentVerdict {
        case .complete: s = config.completeSilence
        case .unfinished: s = config.unfinishedSilence
        case .uncertain, nil: s = config.uncertainSilence
        }
        if let a = firstSpeechAt, let b = lastSpeechAt, b - a > config.longTalk { s += config.longTalkExtra }
        return s
    }

    /// Feed one sample: the time, the mic level, the live transcript so far (committed + volatile).
    public mutating func feed(at t: TimeInterval, level: Float, transcript: String) -> Decision {
        if phase == .over { return .keepListening }
        let loud = isSpeech(level)
        let newKey = UtteranceShape.key(transcript)
        let grew = newKey.count > key.count
        if newKey != key {
            lastChangeAt = t
            if grew { expectMore = false }
        }
        text = transcript
        key = newKey
        loudSince = loud ? (loudSince ?? t) : nil
        if loud { mark(t) }
        if grew { mark(max(t - config.recognizerLag, lastSpeechAt ?? startedAt)) }

        if case .heard(let at) = phase {
            if newKey.count > heardKey.count || (loudSince.map { t - $0 >= config.resumeSpeech - 0.000_1 } ?? false) {
                phase = .listening
                return .resume
            }
            if t - at >= config.resumeWindow - 0.000_1 { phase = .over; return .commit }
            return .keepListening
        }
        guard autoEnd else { return .keepListening }
        guard let last = lastSpeechAt else {
            if t - startedAt >= config.noSpeechTimeout - 0.000_1 { phase = .over; return .endNoSpeech }
            return .keepListening
        }
        guard !loud, t - last >= silenceNeeded - 0.000_1, t - lastChangeAt >= config.stableFor - 0.000_1 else { return .keepListening }
        phase = .heard(at: t)
        heardKey = key
        return .heard(currentVerdict)
    }

    /// The transcript to classify now (the partial has been still for `stableFor` and was not classified yet), once per text.
    public mutating func textToClassify(at t: TimeInterval) -> String? {
        guard phase == .listening, autoEnd, !key.isEmpty, t - lastChangeAt >= config.stableFor - 0.000_1, requested != key, verdict?.text != key else { return nil }
        requested = key
        return text
    }

    /// The model's answer for `text` (ignored if the words have moved on since).
    public mutating func setVerdict(_ v: Verdict, for text: String) {
        verdict = (UtteranceShape.key(text), v)
    }

    /// "Keep listening": never ends by itself from now on.
    public mutating func keepListening() {
        autoEnd = false
        if isHeard { phase = .listening }
    }

    /// A tap on the mic inside the resume window: continue, and give the person time to say the rest.
    public mutating func resumeByTap(at t: TimeInterval) {
        guard isHeard else { return }
        phase = .listening
        expectMore = true
        mark(t)
    }

    private mutating func mark(_ t: TimeInterval) {
        if firstSpeechAt == nil { firstSpeechAt = t }
        lastSpeechAt = max(lastSpeechAt ?? t, t)
    }

    private mutating func isSpeech(_ level: Float) -> Bool {
        let f = floor ?? config.speechLevel / config.overFloor
        let loud = level >= max(config.speechLevel, f * config.overFloor)
        // The floor falls at once and rises slowly, and only on samples that are not speech (talking never raises it).
        floor = level < f ? level : (loud ? f : f + (level - f) * 0.05)
        return loud
    }
}

/// What the words look like at their end (pure, no model): a trailing conjunction, preposition, filler or comma means more is
/// coming. Deliberately short lists: a false "unfinished" only waits 2 s; a false "finished" is fixed by talking on.
public enum UtteranceShape {
    /// Letters and digits only, lowercased: punctuation and spaces that the recognizer adds or moves are not new words.
    public static func key(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })).lowercased()
    }

    static let enTail: Set<String> = [
        "and", "or", "but", "so", "because", "then", "to", "the", "a", "an", "of", "for", "with", "about", "that", "at", "in", "on",
        "from", "my", "your", "his", "her", "their", "our", "um", "uh", "er", "like", "if", "when", "which", "also", "plus", "is", "are",
    ]
    static let zhTail = [
        "然后", "还有", "以及", "并且", "而且", "因为", "所以", "但是", "不过", "就是", "那个", "这个", "比如", "或者", "还是", "如果",
        "帮我", "我想", "我要", "提醒我在", "和", "跟", "与", "的", "把", "给", "在", "呃", "嗯", "就",
    ]
    /// Whole on their own although they end like the list above ("好的" is a reply, "现在" a time).
    static let zhComplete = ["好的", "是的", "对的", "行的", "真的", "现在"]
    static let trailingPunct: Set<Character> = [",", "，", "、", ":", "：", ";", "；", "-", "—", "…"]

    public static func looksUnfinished(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = s.last else { return false }
        if trailingPunct.contains(last) { return true }
        if s.hasSuffix("...") { return true }
        let core = s.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
        if let word = core.split(whereSeparator: { $0 == " " }).last, word.unicodeScalars.allSatisfy({ $0.isASCII }) {
            return enTail.contains(word.lowercased())
        }
        if zhComplete.contains(where: { core.hasSuffix($0) }) { return false }
        return zhTail.contains { core.hasSuffix($0) }
    }
}
