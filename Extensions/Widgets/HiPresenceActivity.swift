import ActivityKit
import HiDesign
import SwiftUI
import WidgetKit

/// Agent presence (docs/design/harness/17-agent-presence.md): one Live Activity per agent run.
/// - Lock screen / banner: smiley (28 pt, face follows the appearance) + task + step ticker + state badge, hairline progress, place, controls.
/// - Compact: leading = the full white island face (`PresenceMark`, 20 pt, inset 2 pt from the rounded end), trailing = ONE 16 pt Lucide
///   state glyph. Nothing else, ever: no text, no dot, no number that could widen the pill (owner 2026-12-06: "the island got bigger, bad").
///   Measured on the iPhone 18 Pro Max simulator: 147 pt wide, 36.7 pt high (bare island 94.7; plain system timer activity 163).
/// - Minimal = the same mark. Expanded (long-press, or the needs-attention alert, the only update that expands it): leading mark 28 pt,
///   trailing state word (with the red dot for needs attention, no glyph: it did not fit), bottom = step ticker / progress / place / Pause-Resume-Stop.
/// - The mark nods on needs-attention and bounces on completed (`PresenceMarkBeat`); otherwise it is still.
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
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { PresenceMark(state: ctx.state.state, size: PresenceMark.expandedSize).hiLanguage() }
                DynamicIslandExpandedRegion(.trailing) { PresenceStateBadge(state: ctx.state.state, showsGlyph: false).presenceIsland().hiLanguage() }
                DynamicIslandExpandedRegion(.bottom) { PresenceExpandedBottom(state: ctx.state, isStale: ctx.isStale).hiLanguage() }
            } compactLeading: {
                PresenceMark(state: ctx.state.state, inset: PresenceMark.compactInset).hiLanguage()
            } compactTrailing: {
                PresenceCompactTrailing(state: ctx.state.state).hiLanguage()
            } minimal: {
                PresenceMark(state: ctx.state.state).hiLanguage()
            }
            .keylineTint(ctx.state.state.usesAccent ? Color.anet.accentRed : nil)
            .widgetURL(ctx.state.deepLink)
        }
    }
}
