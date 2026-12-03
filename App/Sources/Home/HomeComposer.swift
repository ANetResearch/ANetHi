import AVFoundation
import HiCore
import HiDesign
import SwiftUI
import UIKit

/// 输入区（规格 3.2）：`ShInputGroup` = 左 `plus`、中输入框 / 录音电平、右主圆按钮。
/// 主圆按钮的中心在 mic / send / stop 之间不动（A12）：它贴着输入组的底边，输入框长高时中心不变。
struct HomeComposer: View {
    let session: NoteSession
    let driver: StageDriver
    @State private var focused = false
    @State private var ghost: String?
    @State private var down = false
    @State private var downGlyph: Glyph = .mic
    @State private var holdTimer: Task<Void, Never>?
    @State private var menuShownThisTouch = false
    /// `+` 在键盘弹起时先收键盘再开菜单：菜单没有选择就关闭时，焦点回到输入框（规格 10 项 2）。
    @State private var refocusAfterMenu = false
    @State private var menuChoseItem = false
    @State private var plusPending = false
    @GestureState private var touching = false

    enum Glyph: Equatable { case mic, micOff, send, stop }

    private var stage: StageState { session.stage }
    private var capture: CaptureState { session.capture }
    private var recording: Bool { switch capture { case .recording, .showAndTell: true; default: false } }
    private var askBusy: Bool {
        if case .answer(let a) = stage.occupant { switch a.phase { case .thinking, .streaming: return true; default: return false } }
        return false
    }
    /// 展开（两行）：有焦点、有草稿或在录音；收起 = 一行药丸 `[plus][placeholder][mic]`（规格 10.1 项 5）。
    private var expanded: Bool { focused || !session.draft.isEmpty || recording }
    private var micDenied: Bool { AVAudioApplication.shared.recordPermission == .denied }

    private var glyph: Glyph {
        if recording { return .stop }
        if session.canSend { return .send }
        if askBusy { return .stop }
        return micDenied ? .micOff : .mic
    }

    private var icon: LucideIcon {
        switch glyph { case .mic: .mic; case .micOff: .micOff; case .send: .arrowUp; case .stop: .stop }
    }

    private var a11yLabel: String {
        switch glyph { case .mic, .micOff: V4.home("a11y.primary.mic"); case .send: V4.home("a11y.primary.send"); case .stop: V4.home("a11y.primary.stop") }
    }

    private var placeholder: String { V4.home(askBusy ? "composer.placeholder.ask" : "composer.placeholder") }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 8) {
            if !session.attachments.isEmpty { attachmentRow }
            ShInputGroup(radius: .xl, focused: focused, addon: expanded ? .blockEnd : .inline) {
                plus
            } field: {
                ZStack(alignment: .leading) {
                    ShTextarea(text: Bindable(session).draft, placeholder: placeholder, lines: 1...5, focus: $focused,
                                isComposing: Bindable(session).isComposing, handle: session.textHandle)
                        .opacity(recording ? 0 : 1).allowsHitTesting(!recording)
                    if recording { recordingField }
                    if let g = ghost { GhostText(text: g) { ghost = nil }.padding(.horizontal, 8) }
                }
            } end: {
                primary
            }
            // 菜单挂在整个输入组上：向上开时落在输入区**上方**，不盖住正在写的字（而不是只在 `+` 上方、压在文本行上）。
            .shDropdownMenu(isPresented: Bindable(session).isAttachMenuOpen, anchor: .trigger) { attachMenu }
        }
        .menuPanExclusion()
        .padding(.horizontal, HomeMetrics.chromeInset)
        .padding(.bottom, focused ? 8 : HomeMetrics.chromeInset)
        .attachPickers(session)
        .onAppear {
            session.warmUpHandler = { [weak session] in session?.model.voice.warmUp() }
            session.cancelWarmUpHandler = { [weak session] in session?.model.voice.cancelWarmUp() }
        }
        .onChange(of: focused) { _, f in session.isComposerFocused = f }
        .onChange(of: session.focusRequest) { _, _ in focused = true }
        .onChange(of: session.blurRequest) { _, _ in dismissKeyboard() }
        .onChange(of: session.isAttachMenuOpen) { _, open in
            guard !open, refocusAfterMenu else { return }
            refocusAfterMenu = false
            if !menuChoseItem, !recording { focused = true }
            menuChoseItem = false
        }
        .onChange(of: session.draft) { _, _ in session.updatePredictedIntent() }
        .onChange(of: recording) { _, r in if r { focused = false; stage.attachMenuOpen = false } }
        .onChange(of: touching) { _, now in
            guard !now, down else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                if down { down = false; holdTimer?.cancel(); if downGlyph != .send, downGlyph != .stop || recording { session.micTouchCancelled() } }
            }
        }
    }

    // MARK: 左：plus / x

    private var plus: some View {
        let open = session.isAttachMenuOpen
        return ShButton(variant: .ghost, size: .iconLg, action: plusTapped) {
            MorphIcon(recording || open ? .x : .plus, size: 20)
        }
        .accessibilityLabel(V4.home(recording ? "a11y.discard" : (open ? "a11y.plus.close" : "a11y.plus")))
        .accessibilityIdentifier("home.plus")
        .disabled(askBusy && !recording)
    }

    @ViewBuilder private var attachMenu: some View {
        ForEach(AttachVerb.allCases) { v in
            ShDropdownMenuItem(icon: attachIcon(v), title: V4.home(attachKey(v))) { menuChoseItem = true; session.attach(v) }
        }
    }

    /// 点 `+`：录音中 = 丢弃；菜单开着 = 关；拼音组合中 = 键盘不动、菜单避开键盘向上开；键盘弹起 = 先收键盘，等键盘落下再开菜单，
    /// 这样菜单在输入区**上方**、不会压在键盘下面；其余直接开。
    private func plusTapped() {
        if recording { session.micDiscard(); return }
        HiHaptics.impactLight()
        if session.isAttachMenuOpen { session.isAttachMenuOpen = false; return }
        if plusPending { return }
        guard focused else { session.isAttachMenuOpen = true; return }
        // 拼音还在组合（候选没选）：不收键盘——收键盘会把 "ni hao" 这样的原始字母提交进草稿。
        // 菜单自己会避开键盘向上开（ShDropdownPlacement + ShKeyboard），组合态原样保留。
        if session.isComposing { session.isAttachMenuOpen = true; return }
        plusPending = true
        refocusAfterMenu = true; menuChoseItem = false
        dismissKeyboard()
        Task { @MainActor in
            _ = await ShKeyboard.shared.waitUntilHidden()
            plusPending = false
            session.isAttachMenuOpen = true
        }
    }

    /// 收起键盘：先提交标记文本（`unmarkText` + 发布），再放弃焦点（`ShTextView` 在标记文本上不会 resign）。
    private func dismissKeyboard() {
        session.textHandle.commit()
        focused = false
    }

    private func attachKey(_ v: AttachVerb) -> String { "attach." + (v == .screenshot ? "shot" : v.rawValue) }
    private func attachIcon(_ v: AttachVerb) -> LucideIcon {
        switch v { case .photo: .image; case .screenshot: .scan; case .tell: .monitorPlay; case .camera: .camera; case .paste: .clipboardPaste; case .link: .link }
    }

    // MARK: 中：录音电平

    private var recordingField: some View {
        HStack(spacing: 12) {
            TimelineView(.periodic(from: .now, by: 0.05)) { _ in
                HiBarcodeLevel(level: Double(session.recordingLevel))
            }
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(HomeFormat.clock(session.recordingElapsed(at: ctx.date)))
                    .font(.shMono(.sm, .medium)).foregroundStyle(Color.sh.mutedForeground).monospacedDigit()
            }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 56)
        .transition(.opacity)
    }

    // MARK: 右：主圆按钮

    private var primary: some View {
        ShButton(variant: .default, size: .iconLg, shape: .pill, action: {}) {
            MorphIcon(icon, size: 20, fillsStop: true)
        }
        .allowsHitTesting(false)
        .overlay {
            Color.clear.frame(width: 44, height: 44).contentShape(Rectangle())
                .gesture(touch)
        }
        .shDropdownMenu(isPresented: Bindable(stage).sendMenuOpen, anchor: .trigger) { sendMenu }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(a11yLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home.primary")
        .accessibilityAction { activate() }
        .accessibilityAction(named: V4.home("send.ask")) { if glyph == .send, session.attachments.isEmpty { send(.ask) } }
        .accessibilityAction(named: V4.home("send.keep")) { if glyph == .send { send(.keep) } }
    }

    private var touch: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, s, _ in s = true }
            .onChanged { _ in
                guard !down else { return }
                down = true; downGlyph = glyph; menuShownThisTouch = false
                switch downGlyph {
                case .mic, .micOff: session.micTouchDown()
                case .stop: if recording { session.micTouchDown() }
                case .send:
                    holdTimer?.cancel()
                    holdTimer = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        guard !Task.isCancelled, down else { return }
                        menuShownThisTouch = true
                        HiHaptics.impactLight()
                        stage.sendMenuOpen = true
                    }
                }
            }
            .onEnded { v in
                guard down else { return }
                down = false
                holdTimer?.cancel()
                switch downGlyph {
                case .mic, .micOff: session.micTouchUp()
                case .stop: if recording { session.micTouchUp() } else { driver.stopAsk() }
                case .send:
                    if !menuShownThisTouch, abs(v.translation.width) < 24, abs(v.translation.height) < 24 { send(nil) }
                }
            }
    }

    /// VoiceOver / Voice Control / 切换控制的默认动作。
    private func activate() {
        switch glyph {
        case .send: send(nil)
        case .stop: if recording { session.micDone() } else { driver.stopAsk() }
        case .mic, .micOff: session.micTouchDown(); session.micTouchUp()
        }
    }

    // MARK: 发送

    @ViewBuilder private var sendMenu: some View {
        ShDropdownMenuItem(icon: .penLine, title: V4.home("send.keep")) { send(.keep) }
        // 附件只能随 Keep 保存：有附件时不提供 Ask / Hand to agent（避免被悄悄改成 Keep）。
        if session.attachments.isEmpty {
            ShDropdownMenuItem(icon: .quote, title: V4.home("send.ask")) { send(.ask) }
        }
        // 任务：本机 agent 做，或发给电脑。意图路由（Jev）接上之后由它调用同一个 `startTask`；这里先让两条路径可以手动走通。
        if session.attachments.isEmpty {
            ShDropdownMenuItem(icon: .smartphone, title: V4.home("send.phone")) { sendTask(.phone) }
        }
        if session.attachments.isEmpty, session.isPaired || session.hub != nil {
            ShDropdownMenuItem(icon: .laptop, title: V4.home("send.hand")) { sendTask(.computer) }
        }
    }

    /// 草稿作为任务发出（`NoteSession.sendDraftAsTask`）：与 `send` 一样先让 Stage 上完成的东西让位，输入文字飞走。
    private func sendTask(_ place: TaskPlace) {
        stage.sendMenuOpen = false
        session.textHandle.commit()
        let text = session.trimmedDraft
        guard !text.isEmpty else { return }
        ghost = text
        driver.userSent()
        focused = false
        session.sendDraftAsTask(place)
    }

    /// 发送：Stage 上完成的东西让位（A3 的原因 = 这次发送）；输入文字「飞」进 Trace（Input clear dissolve 13）。
    private func send(_ intent: SendIntent?) {
        stage.sendMenuOpen = false
        session.textHandle.commit()          // 组合态：先提交标记文本，再读草稿
        guard session.canSend else { return }
        if let intent { session.selectIntent(intent) } else if !session.intentIsManual { session.updatePredictedIntent() }
        let text = session.trimmedDraft
        if !text.isEmpty { ghost = text }
        driver.userSent()
        // 对话继续（回答 / 回忆 / 回复）且发送前有焦点 = 键盘保持；记下 / 提醒 / 任务 / 操作 = 收起（规格 10 项 4）。
        let effective: SendIntent = session.attachments.isEmpty ? session.intent : .keep
        focused = SendFocusPolicy.keepsKeyboard(mode: effective.focusMode, wasFocused: focused)
        Task { await session.send() }
    }
}

/// 发送后留在输入框原位的字：向上 12 pt、模糊 2、淡出（400 ms smooth-out），然后消失。减弱动效：只淡出 150 ms。
private struct GhostText: View {
    let text: String
    let done: () -> Void
    @State private var p: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        Text(text).font(.custom("Geist-Regular", size: 17, relativeTo: .body)).foregroundStyle(Color.sh.foreground)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .offset(y: reduce ? 0 : -Motion.td.d12 * p)
            .blur(radius: reduce ? 0 : Motion.td.blur2 * p)
            .opacity(1 - p)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task {
                if let f = DebugHold.fraction("send-lift") { p = f; return }
                withAnimation(reduce ? Motion.td.smoothOut(Motion.td.quick) : Motion.td.smoothOut(Motion.td.slow)) { p = 1 }
                try? await Task.sleep(for: .milliseconds(reduce ? 160 : 420))
                done()
            }
    }
}

/// `-HiPause` 的读取（Release 恒为 nil）。
enum DebugHold {
    @MainActor static func fraction(_ name: String) -> Double? {
        #if DEBUG
        DebugScenes.pauseFraction(name)
        #else
        nil
        #endif
    }
}

// MARK: - 待发送附件

extension HomeComposer {
    /// 待发送的附件：`ShBadge(secondary)` + x（一行，不是 chip 墙）。
    @ViewBuilder var attachmentRow: some View {
        HStack(spacing: 8) {
            ForEach(session.attachments) { a in
                Button { session.removeAttachment(a.id) } label: {
                    HStack(spacing: 4) {
                        ShBadge(a.title, icon: a.icon, variant: .secondary)
                        Icon(.x, size: 12).foregroundStyle(Color.sh.mutedForeground)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(V4.home("a11y.attach.remove", a.title))
            }
            Spacer(minLength: 0)
        }
    }
}
