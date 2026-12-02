import HiCore
import HiDesign
import SwiftUI
import UIKit

/// UX v3 §5：输入区（静止 120 pt）。意图行 / 斜杠命令 + 输入框 + mic + `+`；聆听模式与 `+` 菜单叠在上方（不参与布局）。
/// 通过 `NoteSession` 读写（见 docs/design/ux-v3/20-contract.md §6）。
///
/// 几何（428 x 926，规格 §3.1，相对输入区顶 y=772）：输入框 y 8..56 + 发丝线 y 56；mic 52 pt 在 x 352..404、y 0..52；
/// `+` 44 x 44 在 x 24..68、y 64..108。输入框长到 6 行时输入区向上长（线程视口随之变小）。
struct ComposerZone: View {
    let session: NoteSession

    init(session: NoteSession) { self.session = session }

    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.conversationReduceMotion) private var reduce

    private var voice: VoiceRecorder { session.model.voice }
    private var capture: CaptureState { session.capture }
    private var listening: Bool { capture != .idle }
    private var ax: Bool { dts >= .accessibility2 }
    private var margin: CGFloat { ConversationTokens.sideMargin(dts) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !listening { above.transition(ConversationMotion.transition(.intentLine, reduceMotion: reduce)) }
            if ax { compactBody } else { regularBody }
        }
        .padding(.horizontal, margin)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, minHeight: ConversationTokens.composerZoneHeight, alignment: .topLeading)
        .conversationAnimation(.intentLine, value: showsIntent)
        .conversationAnimation(.intentLine, value: slashRows.count)
        // 聆听模式（压暗页面 + 大字区）与 `+` 菜单叠在输入区上方。
        .overlay(alignment: .top) { listeningLayer }
        .overlay(alignment: .top) { attachLayer }
        .overlay(alignment: .topLeading) { liftGhost }
        .attachPickers(session)
        .onAppear {
            session.warmUpHandler = { [weak session] in session?.model.voice.warmUp() }
            session.cancelWarmUpHandler = { [weak session] in session?.model.voice.cancelWarmUp() }
        }
        .onChange(of: focused) { _, f in session.isComposerFocused = f }
        .onChange(of: session.focusRequest) { _, _ in focused = true }
        .onChange(of: session.isAttachMenuOpen) { _, open in if open { focused = false } }
        .onChange(of: listening) { _, on in if on { focused = false; session.isAttachMenuOpen = false } }
        .onChange(of: session.draft) { _, _ in session.updatePredictedIntent() }
    }

    // MARK: 行上方：斜杠命令、待发送附件、意图行

    private var showsIntent: Bool { !session.trimmedDraft.isEmpty && !session.draft.hasPrefix("/") }
    private var slashRows: [SlashCommand] {
        session.draft.hasPrefix("/") ? Array(OnboardingCommands.matching(session.draft).prefix(5)) : []
    }

    @ViewBuilder private var above: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !slashRows.isEmpty {
                ForEach(slashRows) { cmd in
                    Button { runSlash(cmd) } label: {
                        Text(verbatim: cmd.title).conversationText(.you, ink: 1.0).lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: ConversationTokens.minHit, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(V3.format("slash.row", .composer, cmd.title))
                }
                Text(verbatim: V3.composer("slash.hint")).conversationText(.caption).padding(.bottom, 8)
            }
            if !session.attachments.isEmpty { attachments }
            if showsIntent {
                IntentLine(options: SendIntent.allCases.map { i in
                               IntentLine.Option(id: i.rawValue, title: V3.composer(i.labelKey),
                                                 accessibilityLabel: V3.format(i.id == session.intent.id ? "a11y.sendas.sel" : "a11y.sendas", .composer, V3.composer(i.labelKey)))
                           },
                           selected: session.intent.rawValue, groupLabel: V3.composer("intent.label")) { id in
                    if let i = SendIntent(rawValue: id) { ConversationHaptics.light(); session.selectIntent(i) }
                }
                .transition(ConversationMotion.transition(.intentLine, reduceMotion: reduce))
            }
        }
    }

    /// 待发送的附件：一行行文字 + `x`（不是 chip、没有底）。
    private var attachments: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 0) {
            ForEach(session.attachments) { a in
                Button { session.removeAttachment(a.id) } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: a.title).conversationText(.you).lineLimit(1)
                        Icon(.x, size: 14).foregroundStyle(Color.sh.mutedForeground)
                    }
                    .frame(minHeight: ConversationTokens.minHit, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(V3.format("attach.remove", .composer, a.title))
            }
        }
    }

    private func runSlash(_ cmd: SlashCommand) {
        ConversationHaptics.light()
        let event = OnboardingCommands.run(cmd)
        session.clearDraft()
        if event != nil { session.refreshToday() }
        if case .archive = cmd.action { session.navigate(.tab(.settings)) }
    }

    // MARK: 本体（常规 / AX2+）

    private var regularBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 12) {
                fieldOrListening.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                mic.frame(width: ConversationTokens.micDiameter, height: ConversationTokens.micDiameter)
                    .padding(.bottom, 4)
            }
            Rectangle().fill(Color.sh.border).frame(height: ConversationTokens.hairline)
            HStack(spacing: 0) {
                plus
                Spacer(minLength: 0)
            }
            .padding(.top, 7)
            .padding(.bottom, 12)
            .opacity(listening ? 0 : 1)
            .allowsHitTesting(!listening)
        }
    }

    /// AX2+：输入框在上；mic 64 pt 在下一整行，`+` 同行（§9.1）。
    private var compactBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            fieldOrListening.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            Rectangle().fill(Color.sh.border).frame(height: ConversationTokens.hairline)
            HStack(spacing: 12) {
                plus.opacity(listening ? 0 : 1).allowsHitTesting(!listening)
                Spacer(minLength: 0)
                mic.frame(width: 64, height: 64)
            }
            .padding(.bottom, 12)
        }
    }

    private var fieldOrListening: some View {
        ZStack(alignment: .leading) {
            ComposerField(text: Bindable(session).draft, placeholder: placeholder, a11yLabel: V3.composer("a11y.field"),
                          returnSends: session.model.settings.enterKeySaves, focus: $focused) { session.sendWithLift() }
                .fixedSize(horizontal: false, vertical: true)
                .opacity(listening ? 0 : 1)
                .allowsHitTesting(!listening)
            listeningRow.opacity(listening ? 1 : 0).allowsHitTesting(listening)
        }
        .conversationAnimation(.listeningBloom, value: listening)
    }

    private var placeholder: String { V3.composer(session.isFixture ? "composer.ph" : (session.composer.hintKey ?? "composer.ph")) }

    // MARK: mic / plus

    private var glyph: MicButton.Glyph {
        switch capture {
        case .recording(locked: true), .showAndTell: .stop
        case .idle: session.canSend ? .send : .mic
        default: .mic
        }
    }

    private var held: Bool {
        switch capture { case .pressing, .recording(locked: false): true; default: false }
    }

    private var mic: some View {
        MicButton(glyph: glyph, held: held, diameter: ax ? 64 : ConversationTokens.micDiameter,
                  label: V3.composer(glyph == .stop ? "a11y.stop" : (glyph == .send ? "a11y.send" : "a11y.mic")),
                  onTouchDown: { session.micTouchDown() },
                  onTouchUp: { session.micTouchUp() },
                  onTouchCancelled: { session.micTouchCancelled() },
                  onSend: { session.sendWithLift() },
                  onActivate: activateMic)
            .accessibilitySortPriority(790)
    }

    /// VoiceOver 默认动作：发送 / 停止 / 轻点锁定开始。
    private func activateMic() {
        switch glyph {
        case .send: session.sendWithLift()
        case .stop: session.micDone()
        case .mic: session.micTouchDown(); session.micTouchUp()
        }
    }

    private var plus: some View {
        Button {
            ConversationHaptics.light()
            ConversationMotion.perform(.attachMenu) { session.isAttachMenuOpen.toggle() }
        } label: {
            MorphIcon(session.isAttachMenuOpen ? .x : .plus, size: 22)
                .foregroundStyle(Color.sh.foreground.opacity(ConversationTokens.Ink.secondaryAction))
                .frame(width: ConversationTokens.plusHit, height: ConversationTokens.plusHit, alignment: .center)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(V3.composer(session.isAttachMenuOpen ? "a11y.plus.close" : "a11y.plus"))
        .accessibilitySortPriority(780)
    }

    // MARK: 聆听：输入区这一行 = 计时 + Discard / Done（只在锁定态）

    @ViewBuilder private var listeningRow: some View {
        let locked = capture == .recording(locked: true)
        let layout = ax ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 20))
        layout {
            if capture == .showAndTell {
                Text(verbatim: V3.composer("attach.tell")).conversationText(.action)
            }
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(verbatim: Self.clock(session.recordingElapsed(at: ctx.date)))
                    .conversationText(.mono)
                    .accessibilityLabel(V3.format("a11y.elapsed", .composer, Self.clock(session.recordingElapsed(at: ctx.date))))
            }
            if !ax { Spacer(minLength: 0) }
            if locked {
                TextAction(V3.composer("listen.discard"), secondary: true) { session.micDiscard() }
                TextAction(V3.composer("listen.done")) { session.micDone() }
            }
        }
        .padding(.trailing, 4)
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: 叠层

    /// 聆听：压暗页面 + 大字区（高度 = 容器的 56%，底边贴输入区顶）。
    @ViewBuilder private var listeningLayer: some View {
        if listening {
            ZStack(alignment: .bottom) {
                if session.composer.drawsScrims { PageScrim(opacity: 1 - ConversationTokens.Ink.frozenThread) }
                ListeningMode(session: session)
                    .frame(height: Self.screenHeight * 0.56)
            }
            .frame(height: Self.screenHeight)
            .offset(y: -(Self.screenHeight + 16))       // 比输入区顶再高 16 pt：按住时 76 pt 的 mic 向上溢出，不被压暗层盖住
            .transition(.opacity)
            .conversationAnimation(.listeningBloom, value: listening)
        }
    }

    @ViewBuilder private var attachLayer: some View {
        if session.isAttachMenuOpen && !listening {
            ZStack(alignment: .bottom) {
                if session.composer.drawsScrims { PageScrim(opacity: 1 - ConversationTokens.Ink.dimmedThread) }
                Color.clear.frame(height: Self.screenHeight).contentShape(Rectangle())
                    .onTapGesture { ConversationMotion.perform(.attachMenu) { session.isAttachMenuOpen = false } }
                AttachMenu(rows: AttachVerb.allCases.map { v in
                               AttachMenu.Row(id: v.rawValue, icon: icon(v), title: V3.composer(v.labelKey), enabled: !session.attachLimitReached || v == .tell)
                           },
                           footnote: session.attachLimitReached ? V3.composer("attach.limit") : nil,
                           onSelect: { id in if let v = AttachVerb(rawValue: id) { session.attach(v) } },
                           onDismiss: { ConversationMotion.perform(.attachMenu) { session.isAttachMenuOpen = false } })
            }
            .frame(height: Self.screenHeight)
            .offset(y: -Self.screenHeight)
            .transition(.opacity)
        }
    }

    /// 叠层高度（只需「足够高」，底边贴输入区顶）：取窗口高度。
    static var screenHeight: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.screen.bounds.height ?? 926
    }

    private func icon(_ v: AttachVerb) -> LucideIcon {
        switch v {
        case .photo: .image
        case .screenshot: .scan
        case .tell: .monitorPlay
        case .camera: .camera
        case .paste: .clipboardPaste
        case .link: .link
        }
    }

    @ViewBuilder private var liftGhost: some View {
        if let l = session.composer.lift {
            LiftGhost(lift: l) { session.composer.lift = nil }
                .id(l.id)
                .padding(.horizontal, margin)
                .padding(.top, 8)
                .allowsHitTesting(false)
        }
    }
}

/// 发送起飞（M2）：你的字从输入行升起 ~56 pt 并渐隐，把位置交给线程里真正的话轮。减弱动效：原地 150 ms 淡出，没有位移。
private struct LiftGhost: View {
    let lift: ComposerState.Lift
    let done: () -> Void
    @Environment(\.conversationReduceMotion) private var reduce
    @State private var progress: Double = 0

    var body: some View {
        Text(verbatim: lift.text)
            .conversationText(.composer, ink: 1.0)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, ConversationTokens.micDiameter + 12)
            .offset(y: reduce ? 0 : -56 * progress)
            .opacity(1 - progress)
            .task {
                #if DEBUG
                if let f = DebugScenes.pauseFraction("send-lift") { progress = f; return }      // 截运动中的画面：冻结在某个进度
                #endif
                withAnimation(ConversationMotion.animation(.sendLift, reduceMotion: reduce)) { progress = 1 }
                try? await Task.sleep(for: .milliseconds(reduce ? 200 : 520))
                done()
            }
            .accessibilityHidden(true)
    }
}
