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

    // MARK: 便笺页 = 对话页 + 顶行（logo、抽屉按钮）

    private var notePage: some View {
        ConversationPage(session: session)
            .overlay(alignment: .top) { topRow }
            .accessibilityAction(named: Text(verbatim: V3.strip("strip.show"))) { openStrip() }
    }

    /// §3.1：y = 47…91 的顶行。logo 左（x = 24，brand 红，不可点），抽屉按钮右（44 pt 命中区，x = 372…416）。
    /// 聆听或键盘弹起时淡出（按钮仍可被 VoiceOver / 语音控制命中）。
    private var topRow: some View {
        let quiet = session.isListening || session.isComposerFocused
        return HStack(spacing: 0) {
            Icon(.smile, size: ConversationTokens.logoSize)
                .foregroundStyle(Color.sh.brand)
                .opacity(quiet ? 0 : 1)
                .padding(.leading, ConversationTokens.margin)
                .accessibilityLabel(V3.strip("strip.hi"))
            Spacer(minLength: 0)
            StripButton(label: V3.strip("strip.show"), showsDot: session.showsStripDot, visible: !quiet) { openStrip() }
                .padding(.trailing, 12)
        }
        .frame(height: ConversationTokens.topRow)
        .animation(reduce ? nil : Motion.smoothOut(Motion.fast), value: quiet)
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
