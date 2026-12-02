import HiCore
import HiDesign
import SwiftUI

/// UX v3 根（WP3）：便笺页 + 抽屉（`StripPager`）+ 标签页覆盖层（`TabPageHost`）+ 配对说明。
/// 契约义务：`.hiLanguage()`、`.v3DebugHooks(session:)`、`scenePhase` 转发、消费 `session.route`、录音期间锁翻页、`.task { start }`。
struct HiRootView: View {
    let model: AppModel
    @State private var session: NoteSession
    @Environment(\.scenePhase) private var phase
    @Environment(\.conversationReduceMotion) private var reduce

    init(model: AppModel, session: NoteSession? = nil) {
        self.model = model
        _session = State(initialValue: session ?? NoteSession(model: model))
    }

    private var shell: ShellState { session.shell }

    var body: some View {
        if V4Flag.isOn { v4Body } else { v3Body }
    }

    /// UX v4 根（默认）。`-HiScene gallery-*`（DEBUG）整屏换成 WP1 的画廊页。
    @ViewBuilder private var v4Body: some View {
        #if DEBUG
        if let g = DebugScenes.gallery(for: session) {
            g.background(Color.sh.background).hiLanguage().v3DebugHooks(session: session)
        } else {
            V4Root(model: model, session: session)
        }
        #else
        V4Root(model: model, session: session)
        #endif
    }

    /// UX v3 根（`-HiV4 0`）。清理（WP4）时与 `StripPager` 一起删除。
    @ViewBuilder private var v3Body: some View {
        @Bindable var shell = session.shell
        let _ = LanguageModel.shared.current
        ZStack {
            StripPager(isOpen: $shell.stripOpen, isLocked: session.isPagerLocked || shell.destination != nil) {
                notePage
            } strip: {
                StripView(session: session) { dest in openTab(dest) }
            }
            .environment(\.stripPeel, shell.peelOffset)
            TabPageHost(session: session, destination: $shell.destination)
        }
        .conversationPaper()
        .hiLanguage()
        .sheet(isPresented: $shell.showPairing) { PairingSheet { shell.showPairing = false } }
        .onChange(of: phase) { _, p in session.sceneChanged(p) }
        .onChange(of: session.route) { _, r in consume(r) }
        .onReceive(NotificationCenter.default.publisher(for: HiRoutes.openArchiveNotification)) { _ in shell.open(.settings) }
        .onChange(of: session.isListening) { _, on in if on { shell.stripOpen = false } }
        .task {
            SettingsLedger.shared.model = model
            await session.start()
            #if DEBUG
            applyLaunchState()
            #endif
        }
        .v3DebugHooks(session: session)
    }

    // MARK: 便笺页（顶行 logo/抽屉按钮由 ConversationPage 绘制）

    private var notePage: some View {
        ConversationPage(session: session)
            .accessibilityAction(named: Text(verbatim: V3.strip("strip.show"))) { openStrip() }
    }

    // MARK: 动作

    private func openStrip() {
        withAnimation(reduce ? Motion.smoothOut(Motion.fast) : Motion.smooth) { shell.stripOpen = true }
        ConversationHaptics.soft()
    }

    private func openTab(_ d: StripDestination) {
        shell.open(d)
    }

    private func consume(_ r: ShellRoute?) {
        guard let r else { return }
        defer { session.routeHandled() }
        let anim = reduce ? Motion.smoothOut(Motion.fast) : Motion.smooth
        switch r {
        case .openStrip: withAnimation(anim) { shell.stripOpen = true }
        case .closeStrip: withAnimation(anim) { shell.stripOpen = false }
        case .tab(let d): shell.open(d)
        case .pairing: shell.showPairing = true
        case .note(let id):
            shell.backToNote()
            session.jump(to: id)
        case .memory(let day):
            shell.open(.memory)
            shell.memoryMonth = session.calendar.dateInterval(of: .month, for: day)?.start ?? day
        case .openMenu, .closeMenu, .go, .peek, .calendar, .search, .ask:
            break   // UX v4 路由：v3 根不处理
        }
    }

    #if DEBUG
    /// `-HiStrip open` / `-HiTab …`（§13.8）：直接进入某个外壳状态。
    private func applyLaunchState() {
        let l = DebugScenes.launch
        if l.stripOpen { shell.stripOpen = true }
        if let t = l.tab { shell.open(t) }
    }
    #endif
}
