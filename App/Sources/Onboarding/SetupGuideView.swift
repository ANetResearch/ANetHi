import HiCore
import HiDesign
import SwiftUI

/// The setup guide over the root at first launch (ia-spec 3.10). One step at a time: an icon, a title, one sentence and its two
/// actions. *Scan code* lets computers reach this phone when that is off and opens the pairing drawer above the guide, which then
/// shows its last step. The guide is modal for VoiceOver and scrolls its words at large text sizes.
struct SetupGuideView: View {
    let session: NoteSession
    let guide: SetupGuide

    var body: some View {
        let _ = LanguageModel.shared.current
        if let step = guide.step {
            VStack(alignment: .leading, spacing: 0) {
                // Centred when it fits; with large text sizes the words scroll and the actions stay at the bottom.
                ViewThatFits(in: .vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        Spacer(minLength: 0)
                        content(step)
                        Spacer(minLength: 0)
                    }
                    ScrollView(.vertical) {
                        content(step).padding(.vertical, 24)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                actions(step)
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 12).padding(.bottom, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Color.sh.background)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)          // VoiceOver stays in the guide, not on Home behind it
            .accessibilityIdentifier("setup.guide." + step.rawValue)
        }
    }

    private func content(_ step: SetupGuide.Step) -> some View {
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
        .frame(maxWidth: .infinity, alignment: .leading)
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
                    // Pairing needs computers to reach this phone. The owner's tap on Scan code is that choice, the same as
                    // Turn on in the pairing drawer, so the drawer opens on its code step rather than on its off state.
                    if !NodeModel.shared.enabled { HarnessHost.shared.enable(hub: session.hub) }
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
                if guide.isShowing { SetupGuideView(session: session, guide: guide).hiLanguage().transition(.opacity) }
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
