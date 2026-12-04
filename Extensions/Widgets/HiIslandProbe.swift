#if DEBUG
import ActivityKit
import HiDesign
import SwiftUI
import WidgetKit

/// DEBUG only (round 6, island stream): measures the real Dynamic Island regions on a simulator. A presence activity whose `runID` starts with
/// `debug_probe` draws filled rectangles instead of the product views:
///   `debug_probe_fill`            every region filled edge to edge (what the system gives a flexible view)
///   `debug_probe_mark`            the light face at `taskTitle` pt with `stepLine` pt of leading inset, in compact leading, minimal and expanded
/// Started by `-HiPresenceLive probe-fill` / `probe-mark:<size>:<inset>` (PresenceDemo). Screenshots with `simctl io screenshot --mask=black`.
enum IslandProbe {
    static func isProbe(_ s: AgentPresenceAttributes.ContentState) -> Bool { s.runID.hasPrefix("debug_probe") }

    static func island(_ s: AgentPresenceAttributes.ContentState) -> DynamicIsland {
        let fill = s.runID == "debug_probe_fill"
        let size = CGFloat(Double(s.taskTitle) ?? 24)
        let inset = CGFloat(Double(s.stepLine) ?? 0)
        return DynamicIsland {
            DynamicIslandExpandedRegion(.leading) { fill ? AnyView(block) : AnyView(mark(size + 4, inset: 0)) }
            DynamicIslandExpandedRegion(.trailing) { block }
            DynamicIslandExpandedRegion(.bottom) { block.frame(height: 40) }
        } compactLeading: {
            fill ? AnyView(block) : AnyView(mark(size, inset: inset))
        } compactTrailing: {
            block.frame(width: 30)
        } minimal: {
            fill ? AnyView(block) : AnyView(mark(size, inset: 0))
        }
    }

    private static var block: some View { Rectangle().fill(Color.sh.foreground).frame(maxWidth: .infinity, maxHeight: .infinity) }

    private static func mark(_ size: CGFloat, inset: CGFloat) -> some View {
        AnetSmiley(size: size, face: .island, clearSpace: false).padding(.leading, inset)
    }
}
#endif
