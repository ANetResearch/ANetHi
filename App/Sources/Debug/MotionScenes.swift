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
/// `-HiMotionType 1`: after each focus, a first character arrives (the composer grows to two rows), then the draft is cleared.
enum MotionScenes {
    @MainActor static func register() {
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
