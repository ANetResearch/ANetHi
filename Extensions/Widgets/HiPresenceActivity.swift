import ActivityKit
import HiDesign
import SwiftUI
import WidgetKit

/// Agent presence (docs/design/harness/17-agent-presence.md): one Live Activity per agent run.
/// - Lock screen / banner: smiley (28 pt, face follows the appearance) + task + step + state badge, hairline progress, place, controls.
/// - Compact: leading = small smiley (24 pt, simplified mark, dark face), trailing = one Lucide state glyph. Minimal = small smiley.
/// - Expanded: leading smiley (28 pt, dark face), trailing state badge, bottom = task / step / progress / place / Pause-Resume-Stop.
/// - Tap anywhere that is not a button opens `hi://run/<runID>`.
/// Needs attention also tints the island keyline with interface red `#E60000` (the only state that does), which is how the minimal
/// presentation (smiley only, no room for a glyph) still says "waiting for you".
struct AgentPresenceLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentPresenceAttributes.self) { ctx in
            PresenceLockView(attrs: ctx.attributes, state: ctx.state, isStale: ctx.isStale)
                .hiLanguage()
                .activityBackgroundTint(Color.anet.surface)
                .activitySystemActionForegroundColor(Color.sh.foreground)
                .widgetURL(ctx.state.deepLink)
        } dynamicIsland: { ctx in
            #if DEBUG
            if IslandProbe.isProbe(ctx.state) { return IslandProbe.island(ctx.state) }
            #endif
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { AnetSmiley(size: 28, face: .dark, clearSpace: false).hiLanguage() }
                DynamicIslandExpandedRegion(.trailing) { PresenceStateBadge(state: ctx.state.state).presenceIsland().hiLanguage() }
                DynamicIslandExpandedRegion(.bottom) { PresenceExpandedBottom(state: ctx.state, isStale: ctx.isStale).hiLanguage() }
            } compactLeading: {
                PresenceMark().hiLanguage()
            } compactTrailing: {
                PresenceCompactTrailing(state: ctx.state.state).hiLanguage()
            } minimal: {
                PresenceMark().hiLanguage()
            }
            .keylineTint(ctx.state.state.usesAccent ? Color.anet.accentRed : nil)
            .widgetURL(ctx.state.deepLink)
        }
    }
}
