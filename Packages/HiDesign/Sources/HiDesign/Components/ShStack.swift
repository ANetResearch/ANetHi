import SwiftUI
import UIKit

// Push navigation of ANet Hi (ia-spec 3.1). The one place that wraps the system navigation stack: the system bar is hidden, every
// pushed screen draws its own visible Back (`ShBackButton`), and the interactive left-edge swipe is kept.
//
//   ShStack(path: $menu.homePath) { HomeRoot() } destination: { route in Screen(route) }

/// A push stack bound to a path, root first. The system navigation bar is hidden on the root and on every pushed screen.
public struct ShStack<Data: Hashable, Root: View, Destination: View>: View {
    @Binding private var path: [Data]
    private let root: Root
    private let destination: (Data) -> Destination

    public init(path: Binding<[Data]>, @ViewBuilder root: () -> Root, @ViewBuilder destination: @escaping (Data) -> Destination) {
        self._path = path
        self.root = root()
        self.destination = destination
    }

    public var body: some View {
        NavigationStack(path: $path) {
            root
                .toolbar(.hidden, for: .navigationBar)
                .background { ShStackSwipeBack().frame(width: 0, height: 0).accessibilityHidden(true) }
                .navigationDestination(for: Data.self) { d in
                    destination(d)
                        .toolbar(.hidden, for: .navigationBar)
                }
        }
    }
}

/// When the left-edge swipe may start: only above the root, so a swipe at the root never leaves the stack in a half-popped state.
public enum ShStackSwipe {
    public static func shouldBegin(depth: Int) -> Bool { depth > 1 }
}

/// Keeps the interactive pop gesture of the enclosing navigation controller working while its bar is hidden (UIKit turns it off when
/// the bar is hidden). Installed once, on the root of the stack.
struct ShStackSwipeBack: UIViewControllerRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> ProbeController {
        let c = ProbeController()
        c.coordinator = context.coordinator
        return c
    }

    func updateUIViewController(_ controller: ProbeController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var navigation: UINavigationController?

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            ShStackSwipe.shouldBegin(depth: navigation?.viewControllers.count ?? 0)
        }
    }

    /// An empty controller that finds its navigation controller once it is in the hierarchy.
    final class ProbeController: UIViewController {
        var coordinator: Coordinator?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            install()
        }

        private func install() {
            guard let nav = navigationController, let coordinator, let pop = nav.interactivePopGestureRecognizer else { return }
            coordinator.navigation = nav
            pop.delegate = coordinator
            pop.isEnabled = true
        }
    }
}

/// The visible Back of a pushed screen: `chevron-left` and the title of the screen below. VoiceOver reads `label` ("Back") and the
/// title as its value.
public struct ShBackButton: View {
    let title: String
    let label: String
    let action: () -> Void

    public init(_ title: String, label: String, action: @escaping () -> Void) {
        self.title = title; self.label = label; self.action = action
    }

    public var body: some View {
        ShButton(variant: .ghost, size: .sm, action: { Haptics.select(); action() }) {
            Icon(.chevronLeft, size: 16)
            Text(title).lineLimit(1)
        }
        .accessibilityLabel(label)
        .accessibilityValue(title)
        .accessibilityIdentifier("nav.back")
    }
}
