import HiCore
import HiDesign
import SwiftUI

// Pages of ANet Hi (ia-spec 3.1). Push only through ShStack: the tab roots are `HomeStage`, `MemoryTab` and `ANetTab`; every other
// page is a pushed screen (`RouteHost`) with a visible Back and the interactive left-edge swipe. Details that stay drawers are listed
// in `MenuDrawer`.

// MARK: - Page skeleton: Back, title (20/600) and optional actions on the right

/// The frame of a page. Pushed (`PageChrome.pushed`): the Back bar with the actions, then the title. Embedded in a tab that draws its
/// own header (`PageChrome.embedded`, the Memory segments): the content only.
struct PageScaffold<Trailing: View, Content: View>: View {
    let session: NoteSession
    let title: String
    let trailing: Trailing
    let content: Content
    @Environment(\.hiPageChrome) private var chrome

    init(session: NoteSession, title: String, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.session = session; self.title = title; self.trailing = trailing(); self.content = content()
    }

    var body: some View {
        switch chrome {
        case .embedded:
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .pushed:
            VStack(spacing: 0) {
                BackBar(session: session) { trailing }
                Text(title).hiType(.title, strong: true, script: .of(title)).foregroundStyle(Color.sh.foreground)
                    .lineLimit(1).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, minHeight: HomeMetrics.topBarHeight, alignment: .leading)
                    .padding(.horizontal, HomeMetrics.contentInset)
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .background(Color.sh.background)
        }
    }
}

extension PageScaffold where Trailing == EmptyView {
    init(session: NoteSession, title: String, @ViewBuilder content: () -> Content) {
        self.init(session: session, title: title, trailing: { EmptyView() }, content: content)
    }
}
