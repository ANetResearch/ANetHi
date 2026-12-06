import Foundation
import HiCore

/// Round 7 voice (docs/design/ux-v4/36-round7.md): what the intent model's reading of a partial transcript says about whether the
/// person is done (`UtteranceEndpointer.Verdict`). Run on each still partial while a tapped recording or an Ask Hi capture listens.
///
/// - Clearly unfinished by its shape ("…and", "…然后", a trailing comma): `.unfinished`.
/// - Below the mode's threshold (the policy had to guess): `.uncertain`.
/// - A note is never "complete" because of what it is: a memo is open-ended, so it gets the patient 1.5 s.
/// - A reminder is complete once it has a time ("30秒后提醒我"); "提醒我" alone waits for when.
/// - A task, a question: complete when they have an object ("帮我调研一下康冠科技"); a bare verb ("帮我查一下") waits.
/// - A reply ("可以") and an app command ("切换到中文") are complete as they are.
public enum SaidCompleteness {
    public static func verdict(text: String, resolved: ResolvedIntent, now: Date = Date()) -> UtteranceEndpointer.Verdict {
        if UtteranceShape.looksUnfinished(text) { return .unfinished }
        if resolved.isGuess { return .uncertain }
        let core = text.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
        if core.hasSuffix("一下") || core.hasSuffix("一下吧") { return .uncertain }
        let n = UtteranceShape.key(text).count
        switch resolved.mode {
        case .note: return .uncertain
        case .remind: return ReminderTime.parse(text, now: now) != nil ? .complete : .uncertain
        case .task: return n >= 6 ? .complete : .uncertain
        case .recall, .chat: return n >= 4 ? .complete : .uncertain
        case .reply, .app: return .complete
        }
    }
}
