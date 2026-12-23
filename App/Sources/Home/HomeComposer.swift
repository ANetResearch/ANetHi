import AVFoundation
import HiCore
import HiDesign
import HiIntent
import SwiftUI
import UIKit

/// 输入区（规格 3.2）：`ShInputGroup` = 左 `plus`、中输入框 / 录音电平、右主圆按钮。
/// 主圆按钮的中心在 mic / send / stop 之间不动（A12）：它贴着输入组的底边，输入框长高时中心不变。
/// ia-spec 3.5: beside `plus` the *Send to* chip (Note, Hi, each paired computer, *Pair a computer…*); a second chip *Project* when the
/// chosen computer offers its projects (contract 1.3). One button: with text it sends, empty while the answer runs it stops, otherwise
/// voice. The mode words, the long-press *send as* and the 5-second *Change* are gone; typed commands are still parsed by the router.
struct HomeComposer: View {
    let session: NoteSession
    let driver: StageDriver
    /// The software keyboard is up, derived by `HomeStage` from its geometry inside the keyboard's own animation (doc 32, motion a).
    /// The 8 pt gap reads this, never `focused`, so it moves with the keyboard.
    var keyboardUp = false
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
    /// A send that puts the keyboard away keeps the composer's two-row shape until the keyboard has landed (doc 32, motion a, rule 7).
    @State private var holdsShape = false
    @GestureState private var touching = false

    enum Glyph: Equatable { case mic, micOff, send, stop }

    private var stage: StageState { session.stage }
    private var capture: CaptureState { session.capture }
    private var recording: Bool { switch capture { case .recording, .showAndTell: true; default: false } }
    private var askBusy: Bool {
        if case .answer(let a) = stage.occupant { switch a.phase { case .thinking, .streaming: return true; default: return false } }
        return false
    }
    /// 展开（两行）：有东西可发（草稿、拼音组合中的字、附件）或在录音；收起 = 一行药丸 `[plus][placeholder][mic]`
    /// （harness 规格 10.1 项 5，round 5 修订见 doc 32 motion a）。
    /// Round 5 (doc 32, motion a), one thing at a time: focus only MOVES the pill up with the keyboard; it grows to two rows with the
    /// first character, marked (pinyin) or committed, or when an attachment makes Send available (the mode word says what Send will do).
    /// Growing in the keyboard's transaction drew the group's box at its end state at once; growing on focus ran on a second clock and
    /// the Stage jumped. The same rule holds for the way back: the shape never changes while the keyboard moves. A send that puts the
    /// keyboard away holds the shape until it has landed (`holdsShape`); a recording started with the keyboard up grows once it has
    /// landed (`ShKeyboard.isVisible` turns false on `didHide`), then with the composer's own spring.
    private var expanded: Bool {
        Self.expands(draft: session.draft, composing: session.isComposing, hasAttachments: !session.attachments.isEmpty,
                     recording: recording, keyboardVisible: ShKeyboard.shared.isVisible, holdsShape: holdsShape)
    }

    /// The rule above as a pure function (`HomeMotionTests`). Focus is deliberately not an input.
    static func expands(draft: String, composing: Bool, hasAttachments: Bool, recording: Bool, keyboardVisible: Bool,
                        holdsShape: Bool) -> Bool {
        if holdsShape { return true }
        if recording { return !keyboardVisible }
        return !draft.isEmpty || composing || hasAttachments
    }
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
        switch glyph { case .mic, .micOff: V4.tasks("composer.voice"); case .send: V4.tasks("composer.send"); case .stop: V4.tasks("composer.stop") }
    }

    private var placeholder: String { askBusy ? V4.home("composer.placeholder.ask") : V4.tasks("composer.placeholder") }
    private var compose: HomeCompose { .shared }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 8) {
            if let blocked = compose.attachmentsBlocked(session) {
                Text(blocked).hiType(.caption, script: .of(blocked)).foregroundStyle(Color.sh.mutedForeground)
                    .padding(.horizontal, 8)
                    .accessibilityIdentifier("home.attachments.blocked")
            }
            if !session.attachments.isEmpty { attachmentRow }
            ShInputGroup(radius: .xl, focused: focused, addon: expanded ? .blockEnd : .inline) {
                HStack(spacing: 0) {
                    plus
                    sendToChip
                }
            } middle: {
                projectChip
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
            // 三个菜单都挂在整个输入组上：向上开时落在输入区**上方**，不盖住正在写的字（挂在按钮上会压住文本行）。
            // 水平跟着各自的按钮：`+` 与模式词靠左（模式词菜单从模式词的左缘开始），长按发送靠右。
            .shDropdownMenu(isPresented: Bindable(session).isAttachMenuOpen, anchor: .trigger) { attachMenu }
            .shDropdownMenu(isPresented: Bindable(compose).targetMenuOpen, anchor: .trigger, align: .start, alignOffset: HomeMetrics.plusWidth) { targetMenu }
            .shDropdownMenu(isPresented: Bindable(compose).projectMenuOpen, anchor: .trigger, align: .start, alignOffset: HomeMetrics.plusWidth) { projectMenu }
        }
        // The expansion never coincides with a keyboard move (above), so its own native spring cannot fight the keyboard's animation.
        // Collapsing after a send that dismissed the keyboard, and growing for a recording started from the keyboard, run here too,
        // after the keyboard has landed.
        .motion(Motion.td.layout, value: expanded)
        .menuPanExclusion()
        .padding(.horizontal, HomeMetrics.chromeInset)
        .padding(.bottom, keyboardUp ? HomeMetrics.composerKeyboardGap : HomeMetrics.chromeInset)
        .attachPickers(session)
        .onAppear {
            session.warmUpHandler = { [weak session] in session?.model.voice.warmUp() }
            session.cancelWarmUpHandler = { [weak session] in session?.model.voice.cancelWarmUp() }
        }
        .onChange(of: focused) { _, f in session.isComposerFocused = f }
        .onChange(of: session.focusRequest) { _, _ in focused = true }
        .onChange(of: session.blurRequest) { _, _ in dismissKeyboard() }
        #if DEBUG
        // `MotionScenes` sends through the real path (doc 32 motion a, rule 7 evidence): a mode id ("note", "chat", ...).
        .onReceive(NotificationCenter.default.publisher(for: MotionScenes.send)) { n in
            if let id = n.object as? String, let m = IntentMode(rawValue: id) { send(ModeChoice(mode: m)) }
        }
        #endif
        .onChange(of: session.isAttachMenuOpen) { _, open in
            guard !open, refocusAfterMenu else { return }
            refocusAfterMenu = false
            if !menuChoseItem, !recording { focused = true }
            menuChoseItem = false
        }
        .onChange(of: session.draft) { _, _ in session.refreshModeWord() }
        .onChange(of: stage.occupant.identityKey) { _, _ in session.refreshModeWord() }
        .onChange(of: focused) { _, f in if !f, session.trimmedDraft.isEmpty, session.attachments.isEmpty { session.router.inputCleared() } }
        .task { session.refreshModeWord() }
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

    // MARK: Send to and Project (ia-spec 3.5)

    private var sendToChip: some View {
        let t = compose.target(session)
        let label = HomeCompose.label(t)
        return ShButton(variant: .ghost, size: .sm, action: { HiHaptics.selection(); compose.targetMenuOpen.toggle() }) {
            HStack(spacing: 4) {
                Text(label).hiType(.callout, strong: true, script: .of(label)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
                MorphIcon(compose.targetMenuOpen ? .chevronDown : .chevronUp, size: 16).foregroundStyle(Color.sh.mutedForeground).accessibilityHidden(true)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .opacity(recording ? 0 : 1)
        .allowsHitTesting(!recording)
        .accessibilityLabel(V4.tasks("composer.sendTo"))
        .accessibilityValue(label)
        .accessibilityIdentifier("home.sendTo")
    }

    @ViewBuilder private var projectChip: some View {
        if !compose.projects.isEmpty, case .computer = compose.target(session) {
            let name = compose.project?.name ?? V4.tasks("composer.project")
            ShButton(variant: .ghost, size: .sm, action: { HiHaptics.selection(); compose.projectMenuOpen.toggle() }) {
                HStack(spacing: 4) {
                    Text(name).hiType(.callout, strong: true, script: .of(name)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
                    MorphIcon(compose.projectMenuOpen ? .chevronDown : .chevronUp, size: 16).foregroundStyle(Color.sh.mutedForeground).accessibilityHidden(true)
                }
            }
            .accessibilityLabel(V4.tasks("composer.project"))
            .accessibilityValue(compose.project?.name ?? V4.tasks("place.noProject"))
            .accessibilityIdentifier("home.project")
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }

    @ViewBuilder private var targetMenu: some View {
        let current = compose.target(session)
        ShDropdownMenuItem(icon: .penLine, title: V4.tasks("composer.to.note"), checked: current == .note) { compose.choose(.note, session) }
            .accessibilityIdentifier("sendTo.note")
        ShDropdownMenuItem(icon: .hi, title: V4.tasks("composer.to.hi"), checked: current == .hi) { compose.choose(.hi, session) }
            .accessibilityIdentifier("sendTo.hi")
        let computers = SendTargets.computers(session)
        ForEach(computers, id: \.self) { c in
            ShDropdownMenuItem(icon: .laptop, title: c.computerName ?? "", checked: c == current) { compose.choose(c, session) }
        }
        if computers.isEmpty {
            ShDropdownMenuItem(icon: .plus, title: V4.tasks("composer.to.pair")) { compose.targetMenuOpen = false; session.menu.present(.pair) }
                .accessibilityIdentifier("sendTo.pair")
        }
    }

    @ViewBuilder private var projectMenu: some View {
        ShDropdownMenuItem(title: V4.tasks("place.noProject"), checked: compose.project == nil) { compose.project = nil }
        ForEach(compose.projects) { p in
            ShDropdownMenuItem(title: p.name, checked: p == compose.project) { compose.project = p }
        }
    }

    // MARK: 中：模式词（意图规格 9）

    /// 当前模式词与菜单：输入变化 250 ms 后由路由更新（规则立刻、Jev 就绪后换成 Jev）；还没有时用同步的规则判定补上。
    private var modeShown: ShownMode { session.router.shown ?? session.router.peek(session.contextInput()).shown }

    /// 幽灵 `ShButton(.sm)`、静音前景：说「按发送会发生什么」。点开 `ShDropdownMenu`（向上）列出全部模式（按概率），选 = 手选。
    private var modeWord: some View {
        let shown = modeShown
        let label = IntentCopy.label(shown.mode, place: shown.place)
        // 词后一个 16 pt 的 chevron：说明「点这里能换」（菜单向上开，所以朝上；开着时翻成朝下）。词换了只淡入淡出，chevron 不动。
        return ShButton(variant: .ghost, size: .sm, action: modeTapped) {
            HStack(spacing: 4) {
                ZStack(alignment: .leading) {
                    Text(label)
                        .hiType(.callout, strong: true)
                        .foregroundStyle(Color.sh.mutedForeground)
                        .lineLimit(1)
                        .id(label)
                        .transition(.opacity)
                }
                .motion(Motion.td.easeInOut(Motion.td.quick), value: label)
                MorphIcon(stage.modeMenuOpen ? .chevronDown : .chevronUp, size: 16)
                    .foregroundStyle(Color.sh.mutedForeground)
                    .accessibilityHidden(true)
            }
        }
        // 规格 10 项 3：Dynamic Type 到 accessibility1 为止（再大一行放不下 `+`、词与主按钮）；更大时词截断，菜单与 VoiceOver 仍给全名。
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityIdentifier("home.mode")
        .accessibilityLabel(label)
        .accessibilityHint(V4.home("a11y.mode.hint"))
        // Hidden while a send holds the shape: the draft is already gone, so the word would name the empty field's mode (measured:
        // "Remind" became "Chat" under the moving keyboard). It stays hidden through the collapse that follows (`!expanded`): turning it
        // back on there faded the empty field's mode in while the pill faded the row out.
        // A photo without words (round 6): Send is not offered and Hi asks on the Stage; a mode word would name a send that cannot happen.
        .opacity(recording || holdsShape || session.awaitsWords || (!expanded && !Self.debugNoHold) ? 0 : 1)
        .allowsHitTesting(!recording && !holdsShape && !session.awaitsWords)
        .accessibilityHidden(session.awaitsWords)
    }

    private func modeTapped() {
        HiHaptics.selection()
        stage.modeMenuOpen.toggle()
    }

    /// 三处菜单（模式词、长按发送、发送后的 Change）共用这一行：图标 + 词，固定次序，当前的打勾。
    /// 模式词菜单：选 = 手选（不发送）；长按发送菜单：选 = 手选并立刻发送。
    @ViewBuilder private func modeMenu(_ shown: ShownMode, sends: Bool = false) -> some View {
        ForEach(shown.choices) { c in
            ShDropdownMenuItem(icon: IntentCopy.icon(c), title: IntentCopy.label(c), checked: c == shown.current) {
                if sends { send(c) } else { session.chooseMode(c) }
            }
            .accessibilityIdentifier("mode." + c.id)
        }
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
                    .hiType(.callout, script: .latin).foregroundStyle(Color.sh.mutedForeground).monospacedDigit()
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(a11yLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home.primary")
        .accessibilityAction { activate() }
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
                    break      // ia-spec 3.2: no long-press *send as*; the Send to chip says where the message goes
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

    /// 发送：Stage 上完成的东西让位（A3 的原因 = 这次发送）；输入文字「飞」进 Trace（Input clear dissolve 13）。
    /// 先在 Stage 让位**之前**定下输入与模式（reply 要看到发送时 Stage 上的东西），再按判出的模式决定键盘去留。
    private func send(_ choice: ModeChoice?) {
        session.textHandle.commit()          // 组合态：先提交标记文本，再读草稿
        // ia-spec 3.5: the Send to chip decides, unless the caller chose a mode (debug scenes, Voice Control).
        if choice == nil {
            compose.syncPreferredAgent(session)
            switch compose.target(session) {
            case .note:
                sendRouted(ModeChoice(mode: .note)); return
            case .hi:
                if let proposal = compose.proposalIfNeeded(session) { compose.proposal = proposal; focused = false; return }
            case .computer(let id, let name, let inbox):
                if session.attachments.isEmpty {
                    let text = session.trimmedDraft
                    let t = SendTarget.computer(id: id, name: name, inbox: inbox)
                    if let taskID = ComputerStart.send(session, to: t, text: text, project: compose.project) {
                        ghost = text
                        session.clearDraft()
                        focused = false
                        HiHaptics.soft()
                        session.menu.openTask(taskID)
                    }
                    return
                }
                // With a photo or a file: the router's task path, drafted for this computer (`CommandHub.preferredAgent`). A computer
                // reached only over contract 1.3 takes text, so Send does nothing and the line above the composer says why.
                if compose.attachmentsBlocked(session) != nil { HiHaptics.error(); return }
                sendRouted(ModeChoice(mode: .task, place: .computer)); return
            }
        }
        sendRouted(choice)
    }

    /// The router's send (a note, Hi's answer, a task through the router).
    private func sendRouted(_ choice: ModeChoice?) {
        compose.proposal = nil
        guard let p = session.prepareSend(manual: choice) else { return }
        if !p.text.isEmpty { ghost = p.text }
        driver.userSent()
        // 对话继续（对话 / 回忆 / 回复）且发送前有焦点 = 键盘保持；记下 / 提醒 / 任务 / 操作 = 收起（规格 10 项 4）；回复审批 = 收起（下一步是点按）。
        let keeps = SendFocusPolicy.afterSend(mode: p.mode, wasFocused: focused, stage: p.input.context.stage.kind) == .keepKeyboard
        // The keyboard goes down and `perform` clears the draft one turn later: without the hold the composer collapsed on its own
        // spring while the keyboard moved (a second clock, the "ghost box" of doc 32). Hold the shape; collapse once it has landed.
        if !keeps, focused, expanded, !Self.debugNoHold { holdShapeUntilKeyboardHides() }
        focused = keeps
        Task { await session.perform(p) }
    }

    private func holdShapeUntilKeyboardHides() {
        holdsShape = true
        Task { @MainActor in
            _ = await ShKeyboard.shared.waitUntilHidden()
            holdsShape = false
        }
    }

    /// `-HiMotionNoHold 1` (Debug only): the behaviour before the round 5 review (no hold, mode word visible while collapsing), for the
    /// before/after recordings of doc 32 (motion a, rule 7).
    private static var debugNoHold: Bool {
        #if DEBUG
        DebugScenes.arg("-HiMotionNoHold") == "1"
        #else
        false
        #endif
    }
}

/// 发送后留在输入框原位的字：向上 12 pt、模糊 2、淡出（400 ms smooth-out），然后消失。减弱动效：只淡出 150 ms。
private struct GhostText: View {
    let text: String
    let done: () -> Void
    @State private var p: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        Text(text).hiType(.body, script: .of(text), field: true).foregroundStyle(Color.sh.foreground)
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
