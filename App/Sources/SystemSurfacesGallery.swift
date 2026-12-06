#if DEBUG
import ActivityKit
import HiCore
import HiDesign
import SwiftUI

/// 仅 DEBUG（WP6）：`-HiRoute wp6 -HiGalleryPage lockscreen|island|share|widgets|controls`。
/// 用与扩展相同的视图渲染锁屏 Live Activity、灵动岛三形态、Share 便笺、小组件、控件图标。
/// `-HiLiveActivity record|task|approve0|approve2`：在真实系统里启动一张 Live Activity（锁屏 / 灵动岛截图用）。
struct SystemSurfacesGallery: View {
    static var requested: Bool {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-HiRoute"), i + 1 < a.count else { return false }
        return a[i + 1] == "wp6"
    }
    private var page: String {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-HiGalleryPage"), i + 1 < a.count else { return "lockscreen" }
        return a[i + 1]
    }

    private let start = Date().addingTimeInterval(-47)
    private var rec: CaptureActivityAttributes.ContentState { .init(startedAt: start, transcript: String(localized: "…is that tax included or not", bundle: .main.hi, locale: .hi, comment: "Gallery sample transcript")) }
    private func agent(_ phase: AgentActivityAttributes.Phase, risk: Int = 0, pilot: Bool = false) -> AgentActivityAttributes.ContentState {
        .init(phase: phase, stage: phase == .running ? String(localized: "Running", bundle: .main.hi, locale: .hi, comment: "Live Activity stage") : String(localized: "Waiting for you", bundle: .main.hi, locale: .hi, comment: "Live Activity stage"),
              text: phase == .running ? String(localized: "Waiting to send the email…", bundle: .main.hi, locale: .hi, comment: "Gallery sample step") : String(localized: "Send the email to xiaolin@…", bundle: .main.hi, locale: .hi, comment: "Gallery sample approval"),
              risk: risk, approvalID: phase == .approve ? "appr_demo" : nil, expiresAt: Date().addingTimeInterval(3600),
              autopilotUntil: pilot ? Date().addingTimeInterval(23 * 60 + 41) : nil)
    }
    private let attrs = AgentActivityAttributes(taskID: "task_demo", agent: "Mail")

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch page {
                case "island": island
                case "share": share
                case "widgets": widgets
                case "controls": controls
                default: lock
                }
            }
            .padding(.horizontal, 16).padding(.top, 60)
        }
        .background(Color.sh.muted.opacity(0.5))
        .task { await startRealActivity() }
    }

    private func card<V: View>(_ title: String, @ViewBuilder _ v: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).hiType(.meta).foregroundStyle(Color.sh.mutedForeground)
            v().background(Color.sh.background, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    @ViewBuilder private var lock: some View {
        card("lockscreen-recording") { RecordingLockView(state: rec) }
        card("lockscreen-task") { AgentLockView(attrs: attrs, state: agent(.running)) }
        card("lockscreen-task-autopilot") { AgentLockView(attrs: attrs, state: agent(.running, pilot: true)) }
        card("lockscreen-approve-low") { AgentLockView(attrs: attrs, state: agent(.approve, risk: 0)) }
        card("lockscreen-approve-high") { AgentLockView(attrs: attrs, state: agent(.approve, risk: 2)) }
    }

    @ViewBuilder private var island: some View {
        let pill = { (w: CGFloat, h: CGFloat) in RoundedRectangle(cornerRadius: h / 2, style: .continuous).fill(Color.black) }
        VStack(alignment: .leading, spacing: 6) {
            Text("island-compact").hiType(.meta).foregroundStyle(Color.sh.mutedForeground)
            ZStack {
                pill(250, 37).frame(width: 250, height: 37)
                HStack { LiveDot().padding(.leading, 14); Spacer(); IslandTimer(start: start).foregroundStyle(.white).padding(.trailing, 14) }.frame(width: 250)
            }.frame(maxWidth: .infinity)
            Text("island-minimal").hiType(.meta).foregroundStyle(Color.sh.mutedForeground).padding(.top, 8)
            ZStack { pill(37, 37).frame(width: 37, height: 37); LiveDot() }.frame(maxWidth: .infinity)
            Text("island-expanded").hiType(.meta).foregroundStyle(Color.sh.mutedForeground).padding(.top, 8)
            VStack(spacing: 10) {
                HStack {
                    IslandLabel(text: "VOICE", icon: .mic)
                    Spacer()
                    HStack(spacing: 6) { LiveDot(); IslandTimer(start: start) }
                }
                IslandExpandedBottom(state: rec)
            }
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .padding(18)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
        }
    }

    @ViewBuilder private var share: some View {
        ForEach([("share-saved", ShareModel.Phase.saved), ("share-saving", .saving), ("share-failed", .failed)], id: \.0) { name, ph in
            let m = ShareModel()
            let _ = { m.phase = ph; m.preview = ph == .failed ? "Quote v3.pdf" : String(localized: "What the next generation of models changes…  mp.weixin.qq.com", bundle: .main.hi, locale: .hi, comment: "Gallery sample share preview") }()
            VStack(alignment: .leading, spacing: 6) {
                Text(name).hiType(.meta).foregroundStyle(Color.sh.mutedForeground)
                ShareSlip(model: m, retry: {}, cancel: {}, done: {}).padding(.horizontal, -16)
            }
        }
    }

    @ViewBuilder private var widgets: some View {
        let snap = HiShared.Snapshot(titles: [String(localized: "Quote v3 · 4200 USD", bundle: .main.hi, locale: .hi, comment: "Gallery sample"), String(localized: "Voice 47 sec", bundle: .main.hi, locale: .hi, comment: "Gallery sample"), String(localized: "Friday review", bundle: .main.hi, locale: .hi, comment: "Gallery sample")], pending: 1, updatedAt: .now)
        Text("widget-small").hiType(.meta).foregroundStyle(Color.sh.mutedForeground)
        MicWidgetView().padding(16).frame(width: 158, height: 158).background(Color.sh.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        Text("widget-medium").hiType(.meta).foregroundStyle(Color.sh.mutedForeground)
        RecentView(snapshot: snap).padding(16).frame(width: 338, height: 158).background(Color.sh.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder private var controls: some View {
        Text("controls (custom symbols)").hiType(.meta).foregroundStyle(Color.sh.mutedForeground)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            ForEach(["hi.mic", "hi.stop", "hi.monitor-play", "hi.pen-line", "hi.lock", "hi.lock-open"], id: \.self) { n in
                VStack(spacing: 8) {
                    Image(n).font(.system(size: 30)).foregroundStyle(Color.sh.foreground)   // lint-type:allow symbol image size in the gallery, not text
                        .frame(width: 86, height: 86).background(Color.sh.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    Text(n).hiType(.meta).foregroundStyle(Color.sh.mutedForeground)
                }
            }
        }
    }

    // MARK: 真实 Live Activity（系统里看）

    private func startRealActivity() async {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-HiLiveActivity"), i + 1 < a.count else { return }
        let kind = a[i + 1]
        if kind == "record" {
            LiveActivityBridge.shared.recordingStarted(at: Date())
            LiveActivityBridge.shared.updateTranscript(String(localized: "…is that tax included or not", bundle: .main.hi, locale: .hi, comment: "Gallery sample transcript"))
        } else {
            let st: AgentActivityAttributes.ContentState = {
                switch kind {
                case "approve0": return agent(.approve, risk: 0)
                case "approve2": return agent(.approve, risk: 2)
                default: return agent(.running)
                }
            }()
            _ = try? Activity.request(attributes: attrs, content: .init(state: st, staleDate: nil))
        }
    }
}
#endif
