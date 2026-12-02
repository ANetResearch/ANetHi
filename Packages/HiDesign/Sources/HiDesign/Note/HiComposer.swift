import SwiftUI

// MARK: - 模型

/// 主按钮（mic）手势语义（§5.4）：轻点 = 开始并**锁定**；按住 = 按住说话，松手结束；左滑取消，上滑锁定。
public enum HiMicGesture: Sendable, Equatable {
    case tap            // 轻点：idle → 开始并锁定；录音中 → 停止
    case holdBegan      // 按住 ≥0.28s：开始录音（未锁定）
    case holdEnded      // 未锁定时松手：结束并保存
    case slideCancel    // 左滑超过阈值后松手：取消
    case slideLock      // 上滑超过阈值：锁定（手还按着）
}

/// `+` 展开的 mono 动词行（§5.4）。
public enum PlusVerb: Sendable, CaseIterable {
    case photo, shot, tell, paste, camera
    /// `更多 /`：输入行首插入 `/` 打开确定性命令列表。
    case more
}

/// 剪贴板有链接/图片时输入行上方的 `粘贴 mp.weixin…` chip。
public struct PasteChipModel {
    public var title: String
    public var onTap: () -> Void
    public init(title: String, onTap: @escaping () -> Void) { self.title = title; self.onTap = onTap }
    public init(host: String, onTap: @escaping () -> Void) { self.init(title: hiL("Paste \(host)"), onTap: onTap) }
}

/// Hi 解析 chip（Things 式，如 `周五`）：可点掉，保存后成批注。
public struct ParseChip: Identifiable {
    public var id: String
    public var title: String
    public var onRemove: () -> Void
    public init(id: String, title: String, onRemove: @escaping () -> Void) { self.id = id; self.title = title; self.onRemove = onRemove }
}

/// 附件 chip `[shot.png ×]`。
public struct HiAttachment: Identifiable {
    public var id: String
    public var title: String
    public var icon: LucideIcon
    public var onRemove: () -> Void
    public init(id: String, title: String, icon: LucideIcon, onRemove: @escaping () -> Void) {
        self.id = id; self.title = title; self.icon = icon; self.onRemove = onRemove
    }
}

// MARK: - 电平条

/// 录音电平：Canvas + `TimelineView(.animation(minimumInterval: 1/20))`，仅录制中的那一条使用。
/// 减弱动效：静态电平条。
public struct HiLevelMeter: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var level: Float
    var live: Bool
    var tint: Color
    private static let count = 28
    private static let seed: [Float] = (0..<count).map { i in
        let x = Float(i)
        return 0.35 + 0.35 * abs(sin(x * 0.7)) * (0.5 + 0.5 * abs(cos(x * 0.31)))
    }
    @State private var history: [Float] = HiLevelMeter.seed.map { $0 * 0.6 }

    /// - Parameters:
    ///   - level: 0…1，宿主约每 50ms 更新一次。
    ///   - live: false 时暂停采样（静态条，如 Widget）。
    public init(level: Float, live: Bool = true, tint: Color = Color.sh.brand) {
        self.level = level; self.live = live; self.tint = tint
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduce || !live)) { ctx in
            Canvas { gc, size in
                let n = history.count
                let gap: CGFloat = 2
                let w = max(1.5, (size.width - gap * CGFloat(n - 1)) / CGFloat(n))
                for (i, v) in history.enumerated() {
                    let h = max(3, CGFloat(min(1, max(0, v))) * size.height)
                    let r = CGRect(x: CGFloat(i) * (w + gap), y: (size.height - h) / 2, width: w, height: h)
                    gc.fill(Path(roundedRect: r, cornerRadius: w / 2), with: .color(tint))
                }
            }
            .onChange(of: ctx.date) { _, _ in push() }
        }
        .frame(height: 24)
        .onAppear { if reduce { history = Self.seed.map { $0 * max(0.25, level) } } }
        .accessibilityHidden(true)
    }

    private func push() {
        var h = history
        h.removeFirst()
        let jitter = Float.random(in: 0.85...1.0)
        h.append(level * jitter)
        history = h
    }
}

/// 闪烁光标（1.5pt）：输入行的「光标」签名。减弱动效下静止。
struct HiCursor: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var on = true
    var body: some View {
        Rectangle().fill(Color.sh.foreground).frame(width: 1.5, height: 20)
            .opacity(reduce || on ? 1 : 0.1)
            .onAppear {
                guard !reduce else { return }
                // 光标闪烁是持续的环境动效（非转场），不属于 Motion 令牌；减弱动效下已静止（上面 guard）。
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) { on = false }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - 输入行

/// 输入行（§5.4）：固定在底部，无背景（仅顶部 12pt 渐隐遮罩）、无圆角框；横格线 + 光标 + 主按钮 + `+`。
public struct HiComposer: View {
    public enum Mode: Equatable, Sendable { case idle, typing, recording(locked: Bool), attach, showAndTell, search }

    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.hiEnterSaves) private var enterSaves
    @Binding var text: String
    @Binding var mode: Mode
    let level: Float
    let elapsed: TimeInterval
    let onMic: (HiMicGesture) -> Void
    let onSend: () -> Void
    let onAsk: () -> Void
    let onPlus: (PlusVerb) -> Void
    let pasteChip: PasteChipModel?
    let chips: [ParseChip]
    // 以下为带默认值的扩展入口
    let attachments: [HiAttachment]
    let attachLimitReached: Bool
    let showsAgentChip: Bool
    let onAgent: (() -> Void)?
    let transcript: String
    let statusText: String?
    let searchScope: String?
    let onScope: (() -> Void)?
    let onClose: (() -> Void)?

    @FocusState private var focused: Bool
    @State private var holdTask: Task<Void, Never>?
    @State private var holding = false
    @State private var cancelArmed = false
    @State private var lockedByDrag = false
    @State private var pressing = false
    @State private var suppressNewline = false

    public init(text: Binding<String>, mode: Binding<Mode>, level: Float, elapsed: TimeInterval,
                onMic: @escaping (HiMicGesture) -> Void, onSend: @escaping () -> Void, onAsk: @escaping () -> Void,
                onPlus: @escaping (PlusVerb) -> Void, pasteChip: PasteChipModel?, chips: [ParseChip],
                attachments: [HiAttachment] = [], attachLimitReached: Bool = false,
                showsAgentChip: Bool = false, onAgent: (() -> Void)? = nil,
                transcript: String = "", statusText: String? = nil,
                searchScope: String? = nil, onScope: (() -> Void)? = nil, onClose: (() -> Void)? = nil) {
        self._text = text; self._mode = mode; self.level = level; self.elapsed = elapsed
        self.onMic = onMic; self.onSend = onSend; self.onAsk = onAsk; self.onPlus = onPlus
        self.pasteChip = pasteChip; self.chips = chips
        self.attachments = attachments; self.attachLimitReached = attachLimitReached
        self.showsAgentChip = showsAgentChip; self.onAgent = onAgent
        self.transcript = transcript; self.statusText = statusText
        self.searchScope = searchScope; self.onScope = onScope; self.onClose = onClose
    }

    // MARK: 派生

    private var hasContent: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty }
    private var isRecording: Bool { if case .recording = mode { true } else { false } }
    private var isLocked: Bool { if case .recording(let l) = mode { l } else { false } }
    private var asksQuestion: Bool { let t = text.trimmingCharacters(in: .whitespaces); return t.hasSuffix("?") || t.hasSuffix("？") }

    private enum MainKind { case mic, send, stop, close }
    private var mainKind: MainKind {
        switch mode {
        case .idle: .mic
        case .typing: hasContent ? .send : .mic
        case .attach: hasContent ? .send : .mic
        case .recording: .mic            // 手势视图一直在，图标变形
        case .showAndTell: .stop
        case .search: .close
        }
    }
    private var mainIcon: LucideIcon {
        switch mode {
        case .recording(let locked): locked ? .stop : .audioLines
        case .showAndTell: .stop
        case .search: .x
        default: mainKind == .send ? .arrowUp : .mic
        }
    }
    private var mainLabel: String {
        switch mode {
        case .recording: hiL("Stop recording")
        case .showAndTell: hiL("Stop recording")
        case .search: hiL("Close search")
        default: mainKind == .send ? hiL("Save") : hiL("Start recording")
        }
    }

    // MARK: Body

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            accessory
            HiRuledLine()
            inputRow
                .background(alignment: .topLeading) { HiMarginRule() }     // 页边线接到最后一行
        }
        .background(Color.sh.background)
        .overlay(alignment: .top) {
            LinearGradient(colors: [Color.sh.background.opacity(0), Color.sh.background], startPoint: .top, endPoint: .bottom)
                .frame(height: 12).offset(y: -12).allowsHitTesting(false)
        }
        .animation(reduce ? nil : Motion.smooth, value: mode)
        .animation(reduce ? nil : Motion.smooth, value: hasContent)
        .onChange(of: text) { old, new in textChanged(old: old, new: new) }
        .onChange(of: mode) { _, m in if m == .search || m == .typing { focused = true } }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                // 仅书写时才有「↵ 换行」；搜索里 Return = 搜索，不加附件条，保证查询可见。
                if mode == .typing {
                    Button { insertNewline() } label: { Text(hiL("↵ New line")).hi(.margin) }
                    Spacer()
                }
            }
        }
    }

    // MARK: 行上方

    @ViewBuilder private var accessory: some View {
        switch mode {
        case .attach:
            chipRow {
                if attachLimitReached {
                    Text(hiL("10 at a time")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                }
                ForEach(PlusVerb.allCases, id: \.self) { verb in
                    HiChip(title(for: verb), icon: icon(for: verb), style: verb == .more ? .plain : .outline,
                           disabled: attachLimitReached && verb != .more) { onPlus(verb) }
                }
            }
            .transition(reduce ? .opacity : .blurFade(blur: 1, dy: 4))
        case .typing, .search:
            let hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if hasText || !chips.isEmpty || (mode == .search && searchScope != nil) {
                chipRow {
                    if mode == .search, let searchScope {
                        HiChip(hiL("Range") + " " + searchScope, trailingIcon: .penLine, style: .outline) { onScope?() }
                    }
                    if hasText {
                        HiChip(hiL("Ask Hi"), style: asksQuestion ? .primary : .outline) { onAsk() }
                        if showsAgentChip && mode != .search {
                            HiChip(hiL("Hand to agent"), icon: .bot) { onAgent?() }
                        }
                    }
                    ForEach(chips) { c in
                        HiChip(c.title, trailingIcon: .x) { c.onRemove() }
                    }
                }
                .transition(reduce ? .opacity : .blurFade(blur: 1, dy: 4))
            }
        case .idle:
            if let pasteChip {
                chipRow { HiChip(pasteChip.title, icon: .clipboard) { pasteChip.onTap() } }
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private func chipRow<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        if dts.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) { content() }
                .padding(.horizontal, HiNote.gutter).padding(.bottom, 4)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 8) { content() }.padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .contentMargins(.leading, HiNote.contentX, for: .scrollContent)
            .contentMargins(.trailing, HiNote.gutter, for: .scrollContent)
            .padding(.bottom, 2)
        }
    }

    private func title(for v: PlusVerb) -> String {
        switch v {
        case .photo: hiL("Photo")
        case .shot: hiL("Screenshot")
        case .tell: hiL("Show & Tell")
        case .paste: hiL("Paste")
        case .camera: hiL("Camera")
        case .more: hiL("More /")
        }
    }
    private func icon(for v: PlusVerb) -> LucideIcon? {
        switch v {
        case .photo: .image
        case .shot: .scan
        case .tell: .monitorPlay
        case .paste: .clipboard
        case .camera: .camera
        case .more: nil
        }
    }

    // MARK: 输入行本体

    private var inputRow: some View {
        HStack(alignment: .center, spacing: 0) {
            if !dts.isAccessibilitySize { rail }
            fieldArea
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, dts.isAccessibilitySize ? HiNote.gutter : 0)
            trailing
        }
        .frame(minHeight: 52)
    }

    @ViewBuilder private var rail: some View {
        ZStack(alignment: .trailing) {
            Color.clear.frame(width: HiNote.contentX, height: 1)
            switch mode {
            case .recording, .showAndTell:
                PulseDot(size: 8).padding(.trailing, HiNote.contentX - HiNote.railTrailingX)
            case .search:
                Icon(.search, size: 16).foregroundStyle(Color.sh.mutedForeground)
                    .padding(.trailing, HiNote.contentX - HiNote.railTrailingX)
            default: EmptyView()
            }
        }
        .frame(width: HiNote.contentX)
    }

    @ViewBuilder private var fieldArea: some View {
        switch mode {
        case .recording(let locked):
            recordingField(locked: locked)
        case .showAndTell:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(hiL("Show & Tell")).hi(.stamp).textCase(.uppercase)
                    Text(HiTimeFormat.clock(elapsed)).hi(.time).foregroundStyle(Color.sh.mutedForeground)
                }
                Text(statusText ?? hiL("Recording the screen")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
            }
            .accessibilityElement(children: .combine)
        default:
            VStack(alignment: .leading, spacing: 4) {
                if !attachments.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(attachments) { a in
                            HiChip(a.title, icon: a.icon, trailingIcon: .x) { a.onRemove() }
                        }
                    }
                }
                textField
            }
        }
    }

    private var textField: some View {
        TextField("", text: $text,
                  prompt: Text(mode == .search ? hiL("Search the note") : hiL("Write, or hold to talk"))
                      .foregroundStyle(Color.sh.mutedForeground),
                  axis: .vertical)
            .hi(.note)
            .foregroundStyle(Color.sh.foreground)
            .tint(Color.sh.foreground)
            .lineLimit(1...6)
            .focused($focused)
            .submitLabel(mode == .search ? .search : (enterSaves ? .send : .return))
            .onSubmit {
                if mode == .search { return }
                if enterSaves { send() } else { text += "\n"; focused = true }   // 回车 = 换行；保存用 ↑
            }
            .padding(.vertical, 8)
            .overlay(alignment: .leading) {
                if !focused && text.isEmpty && attachments.isEmpty && !dts.isAccessibilitySize {
                    HiCursor().offset(x: -3)
                }
            }
            .accessibilityLabel(mode == .search ? hiL("Search the note") : hiL("Write, or hold to talk"))
    }

    private func recordingField(locked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(HiTimeFormat.clock(elapsed)).hi(.time).foregroundStyle(Color.sh.foreground)
                HiLevelMeter(level: level)
                    .frame(maxWidth: dts.isAccessibilitySize ? 120 : 110)
                if !locked {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 3) { Icon(.chevronLeft, size: 10); Text(hiL("Slide left to cancel")) }
                        HStack(spacing: 3) { Icon(.arrowUp, size: 10); Text(hiL("Slide up to lock")) }
                    }
                    .hi(.margin).foregroundStyle(Color.sh.mutedForeground).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            if locked && !transcript.isEmpty {
                Text(transcript).hi(.margin).foregroundStyle(Color.sh.mutedForeground).lineLimit(2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hiL("Recording"))
        .accessibilityValue(HiTimeFormat.clock(elapsed))
        .accessibilityAddTraits(.updatesFrequently)
    }

    // MARK: 右侧按钮

    private var trailing: some View {
        HStack(spacing: 0) {
            mainButton
            if mode == .idle || mode == .typing || mode == .attach {
                Button {
                    HiHaptics.selection()
                    mode = mode == .attach ? (hasContent ? .typing : .idle) : .attach
                } label: {
                    MorphIcon(mode == .attach ? .x : .plus, size: 20)
                        .frame(width: HiNote.minHit, height: HiNote.minHit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.sh.foreground)
                .accessibilityLabel(mode == .attach ? hiL("Close attach menu") : hiL("Attach"))
                .transition(.opacity)
            }
        }
        .padding(.trailing, 4)
    }

    @ViewBuilder private var mainButton: some View {
        if mainKind == .send && mode != .search {
            Menu {
                Button(hiL("Save")) { send() }
                Button(hiL("Ask Hi")) { onAsk() }
                Button(hiL("Hand to agent")) { onAgent?() }
            } label: { mainGlyph } primaryAction: { send() }
                .menuIndicator(.hidden)
                .accessibilityLabel(mainLabel)
        } else if mainKind == .stop || mainKind == .close {
            Button {
                if mainKind == .close {
                    if let onClose { onClose() } else { mode = .idle; text = "" }
                } else { onMic(.tap) }
            } label: { mainGlyph }
                .buttonStyle(.plain)
                .accessibilityLabel(mainLabel)
        } else {
            mainGlyph
                .gesture(micGesture)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(mainLabel)
                .accessibilityAction { onMic(.tap) }
        }
    }

    private var mainGlyph: some View {
        MorphIcon(mainIcon, size: 22)
            .foregroundStyle(isRecording ? Color.sh.brand : Color.sh.foreground)
            .frame(width: HiNote.minHit, height: HiNote.minHit)
            .contentShape(Rectangle())
            .scaleEffect(pressing && !reduce ? 0.92 : 1)
    }

    private var micGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if !pressing {
                    pressing = true
                    if !isRecording {
                        holdTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(280))
                            guard !Task.isCancelled else { return }
                            holding = true
                            HiHaptics.impactMedium()
                            onMic(.holdBegan)
                        }
                    }
                }
                guard holding else { return }
                cancelArmed = v.translation.width < -80
                if !lockedByDrag, v.translation.height < -60, !cancelArmed {
                    lockedByDrag = true
                    HiHaptics.impactLight()
                    onMic(.slideLock)
                }
            }
            .onEnded { _ in
                holdTask?.cancel(); holdTask = nil
                if holding {
                    if cancelArmed { HiHaptics.warning(); onMic(.slideCancel) }
                    else if !lockedByDrag { onMic(.holdEnded) }
                } else {
                    onMic(.tap)
                }
                holding = false; cancelArmed = false; lockedByDrag = false; pressing = false
            }
    }

    // MARK: 文字

    private func send() {
        guard hasContent else { return }
        onSend()
    }

    private func insertNewline() {
        suppressNewline = true
        text += "\n"
    }

    /// 回车 = 保存；换行走 `↵ 换行` 或粘贴。组合态回车（中文输入法选字）不会产生 "\n"，故不会误触发。
    private func textChanged(old: String, new: String) {
        if mode == .idle, !new.isEmpty { mode = .typing }
        else if mode == .typing, new.isEmpty, attachments.isEmpty { mode = .idle }
        if suppressNewline { suppressNewline = false; return }
        if mode != .search, new.count == old.count + 1, new.hasSuffix("\n"), new.dropLast() == old[...] {
            text = String(new.dropLast())
            send()
        }
    }
}
