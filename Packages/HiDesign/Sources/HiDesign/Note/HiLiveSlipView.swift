import SwiftUI

public enum ShareState: Sendable, Equatable { case saving, saved, failed }

public enum HiLiveSlipKind {
    case recording(elapsed: ClosedRange<Date>, transcript: String)
    case task(stage: String, step: String)
    /// `risk`：0 低 / 1 中 / 2 高。
    case approve(summary: String, risk: Int)
    case share(preview: String, state: ShareState)
}

/// 迷你便笺条（§10.2–10.4）：Live Activity / 灵动岛 / Share 扩展与主 App 共用的外观，纯 SwiftUI，无动画依赖。
/// `trailing` 放置宿主的交互按钮（如 Live Activity 的 `[■ 停止]` `Button(intent:)`）。
public struct HiLiveSlipView<Trailing: View>: View {
    public typealias Kind = HiLiveSlipKind

    let kind: Kind
    let agent: String?
    let trailing: Trailing

    /// `agent`：任务 / 审批条的标签后缀（`TASK · Mail`、`APPROVE · Mail`）。
    public init(_ kind: Kind, agent: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.kind = kind; self.agent = agent; self.trailing = trailing()
    }

    public var body: some View {
        HiSlipChrome(label: label, sub: sub, stamp: stamp, stampFadeAfter: nil,
                     isCollapsed: nil, contentHidden: false, onLabelTap: nil, hasActions: false,
                     content: bodyContent, actions: EmptyView())
    }

    private var label: String {
        switch kind {
        case .recording: hiL("VOICE")
        case .task: [hiL("TASK"), agent].compactMap { $0 }.joined(separator: " · ")
        case .approve: [hiL("APPROVE"), agent].compactMap { $0 }.joined(separator: " · ")
        case .share: hiL("SHARE → HI")
        }
    }
    private var sub: String? {
        if case .task(let stage, _) = kind, !stage.isEmpty { return stage }
        return nil
    }
    private var stamp: HiStampKind? {
        switch kind {
        case .recording: .live
        case .task: .running
        case .approve: .waiting
        case .share(_, let s): s == .saved ? .saved : (s == .failed ? .notSaved : nil)
        }
    }

    @ViewBuilder private var bodyContent: some View {
        switch kind {
        case .recording(let elapsed, let transcript):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(timerInterval: elapsed, countsDown: false, showsHours: false).hi(.time).foregroundStyle(Color.sh.foreground)
                    HiLevelMeter(level: 0.6, live: false).frame(width: 96)
                    Spacer(minLength: 4)
                    trailing
                }
                if !transcript.isEmpty {
                    Text(transcript).hi(.margin).foregroundStyle(Color.sh.mutedForeground).lineLimit(2)
                }
            }
        case .task(_, let step):
            HStack(spacing: 8) {
                Icon(.loader, size: 16).foregroundStyle(Color.sh.mutedForeground)
                Text(step).hi(.note).lineLimit(2)
                Spacer(minLength: 4)
                trailing
            }
        case .approve(let summary, let risk):
            VStack(alignment: .leading, spacing: 6) {
                Text(summary).hi(.note).lineLimit(2)
                HStack(spacing: 8) {
                    Text(hiL("Risk")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                    HiCells(filled: min(3, max(0, risk) + 1), total: 3)
                    Text(riskLabel(risk)).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                    Spacer(minLength: 4)
                    trailing
                }
            }
        case .share(let preview, let state):
            HStack(spacing: 8) {
                Text(preview).hi(.note).lineLimit(1)
                Spacer(minLength: 4)
                if state == .failed, Trailing.self == EmptyView.self {
                    Text(hiL("Not saved · Retry")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                }
                trailing
            }
        }
    }

    private func riskLabel(_ r: Int) -> String {
        switch r { case 0: hiL("Low"); case 1: hiL("Medium"); default: hiL("High") }
    }
}

public extension HiLiveSlipView where Trailing == EmptyView {
    init(_ kind: Kind, agent: String? = nil) { self.init(kind, agent: agent) { EmptyView() } }
}

/// n 格实心/空心矩形（信任刻度、风险刻度共用）。
struct HiCells: View {
    var filled: Int
    var total: Int
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<total, id: \.self) { i in
                Rectangle()
                    .fill(i < filled ? Color.sh.foreground : Color.clear)
                    .overlay { Rectangle().strokeBorder(i < filled ? Color.sh.foreground : Color.sh.border, lineWidth: 1) }
                    .frame(width: 6, height: 10)
            }
        }
        .accessibilityHidden(true)
    }
}
