import Foundation

/// When an "Ask Hi" capture (Action Button, Back Tap, Control, Siri) ends by itself: docs/design/intent/20-guided-dictation.md
/// section 2 and 4, first version (round 5). Pure value, time injected by the caller, unit-tested.
///
/// - No speech within `noSpeechTimeout` (4 s) of starting: end and keep nothing.
/// - After speech: end once it has been quiet for long enough. The silence needed grows with how long the person has been
///   talking (about 1 s after a short sentence, up to 2 s in a long recap), and anything new in the live transcript (including a
///   filler such as 嗯 / um) counts as speech, so it resets the wait.
/// - The second press (or Stop) always wins; that is the caller's business, not this type's.
///
/// Speech is "the level is clearly above the noise floor" or "the live transcript grew". The noise floor follows the quietest
/// recent level (falls at once, rises slowly), so a noisy room does not count as talking. Section 4's audio + text turn models
/// replace this when they land; the decision type stays the same.
public struct SpeechEndpointer: Equatable, Sendable {
    public struct Config: Equatable, Sendable {
        public var noSpeechTimeout: TimeInterval = 4
        public var minSilence: TimeInterval = 1.0
        public var maxSilence: TimeInterval = 2.0
        /// Extra silence needed per second of talking.
        public var silencePerTalkSecond: TimeInterval = 1.0 / 60
        /// Level (0...1, `TapPipeline.level`) that is speech even in a silent room (about -38 dBFS).
        public var speechLevel: Float = 0.12
        /// Speech must also be this many times the noise floor.
        public var overFloor: Float = 3
        public init() {}
    }

    public enum Decision: Equatable, Sendable {
        case keepListening
        /// Nothing was said: stop and keep nothing.
        case endNoSpeech
        /// The person finished: stop, save and route.
        case endOfSpeech
    }

    public let config: Config
    public let startedAt: TimeInterval
    public private(set) var firstSpeechAt: TimeInterval?
    public private(set) var lastSpeechAt: TimeInterval?
    public private(set) var floor: Float?
    private var transcriptLength = 0

    public init(startedAt: TimeInterval, config: Config = Config()) {
        self.startedAt = startedAt
        self.config = config
    }

    public var heardSpeech: Bool { firstSpeechAt != nil }

    /// Silence needed now to call the turn finished.
    public var silenceNeeded: TimeInterval {
        guard let a = firstSpeechAt, let b = lastSpeechAt else { return config.minSilence }
        return min(config.maxSilence, config.minSilence + (b - a) * config.silencePerTalkSecond)
    }

    /// Feed one sample (about 10 Hz): the time, the mic level and the length of the live transcript so far.
    public mutating func feed(at t: TimeInterval, level: Float, transcriptLength len: Int) -> Decision {
        let f = floor ?? config.speechLevel / config.overFloor
        let loud = level >= max(config.speechLevel, f * config.overFloor)
        // The floor falls at once and rises slowly, and only on samples that are not speech (talking never raises it).
        floor = level < f ? level : (loud ? f : f + (level - f) * 0.05)
        let grew = len > transcriptLength
        transcriptLength = max(transcriptLength, len)
        if loud || grew {
            if firstSpeechAt == nil { firstSpeechAt = t }
            lastSpeechAt = t
            return .keepListening
        }
        guard let last = lastSpeechAt else {
            return t - startedAt >= config.noSpeechTimeout ? .endNoSpeech : .keepListening
        }
        return t - last >= silenceNeeded ? .endOfSpeech : .keepListening
    }
}
