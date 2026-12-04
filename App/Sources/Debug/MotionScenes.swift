#if DEBUG
import Foundation
import HiCore
import SwiftUI

/// Round 5 motion evidence (docs/design/ux-v4/32-round5.md, motion a): scenes that focus and blur the composer on a timer, so a
/// simulator screen recording (`xcrun simctl io <sim> recordVideo`) captures the keyboard-synchronised move without a UI test driving it.
///
/// | scene | fixture | what |
/// |---|---|---|
/// | motion-focus | ask-3-sources | answer on the Stage; 3 cycles: 2 s rest, focus, 2.5 s, blur |
/// | motion-focus-greeting | typical-day | evening greeting (mark visible); same cycles |
///
/// | motion-send | ask-3-sources | 3 cycles: 2 s rest, focus, 1.2 s, a line typed, 1.5 s, sent as Keep (the keyboard goes down), 3 s |
///
/// `-HiMotionType 1`: after each focus, a first character arrives (the composer grows to two rows), then the draft is cleared.
/// `-HiMotionSendMode <mode>`: the mode `motion-send` sends with (default `note`; any mode that puts the keyboard away).
/// `-HiMotionNoHold 1`: the composer does not hold its shape after such a send (the behaviour before round 5 review, for "before").
enum MotionScenes {
    /// Posted with a mode id; `HomeComposer` sends the draft with that mode through its own `send`.
    static let send = Notification.Name("hi.debug.motion.send")

    @MainActor static func register() {
        DebugScenes.register(name: "motion-send") { s in
            V4HomeScenes.present(s)
            let rounds = Int(DebugScenes.arg("-HiMotionRounds") ?? "") ?? 3
            let mode = DebugScenes.arg("-HiMotionSendMode") ?? "note"
            for i in 0..<rounds {
                try? await Task.sleep(for: .milliseconds(2000))
                s.requestFocus()
                try? await Task.sleep(for: .milliseconds(1200))
                s.draft = LanguageStore.current == .zhHans ? "周五前把合同发给 Aria \(i + 1)" : "Send Aria the contract by Friday \(i + 1)"
                try? await Task.sleep(for: .milliseconds(1500))
                NotificationCenter.default.post(name: send, object: mode)
                try? await Task.sleep(for: .milliseconds(3000))
            }
        }
        DebugScenes.register(name: "motion-focus") { s in
            V4HomeScenes.present(s)
            await cycle(s)
        }
        DebugScenes.register(name: "motion-focus-greeting") { s in
            try? await Task.sleep(for: .milliseconds(250))
            s.stage.requestedOccupant = (.greeting(.home("hero.evening")), [])
            await cycle(s)
        }
    }

    @MainActor private static func cycle(_ s: NoteSession) async {
        let rounds = Int(DebugScenes.arg("-HiMotionRounds") ?? "") ?? 3
        for _ in 0..<rounds {
            try? await Task.sleep(for: .milliseconds(2000))
            s.requestFocus()
            if DebugScenes.arg("-HiMotionType") == "1" {
                try? await Task.sleep(for: .milliseconds(1200))
                s.draft = LanguageStore.current == .zhHans ? "周" : "W"
                try? await Task.sleep(for: .milliseconds(1500))
                s.draft = ""
            }
            try? await Task.sleep(for: .milliseconds(2500))
            s.dismissKeyboard()
        }
    }
}
#endif
