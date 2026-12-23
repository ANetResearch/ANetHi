import HiCore
import HiDesign
import SwiftUI

/// The setup guide over the root at first launch (ia-spec 3.10). One step at a time: an icon, a title, one sentence and its two
/// actions. *Scan code* opens the pairing drawer above the guide, which then shows its last step.
struct SetupGuideView: View {
    let session: NoteSession
    let guide: SetupGuide

    var body: some View {
        let _ = LanguageModel.shared.current
        if let step = guide.step {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 16) {
                    if let p = guide.position, p.count > 1 {
                        Text(LF("setup.step", Int64(p.index), Int64(p.count))).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                    }
                    Icon(Self.icon(step), size: 28).foregroundStyle(Color.sh.foreground)
                        .accessibilityHidden(true)
                    HiTextStack(.title, above: .callout) {
                        Text(L(String.LocalizationValue(Self.titleKey(step)))).hiType(.title, strong: true).foregroundStyle(Color.sh.foreground)
                            .accessibilityAddTraits(.isHeader)
                        Text(L(String.LocalizationValue(Self.bodyKey(step)))).hiType(.callout).foregroundStyle(Color.sh.mutedForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, HomeMetrics.contentInset)
                Spacer(minLength: 0)
                actions(step)
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Color.sh.background)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("setup.guide." + step.rawValue)
        }
    }

    @ViewBuilder private func actions(_ step: SetupGuide.Step) -> some View {
        VStack(spacing: 8) {
            switch step {
            case .notifications:
                ShButton(L("setup.notifications.allow"), fill: true) {
                    PermissionCoordinator.shared.gate(.notifications) {}
                    guide.next()
                }
                .accessibilityIdentifier("setup.notifications.allow")
                ShButton(L("setup.notNow"), variant: .ghost, fill: true) { guide.next() }
                    .accessibilityIdentifier("setup.notNow")
            case .pair:
                ShButton(L("setup.pair.scan"), icon: .qrCode, fill: true) {
                    guide.next()
                    session.menu.present(.pair)
                }
                .accessibilityIdentifier("setup.pair.scan")
                ShButton(L("setup.pair.later"), variant: .ghost, fill: true) { guide.next() }
                    .accessibilityIdentifier("setup.pair.later")
            case .ready:
                ShButton(L("setup.start"), fill: true) { guide.finish() }
                    .accessibilityIdentifier("setup.start")
            }
        }
    }

    static func icon(_ s: SetupGuide.Step) -> LucideIcon {
        switch s {
        case .notifications: .bell
        case .pair: .laptop
        case .ready: .circleCheck
        }
    }

    static func titleKey(_ s: SetupGuide.Step) -> String { "setup.\(s.rawValue).title" }
    static func bodyKey(_ s: SetupGuide.Step) -> String { "setup.\(s.rawValue).body" }
}

extension View {
    /// Shows the setup guide over this view at first launch (ia-spec 3.10). The guide starts once the root is on screen; notifications
    /// count as decided when the system already has an answer, and a computer as paired when the session says so.
    func setupGuide(session: NoteSession) -> some View {
        modifier(SetupGuideHost(session: session))
    }
}

private struct SetupGuideHost: ViewModifier {
    let session: NoteSession
    @State private var guide = SetupGuide.shared

    func body(content: Content) -> some View {
        content
            .overlay {
                if guide.isShowing { SetupGuideView(session: session, guide: guide).transition(.opacity) }
            }
            .task {
                let notifications = await PermissionCoordinator.shared.state(.notifications)
                #if DEBUG
                // `-HiSetupGuide`: show the guide as on a new installation, whatever the vault holds (its UI test).
                let forced = ProcessInfo.processInfo.arguments.contains("-HiSetupGuide")
                if forced { guide.reset() }
                #else
                let forced = false
                #endif
                let fresh = forced || ((try? session.model.vault.count()) ?? 0) == 0
                guide.start(fresh: fresh, notificationsDecided: notifications != .notDetermined, paired: session.isPaired,
                            suppressed: SetupGuide.suppressed(arguments: ProcessInfo.processInfo.arguments))
            }
    }
}
