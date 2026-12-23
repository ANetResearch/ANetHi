import AppIntents
import HiCore
import HiDesign
import SwiftUI

// Live Activity / 灵动岛内容视图（design ux-v2 §10.2–10.3）。Widget 扩展渲染，App 里的预览画廊也复用。
// 图标一律 HiDesign 的 Lucide 矢量；品牌红只用于 LIVE 点。

/// 录音 · 锁屏 / 横幅：`VOICE ● LIVE` 便笺条 + 计时 + 电平 + 停止。
struct RecordingLockView: View {
    let state: CaptureActivityAttributes.ContentState
    var body: some View {
        HiLiveSlipView(.recording(elapsed: state.startedAt...state.startedAt.addingTimeInterval(8 * 3600), transcript: state.transcript)) {
            StopButton()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

struct StopButton: View {
    var body: some View {
        Button(intent: StopVoiceCaptureIntent()) {
            HStack(spacing: 6) { Icon(.stop, size: 12); Text(verbatim: hiL("Stop")) }
        }
        .buttonStyle(.sh(.outline, size: .sm))
    }
}

/// Agent 任务 / 审批 · 锁屏。高风险审批**没有**批准按钮，只有 `打开 Hi 处理`。
struct AgentLockView: View {
    let attrs: AgentActivityAttributes
    let state: AgentActivityAttributes.ContentState
    var body: some View {
        Group {
            switch state.phase {
            case .running:
                HiLiveSlipView(.task(stage: "", step: state.text), agent: attrs.agent) { autopilot }
            case .approve:
                HiLiveSlipView(.approve(summary: state.text, risk: state.risk), agent: attrs.agent) { approveButtons }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    @ViewBuilder private var autopilot: some View {
        if let until = state.autopilotUntil {
            HStack(spacing: 8) {
                Text(timerInterval: Date()...max(until, Date().addingTimeInterval(1)), countsDown: true, showsHours: false).hiType(.meta).monospacedDigit().foregroundStyle(Color.sh.mutedForeground)
                Button(intent: RevokeAutopilotIntent(taskID: attrs.taskID)) { Text(verbatim: hiL("Revoke")) }.buttonStyle(.sh(.outline, size: .sm))
            }
        }
    }

    @ViewBuilder private var approveButtons: some View {
        if state.risk >= 2 || state.approvalID == nil {
            // `anethi://request/<id>` (ia-spec 3.9): the app opens the request; an empty id opens All requests.
            Link(destination: HiLinks.request(state.approvalID)) { Text(verbatim: hiL("activity.review")) }
                .buttonStyle(.sh(.outline, size: .sm))
        } else if let id = state.approvalID {
            HStack(spacing: 6) {
                Button(intent: ApprovalDecisionIntent(approvalID: id, allow: false)) { Text(verbatim: hiL("Deny")) }.buttonStyle(.sh(.outline, size: .sm))
                Button(intent: ApprovalDecisionIntent(approvalID: id, allow: true)) { Text(verbatim: hiL("Allow once")) }.buttonStyle(.sh(.default, size: .sm))
            }
        }
    }
}

/// Links the Live Activities and widgets open (ia-spec 3.9; parsed by `AppDeepLink`).
nonisolated enum HiLinks {
    /// `anethi://request/<id>`; without an id, `anethi://request` (All requests).
    static func request(_ id: String?) -> URL {
        let raw = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let path = raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        return URL(string: path.isEmpty ? "anethi://request" : "anethi://request/" + path) ?? home
    }

    /// `anethi://home`: the widget opens Home.
    static let home = URL(string: "anethi://home")!
}

// MARK: 灵动岛片段

/// 品牌红点：只在录音时 LIVE。
struct LiveDot: View {
    var size: CGFloat = 8
    var body: some View { Circle().fill(Color.sh.brand).frame(width: size, height: size) }
}

/// The recording timer: `meta`, tabular (doc 35), in the compact and the expanded island alike.
struct IslandTimer: View {
    let start: Date
    var body: some View {
        Text(timerInterval: start...start.addingTimeInterval(8 * 3600), countsDown: false, showsHours: false)
            .hiType(.meta).monospacedDigit().multilineTextAlignment(.trailing)
    }
}

struct IslandExpandedBottom: View {
    let state: CaptureActivityAttributes.ContentState
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: state.transcript.isEmpty ? hiL("Listening…") : state.transcript)
                .hiType(.caption, script: state.transcript.isEmpty ? nil : .of(state.transcript)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
            StopButton()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct IslandLabel: View {
    let text: String
    let icon: LucideIcon
    var body: some View {
        HStack(spacing: 6) {
            Icon(icon, size: 12)   // 14 is forbidden by ICON-STD v1; its DEBUG assert crashed the island (device 2026-12-05)
            Text(verbatim: hiL(text)).hiType(.caption, strong: true)
        }
    }
}

// MARK: 小组件内容（Widget 扩展与预览画廊共用）

struct MicWidgetView: View {
    var body: some View {
        Button(intent: StartVoiceCaptureIntent()) {
            VStack(spacing: 10) {
                Icon(.mic, size: 40).foregroundStyle(Color.sh.foreground)
                Text(verbatim: hiL("Record")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
    }
}

struct RecentView: View {
    let snapshot: HiShared.Snapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: hiL("HI")).hiType(.caption, strong: true).foregroundStyle(Color.sh.mutedForeground)
                Spacer()
                // The Needs you count (ia-spec 3.9, rule C5): requests only, never queued tasks or unread results.
                Text(verbatim: snapshot.pending > 0 ? String(format: hiL("widget.needsYou"), locale: .hi, snapshot.pending) : hiL("widget.nothing"))
                    .hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
            }
            .padding(.bottom, 8)
            if snapshot.titles.isEmpty {
                Text(verbatim: hiL("Nothing here yet. Say or type something.")).hiType(.callout).foregroundStyle(Color.sh.mutedForeground)
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(snapshot.titles.prefix(3), id: \.self) { t in
                        HStack(spacing: 8) {
                            Rectangle().fill(Color.sh.border).frame(width: 1, height: 14)
                            Text(t).hiType(.callout, script: .of(t)).foregroundStyle(Color.sh.foreground).lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
