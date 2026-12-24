import HiCore
import HiDesign
import SwiftUI

/// The Memory tab (ia-spec 3.7): the header with Calendar and Search, the segments Notes, Moments and Insights, and the segment's page.
/// The pages draw no header of their own here (`PageChrome.embedded`).
struct MemoryTab: View {
    let session: NoteSession

    var body: some View {
        let _ = LanguageModel.shared.current
        @Bindable var menu = session.menu
        VStack(spacing: 0) {
            TabHeader(session: session, tab: .memory)
            ShToggleGroup(selection: $menu.memorySegment, items: Self.segments, variant: .outline, size: .sm)
                .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 8)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("memory.segments")
            Group {
                switch menu.memorySegment {
                case .notes: MemoryPage(session: session)
                case .moments: MomentsPage(session: session)
                case .insights: InsightsPage(session: session)
                }
            }
            .environment(\.hiPageChrome, .embedded)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color.sh.background)
    }

    static var segments: [(DestinationAlias.MemorySegment, String, LucideIcon?)] {
        [(.notes, V4.shell("memory.notes"), nil), (.moments, V4.shell("memory.moments"), nil), (.insights, V4.shell("memory.insights"), nil)]
    }
}
