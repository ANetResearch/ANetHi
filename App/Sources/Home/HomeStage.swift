import HiCore
import HiDesign
import HiIntent
import SwiftUI

/// UX v4 Home：Stage + Trace + Composer（**WP2 拥有**；`init(session:)` 签名冻结）。
/// 顶栏（`ShSidebarTrigger`）由 Home 自己画。版面见规格 3.1：顶栏 44、Trace 行 44、Stage 区（底部锚定）、输入区。
/// 静止时 Home 只显示现在（Stage）与至多一行过去（Trace）。Round 6 (owner item 5): scrolling up shows the past above the present
/// (`HomeHistory`, `StageZone`); at rest nothing of it is in view.
struct HomeStage: View {
    let session: NoteSession
    @State private var driver: StageDriver
    /// Home's past above the present (round 6, owner item 5).
    @State private var history = HomeHistory()
    @State private var lastDrawer: HomeDrawer?
    @Environment(\.dynamicTypeSize) private var dts

    init(session: NoteSession) {
        self.session = session
        _driver = State(initialValue: StageDriver(session: session))
    }

    private var stage: StageState { session.stage }
    private var traceHidden: Bool { stage.occupant.isRecording || stage.occupant.isApproval || !session.trimmedDraft.isEmpty }
    private var typing: Bool { session.isComposerFocused || !session.trimmedDraft.isEmpty }

    var body: some View {
        let _ = LanguageModel.shared.current
        // Keyboard-synchronised layout (doc 32, motion a). SwiftUI's own keyboard avoidance moves Home: it shrinks this reader inside
        // the keyboard's UIKit animation, and the render server moves the existing layers on the keyboard's exact curve (measured at
        // 60 fps: Stage text to keyboard top constant to 1-3 pt every frame, no lag). Three rules keep every part on that one curve:
        // 1. Nothing the keyboard moves may change SHAPE in that transaction: the composer grows on the first character instead.
        // 2. Nothing it moves may run a SwiftUI animation of its own at focus time: such layers are not carried by the keyboard's
        //    animation and are drawn at their end position at once (the composer box and its focus ring flew 300 pt ahead of the
        //    field in the recordings; the old 150 ms ring fade and the 250 ms expansion did that).
        // 3. The one keyboard-driven change, the 8 pt gap, is derived here from the reader's geometry, inside that transaction; from
        //    the focus flag it landed one transaction early and the Stage jumped (15 pt on focus, 40 pt on blur, measured).
        // A SwiftUI-driven alternative (inset by keyboard notifications in a spring fitted to the keyboard) was tried and measured:
        // coherent, but it starts 1-3 app frames after the keyboard and fell up to 100 pt behind on a loaded simulator.
        GeometryReader { g in
            let keyboardUp = HomeMetrics.keyboardUp(overlap: ShWindow.bounds.height - g.frame(in: .global).maxY)
            VStack(spacing: 0) {
                topBar
                StageZone(session: session, driver: driver, history: history, typing: typing, dimsAnswer: !session.trimmedDraft.isEmpty)
                    .padding(.top, 9)
                traceRow.padding(.bottom, 4)
                    .keyboardDismissArea(session: session)
                HomeComposer(session: session, driver: driver, keyboardUp: keyboardUp)
            }
            .frame(width: g.size.width, height: g.size.height)
            .onChange(of: g.size.width, initial: true) { _, w in StageMeasure.set(width: w - 2 * HomeMetrics.contentInset, size: dts) }
            .onChange(of: dts) { _, s in StageMeasure.set(width: g.size.width - 2 * HomeMetrics.contentInset, size: s) }
        }
        .background(Color.sh.background)
        .previewCard(session: session)
        .shDrawer(isPresented: drawerPresented, detents: .mediumLarge) { drawerHost }
        .shAlertDialog(isPresented: confirmBinding, title: confirmTitle, description: V4.home("approve.confirm.d"), cancel: V4.home("action.cancel"),
                       action: ShAlertAction(V4.home("approve")) { confirmApprove() })
        .task {
            driver.start()
            history.start(session: session)
            consumeRoute()
            #if DEBUG
            await applyLaunchDrawer()
            #endif
        }
        .onChange(of: session.route) { _, _ in consumeRoute() }
        // A row forgotten from its Peek leaves the history at once (by itself the history re-reads only its newest page).
        .onChange(of: stage.topDrawer) { old, new in if case .peek(let id)? = old, new != old { history.revalidate(id) } }
        // Change 菜单开着时 5 秒窗口不关（否则菜单会在手指下消失）；关上之后再给一小段时间。
        .onChange(of: stage.changeMenuOpen) { _, open in session.router.holdChangeWindow(open) }
        .accessibilityAction(named: V4.menu("trigger")) { session.menu.open() }
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack {
            ShSidebarTrigger(label: V4.menu("trigger"), closeLabel: V4.menu("trigger.close"), showsDot: session.unreadOrWaiting, dotLabel: V4.home("toast.approval"))
            Spacer(minLength: 0)
        }
        .padding(.leading, HomeMetrics.triggerLeading)
        .frame(height: HomeMetrics.topBarHeight)
    }

    // MARK: Trace（唯一的一行过去）

    /// 发送刚发生了什么（意图规格 8.4）：说成话；5 秒内带一个 `Change`。没有流条目的结果（对话 / 命令…）在窗口之后也留作这一行，直到下一次发送。
    private var outcomeTrace: TraceItem? { session.router.traceOutcome.flatMap(IntentCopy.trace(for:)) }

    @ViewBuilder private var traceRow: some View {
        let outcome = outcomeTrace
        ZStack(alignment: .leading) {
            // The row keeps its 44 pt when there is nothing to say: an empty ZStack collapsed to 0, and clearing the trace on blur
            // (`router.inputCleared`) dropped the whole Stage 40 pt one frame before the keyboard started down (measured, doc 32).
            Color.clear.frame(height: HomeMetrics.traceHeight)
            if let t = outcome ?? stage.trace {
                let showsChange = outcome != nil && session.router.changeOpen
                HStack(spacing: 0) {
                    traceButton(t, trailingAction: showsChange || session.voiceUndo?.id == t.entryID)
                    if showsChange {
                        ShButton(V4.home("intent.change"), variant: .outline, size: .sm) { HiHaptics.selection(); stage.changeMenuOpen.toggle() }
                            .accessibilityIdentifier("home.change")
                            .shDropdownMenu(isPresented: Bindable(stage).changeMenuOpen, anchor: .trigger, align: .end) {
                                ForEach(session.router.changeChoices) { c in
                                    ShDropdownMenuItem(icon: IntentCopy.icon(c), title: IntentCopy.label(c), checked: session.router.outcome.map { c == ModeChoice(mode: $0.mode, place: $0.place) } ?? false) {
                                        session.changeMode(to: c)
                                    }
                                        .accessibilityIdentifier("mode." + c.id)
                                }
                            }
                            .padding(.trailing, HomeMetrics.contentInset - 12)
                            .transition(.opacity)
                    } else if let u = session.voiceUndo, u.id == t.entryID {      // 按住松手保存的语音：5 秒内就地撤销
                        ShButton(V4.home("toast.undo"), variant: .outline, size: .sm) { HiHaptics.selection(); session.undoVoice() }
                            .padding(.trailing, HomeMetrics.contentInset - 12)
                            .transition(.opacity)
                    }
                }
                .motion(Motion.td.easeInOut(Motion.td.quick), value: session.voiceUndo)
                .motion(Motion.td.easeInOut(Motion.td.quick), value: showsChange)
                .id(t.id)
                    .transition(.blurFade(blur: Motion.td.blur2, dy: Motion.td.d4))
            }
        }
        .frame(maxWidth: .infinity, minHeight: HomeMetrics.traceHeight, alignment: .leading)
        .motion(Motion.td.easeInOut(Motion.td.quick), value: (outcome ?? stage.trace)?.id)
        // 一个原因、一次淡出：录音、批准占着 Stage、或输入了第一个字符；其余时间（含输入框有焦点）保持 1.0。
        .opacity(traceHidden ? 0 : 1)
        .allowsHitTesting(!traceHidden)
        .accessibilityHidden(traceHidden)
        .motion(Motion.td.easeInOut(Motion.td.quick), value: traceHidden)
    }

    private func traceButton(_ t: TraceItem, trailingAction: Bool) -> some View {
        // 前导 16 pt 的种类图标；`ask` 没有图标；`check` 只在 keptPulse 期间出现。
        let glyph: LucideIcon? = stage.keptPulse == t.id ? .check : (t.glyph == .ask ? nil : TraceGlyphIcon.icon(t.glyph))
        let text = V4.render(t.text)
        return ShButton(variant: .ghost, size: .sm, action: { openTrace(t) }) {
            HStack(spacing: 8) {
                if let glyph { MorphIcon(glyph, size: 16).foregroundStyle(Color.sh.mutedForeground).accessibilityHidden(true) }
                Text(text).hiType(.callout, script: .of(text)).foregroundStyle(Color.sh.mutedForeground)
                    .lineLimit(dts >= .accessibility1 ? 2 : 1).truncationMode(.tail).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, HomeMetrics.contentInset - 12)
        .padding(.trailing, trailingAction ? 0 : HomeMetrics.contentInset - 12)
        .accessibilityLabel(V4.home("trace.a11y", text))
    }

    private func openTrace(_ t: TraceItem) {
        HiHaptics.selection()
        if t.mergedIDs.count > 1 { stage.open(.peekList(ids: t.mergedIDs)) }
        else if let id = t.entryID { stage.open(.peek(entryID: id)) }
    }

    // MARK: 抽屉

    private var drawerPresented: Binding<Bool> {
        Binding(get: { stage.topDrawer != nil }, set: { if !$0 { stage.closeAllDrawers() } })
    }

    @ViewBuilder private var drawerHost: some View {
        let d = stage.topDrawer ?? lastDrawer
        VStack(spacing: 0) {
            if stage.drawers.count > 1 {
                HStack {
                    ShButton(icon: .chevronLeft, variant: .ghost, size: .iconSm) { stage.closeDrawer() }.accessibilityLabel(V4.home("drawer.back"))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
            }
            ScrollView {
                Group {
                    switch d {
                    case .peek(let id)?: EntryPeekDrawer(session: session, entryID: id)
                    case .peekList(let ids)?: PeekList(session: session, ids: ids)
                    case .source(let a, let i)?: SourceDrawerContent(session: session, askID: a, index: i)
                    case .sent(let a)?: SentDrawerContent(session: session, askID: a)
                    case .record(let id)?: RecordPeek(session: session, id: id, history: history)
                    case nil: Color.clear
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        }
        .previewCard(session: session)
        .hiLanguage()
        .onChange(of: stage.topDrawer) { _, new in if let new { lastDrawer = new } }
        .onAppear { lastDrawer = stage.topDrawer }
    }

    // MARK: 高风险批准的确认框（VoiceOver / 切换控制）

    private var confirmBinding: Binding<Bool> {
        Binding(get: { stage.confirmApproval != nil }, set: { if !$0 { stage.confirmApproval = nil } })
    }
    private var confirmTitle: String {
        if case .approval(let a) = stage.occupant { return a.sentence }
        return V4.home("approve")
    }
    private func confirmApprove() {
        guard let id = stage.confirmApproval else { return }
        stage.confirmApproval = nil
        HiHaptics.success()
        Task { await session.decide(id, allow: true); driver.decided(id) }
    }

    // MARK: 路由（WP0 契约：`.peek .ask .note(jumpTo:)`）

    private func consumeRoute() {
        guard let r = session.route else { return }
        switch r {
        case .peek(let id): stage.open(.peek(entryID: id)); session.routeHandled()
        case .note(let id): stage.open(.peek(entryID: id)); session.routeHandled()
        case .ask(let q):
            driver.userSent(pulse: false)
            session.ask(q)
            session.routeHandled()
        default: break
        }
    }

    #if DEBUG
    /// `-HiDrawer peek:<id|last> | source:<n> | sent`（`marker:<n>` 由 `AnswerStage` 处理）。
    private func applyLaunchDrawer() async {
        guard let l = DebugScenes.launch.drawer else { return }
        try? await Task.sleep(for: .milliseconds(900))
        switch l.kind {
        case "peek":
            if let a = l.arg, a != "last" { stage.open(.peek(entryID: a)) }
            else if let t = stage.trace {
                if t.mergedIDs.count > 1 { stage.open(.peekList(ids: t.mergedIDs)) } else if let id = t.entryID { stage.open(.peek(entryID: id)) }
            }
        case "source":
            if let id = stage.currentAskID { stage.open(.source(askID: id, index: max(0, (Int(l.arg ?? "1") ?? 1) - 1))) }
        case "sent":
            if let id = stage.currentAskID { stage.open(.sent(askID: id)) }
        default: break
        }
    }
    #endif
}

extension StageOccupant {
    var isRecording: Bool { if case .recording = self { true } else { false } }
    var isApproval: Bool { if case .approval = self { true } else { false } }
}

// MARK: - 引用预览卡（整页层，不被 Stage 滚动区裁切）

private struct PreviewCardModifier: ViewModifier {
    let session: NoteSession
    private var stage: StageState { session.stage }

    func body(content: Content) -> some View {
        content.shHoverCard(isPresented: Binding(get: { stage.preview != nil }, set: { if !$0 { stage.preview = nil } }),
                            anchorID: HiFlowText.anchorID(stage.preview?.occurrence ?? 0)) {
            if let p = stage.preview {
                MarkerPreviewContent(info: p.info) {
                    stage.preview = nil
                    stage.open(.source(askID: p.askID, index: p.index))
                }
            }
        }
    }
}

extension View {
    func previewCard(session: NoteSession) -> some View { modifier(PreviewCardModifier(session: session)) }
}

// MARK: - 合并回执的列表

struct PeekList: View {
    let session: NoteSession
    let ids: [String]
    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 8) {
            ShDrawerHeader { ShDrawerTitle(V4.home("trace.kept.n", ids.count)) }.padding(.horizontal, -16)
            ShItemGroup(spacing: 4) {
                ForEach(ids, id: \.self) { id in
                    let t = session.entry(id).flatMap { TraceMaker.item(for: $0, session: session) }
                    ShItem(size: .xs, action: { session.stage.open(.peek(entryID: id)) }) {
                        ShItemMedia(.icon(t.map { TraceGlyphIcon.icon($0.glyph) } ?? .penLine))
                        ShItemContent { ShItemTitle(t.map { V4.render($0.text) } ?? id) }
                        ShItemActions { Text(verbatim: (t?.at ?? Date()).formatted(.dateTime.hour().minute().locale(.hi))).hiType(.meta).foregroundStyle(Color.sh.mutedForeground) }
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 16)
    }
}

/// Trace 行的种类图标：Lucide 名（`message-circle`）-> 图标。`LucideIcon.all` 的键是 Swift 名（`hi`、`audioLines`），不能直接拿 Trace 的 Lucide 名去查。
enum TraceGlyphIcon {
    private static let byLucideName: [String: LucideIcon] = Dictionary(LucideIcon.all.values.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })

    /// 目录里没有的名字退回 `pen-line`。
    static func icon(_ g: TraceGlyph) -> LucideIcon { byLucideName[g.lucideName] ?? .penLine }
}
