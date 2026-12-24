import CoreGraphics
import Observation

/// The heights of the bottom chrome of the screens that have a composer (ia-spec 3.1-3.3: a notice never covers the tab bar or the
/// composer). Home's root and each task screen report theirs; `V4Root` lifts the toast above the chrome of the screen on top.
@MainActor @Observable
final class BottomChrome {
    static let shared = BottomChrome()

    /// Home's composer.
    var home: CGFloat = 0
    /// The pill row and composer of each task screen, by the id its route names.
    private(set) var tasks: [String: CGFloat] = [:]

    func setTask(_ id: String, _ height: CGFloat) {
        if tasks[id] != height { tasks[id] = height }
    }

    func task(_ id: String) -> CGFloat { tasks[id] ?? 0 }
}
