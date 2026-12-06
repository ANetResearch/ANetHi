import ActivityKit
import AppIntents
import HiDesign
import SwiftUI
import WidgetKit

/// 录音：锁屏 / 横幅 + 灵动岛（§10.2）。计时用 `Text(timerInterval:)`，不耗更新预算。
struct CaptureLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CaptureActivityAttributes.self) { ctx in
            RecordingLockView(state: ctx.state).hiLanguage()
                .activityBackgroundTint(Color.sh.background)
                .activitySystemActionForegroundColor(Color.sh.foreground)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { IslandLabel(text: "VOICE", icon: .mic).foregroundStyle(Color.sh.foreground) }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 6) { LiveDot(); IslandTimer(start: ctx.state.startedAt) }
                }
                DynamicIslandExpandedRegion(.bottom) { IslandExpandedBottom(state: ctx.state) }
            } compactLeading: {
                LiveDot()
            } compactTrailing: {
                IslandTimer(start: ctx.state.startedAt).frame(width: 44, alignment: .trailing)
            } minimal: {
                LiveDot()
            }
        }
    }
}

/// Agent 任务 / 审批（§10.3）。
struct AgentLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentActivityAttributes.self) { ctx in
            AgentLockView(attrs: ctx.attributes, state: ctx.state).hiLanguage()
                .activityBackgroundTint(Color.sh.background)
                .activitySystemActionForegroundColor(Color.sh.foreground)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    IslandLabel(text: ctx.state.phase == .approve ? "APPROVE" : "TASK", icon: ctx.state.phase == .approve ? .circleAlert : .bot)
                        .foregroundStyle(Color.sh.foreground)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(ctx.attributes.agent ?? "").hiType(.caption, strong: true).foregroundStyle(Color.sh.mutedForeground)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(ctx.state.text).hiType(.callout, script: .of(ctx.state.text)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Icon(ctx.state.phase == .approve ? .circleAlert : .bot, size: 12)
            } compactTrailing: {
                Text(ctx.state.phase == .approve ? "!" : "…").hiType(.meta)
            } minimal: {
                Icon(ctx.state.phase == .approve ? .circleAlert : .bot, size: 12)
            }
        }
    }
}
