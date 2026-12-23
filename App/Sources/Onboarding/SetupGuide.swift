import Foundation
import Observation

/// The setup guide of the first launch (ia-spec 3.10): three steps, shown once.
///
/// 1. *Notifications*: "Requests and results arrive as notifications." [Allow notifications] [Not now]
/// 2. *Pair a computer*: "In ANet One, open ANet > Pair a device and scan the code." [Scan code] [Later]
/// 3. *Ready*: the three tabs in one line. [Start]
///
/// A step that is already settled is left out: notifications already decided (allowed or refused in the system), or a computer already
/// paired. The guide is shown once, at the first launch of a new installation (`doneKey`); finishing it marks it done. `SetupGuideView`
/// presents it over the root (`HiRootView`).
@MainActor @Observable
final class SetupGuide {
    static let shared = SetupGuide()

    enum Step: String, CaseIterable, Sendable {
        case notifications, pair, ready
    }

    /// The steps of this run, in order.
    private(set) var steps: [Step] = []
    /// The step on screen; nil when the guide is not shown.
    private(set) var step: Step?

    @ObservationIgnored private let defaults: UserDefaults
    static let doneKey = "setup.guide.v1.done"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var isShowing: Bool { step != nil }
    var isDone: Bool { defaults.bool(forKey: Self.doneKey) }

    /// The position of the step on screen, from 1, and the number of steps.
    var position: (index: Int, count: Int)? {
        guard let step, let i = steps.firstIndex(of: step) else { return nil }
        return (i + 1, steps.count)
    }

    /// The steps for a launch (pure). The Ready step is always last.
    static func steps(notificationsDecided: Bool, paired: Bool) -> [Step] {
        var out: [Step] = []
        if !notificationsDecided { out.append(.notifications) }
        if !paired { out.append(.pair) }
        out.append(.ready)
        return out
    }

    /// Starts the guide at launch, unless it was shown before or is suppressed (`suppressed(arguments:)`). `fresh`: a new installation
    /// (nothing in the vault yet). An installation that already holds memories is not a first launch: the guide is marked done without
    /// showing.
    func start(fresh: Bool, notificationsDecided: Bool, paired: Bool, suppressed: Bool) {
        guard !suppressed, !isDone, step == nil else { return }
        guard fresh else { finish(); return }
        steps = Self.steps(notificationsDecided: notificationsDecided, paired: paired)
        step = steps.first
    }

    /// Goes to the next step; after the last one the guide is done.
    func next() {
        guard let step, let i = steps.firstIndex(of: step) else { return }
        if i + 1 < steps.count { self.step = steps[i + 1] } else { finish() }
    }

    /// Forgets that the guide was shown (`-HiSetupGuide` in debug builds, for its UI test).
    func reset() {
        defaults.removeObject(forKey: Self.doneKey)
        step = nil
    }

    /// Ends the guide and remembers it, so it never shows again.
    func finish() {
        defaults.set(true, forKey: Self.doneKey)
        step = nil
    }

    /// Debug and test launches (`-HiFixture`, `-HiScene` and the other `-Hi…` arguments) never show the guide, so screenshots and UI
    /// tests see the app itself; `-HiSetupGuide` shows it anyway (and forgets that it was finished), `-HiSetupGuideKeep` lets it
    /// decide as on a real launch (shown unless finished). Release builds pass no such arguments.
    nonisolated static func suppressed(arguments: [String]) -> Bool {
        if arguments.contains("-HiSetupGuide") || arguments.contains("-HiSetupGuideKeep") { return false }
        return arguments.contains { $0.hasPrefix("-Hi") }
    }
}
