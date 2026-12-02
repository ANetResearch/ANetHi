import AppIntents
import HiCore
import HiDesign
import SwiftUI

/// `Check ANet mailbox`: one bounded mailbox drain (spec 4.1, Doc13 s2.7). For Shortcuts automations ("when charging"), the
/// Action button and Siri. Runs in the app process, never opens the app (`.background`), and lives in the main target because
/// it touches the node (spec D1: no SQLite in the shared container). Does nothing and says so when the harness is off or the
/// phone is unpaired. About 30 s [unverified]; the drain stops itself 3 s early.
struct DrainMailboxIntent: AppIntent {
    static let title: LocalizedStringResource = "Check ANet mailbox"
    static let description = IntentDescription("Checks your ANet mailbox once and lets any waiting work run.")
    static var supportedModes: IntentModes { .background }
    static let isDiscoverable = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text: String
        switch await HarnessHost.shared.drainForIntent() {
        case .off: text = V4.node("bg.intent.off")
        case .unpaired: text = V4.node("bg.intent.unpaired")
        case .checked: text = V4.node("bg.intent.ok")
        }
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}
