import HiCore
import HiDesign
import SwiftUI

// The chrome of the tab navigation (ia-spec 3.1): the header of a tab root (title, Search, Settings), and the Back bar of every
// pushed screen. Push only through `ShStack`.

/// How a page built on `PageScaffold` is shown: pushed with its own Back and title, or embedded in a tab that draws the header
/// (the Memory segments).
nonisolated enum PageChrome: Sendable, Equatable {
    case pushed, embedded
}

extension EnvironmentValues {
    /// Set by the Memory tab for its segments; every pushed screen is `.pushed`.
    @Entry var hiPageChrome: PageChrome = .pushed
    /// The title of the screen below a pushed screen (its Back reads it); set by `RouteHost`.
    @Entry var hiBackTitle: String = ""
}

/// The header of a tab root: the tab's title, then Search and Settings (3.1), in the same places on every tab. Memory adds Calendar
/// before them (3.7), so Search and Settings do not move when the tab changes.
struct TabHeader: View {
    let session: NoteSession
    let tab: HiTab

    var body: some View {
        let _ = LanguageModel.shared.current
        let title = V4.shell(tab.titleKey)
        HStack(spacing: 0) {
            Text(title).hiType(.title, strong: true, script: .of(title)).foregroundStyle(Color.sh.foreground)
                .lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if tab == .memory {
                ShButton(icon: .calendarDays, variant: .ghost, size: .iconSm) { session.menu.present(.calendar) }
                    .accessibilityLabel(V4.shell("memory.calendar"))
                    .accessibilityIdentifier("nav.calendar")
            }
            ShButton(icon: .search, variant: .ghost, size: .iconSm) { session.menu.openSearch() }
                .accessibilityLabel(V4.shell("nav.search"))
                .accessibilityIdentifier("nav.search")
            ShButton(icon: .settings, variant: .ghost, size: .iconSm) { session.menu.openNow(.settings) }
                .accessibilityLabel(V4.shell("nav.settings"))
                .accessibilityIdentifier("nav.settings")
        }
        .frame(height: HomeMetrics.topBarHeight)
        .padding(.leading, HomeMetrics.contentInset).padding(.trailing, 8)
    }
}

/// The Back bar of a pushed screen: `chevron-left` and the title of the screen below, then optional actions on the right.
struct BackBar<Trailing: View>: View {
    let session: NoteSession
    let trailing: Trailing
    @Environment(\.hiBackTitle) private var backTitle

    init(session: NoteSession, @ViewBuilder trailing: () -> Trailing) {
        self.session = session; self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 0) {
            ShBackButton(backTitle.isEmpty ? V4.shell("nav.back") : backTitle, label: V4.shell("nav.back")) { session.menu.back() }
            Spacer(minLength: 0)
            trailing
        }
        .frame(height: HomeMetrics.topBarHeight)
        .padding(.leading, HomeMetrics.contentInset - 12).padding(.trailing, 8)     // the ghost button's own 12 pt: the chevron sits on the text line
    }
}

extension BackBar where Trailing == EmptyView {
    init(session: NoteSession) { self.init(session: session, trailing: { EmptyView() }) }
}

/// A pushed screen: the Back bar over its content, on the page background.
struct PushedScreen<Content: View>: View {
    let session: NoteSession
    let content: Content

    init(session: NoteSession, @ViewBuilder content: () -> Content) {
        self.session = session; self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            BackBar(session: session)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color.sh.background)
    }
}
