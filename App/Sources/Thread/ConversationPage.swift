import HiCore
import HiDesign
import SwiftUI

/// 便笺页（§3）：一页安静的对话。顶行（logo + 抽屉按钮）、线程（`ScrollView` + `LazyVStack`，底部锚定）、置顶的等待行、输入区。
/// 没有卡片、没有页眉栏、没有标签栏。Hi 最新的实质性一句是页面里最大的字。
struct ConversationPage: View {
    let session: NoteSession
    @State private var model: ThreadModel
    @State private var actions: ThreadActions
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.conversationReduceMotion) private var reduceMotion
    @State private var topID: String?

    init(session: NoteSession) {
        self.session = session
        let m = session.thread.model ?? ThreadModel(session: session)
        session.thread.model = m
        let a = session.thread.actions ?? ThreadActions(session: session)
        session.thread.actions = a
        _model = State(initialValue: m)
        _actions = State(initialValue: a)
    }

    private var state: ThreadState { session.thread }
    private var margin: CGFloat { ConversationTokens.sideMargin(dts) }
    private var listening: Bool { session.isListening }
    private var dimmed: Bool { session.isComposerFocused || session.isAttachMenuOpen }
    private var threadOpacity: Double {
        if listening { return ConversationTokens.Ink.frozenThread }
        return dimmed ? ConversationTokens.Ink.dimmedThread : 1
    }
    private var chromeHidden: Bool { listening || session.isComposerFocused }

    var body: some View {
        VStack(spacing: 0) {
            topRow
            thread
            pinned
            ComposerZone(session: session)
        }
        .conversationPaper()
        .environment(session)
        .environment(\.threadActions, actions)
        .environment(\.threadModel, model)
        .environment(\.threadViewportHeight, state.viewportHeight)
        .onChange(of: dts) { _, new in model.flatten = ConversationTokens.flattensAging(new) }
        .task { model.flatten = ConversationTokens.flattensAging(dts); model.rebuild() }
        .modifier(ThreadSheets(session: session))
        .task(id: model.highWaiting?.id) {
            if model.highWaiting != nil, !state.autoExpandedHigh {
                state.autoExpandedHigh = true
                withAnimation(ConversationMotion.animation(.waitingArrival, reduceMotion: reduceMotion)) { state.reviewOpen = true }
            }
        }
    }

    // MARK: 顶行

    private var topRow: some View {
        HStack(spacing: 0) {
            Icon(.smile, size: ConversationTokens.logoSize)
                .foregroundStyle(Color.sh.brand)
                .opacity(logoVisible ? 1 : 0)
                .animation(.linear(duration: 0.15), value: logoVisible)
                .accessibilityLabel(Text(verbatim: "Hi"))
            Spacer(minLength: 0)
            stripButton
        }
        .padding(.leading, margin)
        .padding(.trailing, 12)
        .frame(height: ConversationTokens.topRow)
    }

    private var logoVisible: Bool { !state.farFromBottom && !chromeHidden }

    private var stripButton: some View {
        Button { session.navigate(.openStrip) } label: {
            ZStack {
                // 一条细的边缘把手（不是侧栏图标）：2 x 22 pt 的墨线，贴右缘。
                Rectangle()
                    .fill(ConversationTokens.ink(ConversationTokens.Ink.secondaryAction, dark: scheme == .dark, highContrast: false))
                    .frame(width: 3, height: 28)
                    .frame(width: ConversationTokens.stripButtonHit, height: ConversationTokens.stripButtonHit, alignment: .trailing)
                    .padding(.trailing, -4)
            }
            .overlay(alignment: .topTrailing) {
                if session.showsStripDot { BrandDot().padding(.top, 8).padding(.trailing, 14).transition(.scale.combined(with: .opacity)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(chromeHidden ? 0 : 1)
        .animation(.linear(duration: 0.15), value: chromeHidden)
        .accessibilityLabel(Text(verbatim: V3.strip("strip.show")))
    }

    // MARK: 线程

    private var thread: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if session.hasMoreBefore { HistorySentinel(session: session, anchorID: { topID }, proxy: proxy) }
                    ForEach(model.items) { it in
                        ThreadRow(item: it)
                            .opacity(rowOpacity(it))
                            .animation(ConversationMotion.animation(.fade, reduceMotion: reduceMotion), value: threadOpacity)
                    }
                    Color.clear.frame(height: model.isEmptyPage ? 96 : 24).id("bottom")
                }
                .scrollTargetLayout()
                .frame(minHeight: state.viewportHeight, alignment: .bottomLeading)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.1) { ids in topID = ids.first }
            .onScrollGeometryChange(for: Bool.self) { g in g.contentOffset.y + g.contentInsets.top < 120 } action: { _, v in state.isNearTop = v }
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentSize.height - g.contentOffset.y - g.containerSize.height > g.containerSize.height * 1.5
            } action: { _, v in withAnimation(ConversationMotion.animation(.fade, reduceMotion: reduceMotion)) { state.farFromBottom = v } }
            .onScrollPhaseChange { _, phase in if phase == .interacting { state.hideTapReveal() } }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { state.viewportHeight = $0 }
            .allowsHitTesting(!listening)
            .overlay(alignment: .top) { fade(top: true) }
            .overlay(alignment: .bottom) { fade(top: false) }
            .overlay(alignment: .bottomTrailing) {
                if state.farFromBottom {
                    BackToNow { session.jumpToLatest() }
                        .padding(.trailing, margin).padding(.bottom, 8)
                }
            }
            .onChange(of: session.scrollRequest) { _, req in
                guard let req else { return }
                Task { @MainActor in
                    await Task.yield()
                    let target = req.id == "bottom" ? "bottom" : resolve(req.id)
                    if req.animated && !reduceMotion { withAnimation(Motion.smooth) { proxy.scrollTo(target, anchor: req.anchor) } }
                    else { proxy.scrollTo(target, anchor: req.anchor) }
                }
            }
            .onChange(of: model.items.last?.id) { _, _ in
                // 新话轮到达且你在底部附近：保持最新可见。
                if !state.farFromBottom, !state.isNearTop || model.items.count < 12 { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private func resolve(_ id: String) -> String {
        if model.items.contains(where: { $0.id == id }) { return id }
        if let m = model.items.first(where: { $0.entryID == id }) { return m.id }
        return id
    }

    private func rowOpacity(_ it: ThreadItem) -> Double {
        guard threadOpacity < 1 else { return 1 }
        // 输入时「更早的话轮」淡到 30%；最新两行保持（不让页面变空）。
        if listening {
            // 聆听时实时文字占据底部：问候（如 “What's on your mind?”）整行退场，免得与实时文字叠在一起。
            if case .hi(let b) = it.content, case .greeting = b.kind { return 0 }
            return threadOpacity
        }
        let tail = model.items.suffix(2).map(\.id)
        return tail.contains(it.id) ? 1 : threadOpacity
    }

    @ViewBuilder private func fade(top: Bool) -> some View {
        let h = top ? ConversationTokens.topFade : ConversationTokens.bottomFade
        Group {
            if reduceTransparency {
                Color.sh.background
            } else {
                LinearGradient(colors: [Color.sh.background, Color.sh.background.opacity(0)], startPoint: top ? .top : .bottom, endPoint: top ? .bottom : .top)
            }
        }
        .frame(height: reduceTransparency ? min(h, 8) : h)
        .allowsHitTesting(false)
    }

    // MARK: 置顶栈（等待行 / 等待条 / 审批块）

    @ViewBuilder private var pinned: some View {
        VStack(spacing: 0) {
            SessionLine(session: session)
            if state.reviewOpen, !model.waiting.isEmpty {
                ReviewPanel(model: model, session: session, actions: actions)
                    .transition(ConversationMotion.transition(.waitingArrival, reduceMotion: reduceMotion))
            } else if let high = model.highWaiting {
                WaitingBar(statement: ApprovalPresenter.statement(high), reviewTitle: V3.thread("wait.review")) {
                    withAnimation(ConversationMotion.animation(.waitingArrival, reduceMotion: reduceMotion)) { state.reviewOpen = true }
                }
                .transition(ConversationMotion.transition(.waitingArrival, reduceMotion: reduceMotion))
            } else if !model.waiting.isEmpty, state.farFromBottom {
                // 低风险：待办话轮就在底部；只有滚到远处时才钉一行 Review（单一入口，不重复）。
                WaitingLine(label: V3.format("wait.line", .thread, model.waiting.count), reviewTitle: V3.thread("wait.review")) {
                    withAnimation(ConversationMotion.animation(.waitingArrival, reduceMotion: reduceMotion)) { state.reviewOpen = true }
                }
                .padding(.horizontal, margin)
                .transition(ConversationMotion.transition(.waitingArrival, reduceMotion: reduceMotion))
            }
        }
        .animation(ConversationMotion.animation(.waitingArrival, reduceMotion: reduceMotion), value: model.waiting.map(\.id))
        .onChange(of: model.waiting.isEmpty) { _, empty in if empty { state.reviewOpen = false } }
    }
}

// MARK: - 等待行展开的审批块（真的那一个）

struct ReviewPanel: View {
    let model: ThreadModel
    let session: NoteSession
    let actions: ThreadActions
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.conversationReduceMotion) private var reduce

    private var hasHigh: Bool { model.highWaiting != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.sh.border).frame(height: ConversationTokens.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    ForEach(model.waiting, id: \.id) { a in
                        ApprovalBlock(content: ApprovalPresenter.content(a, role: a.isHigh ? .heroM : .hi),
                                      labels: a.isHigh ? .init(allow: V3.thread("appr.allow"), deny: V3.thread("appr.deny.high"), hold: V3.thread("appr.hold")) : ApprovalPresenter.labels(),
                                      busy: session.thread.busyApprovals.contains(a.id),
                                      onAllow: { actions.decide(a.id, allow: true, scope: .once) },
                                      onDeny: { actions.decide(a.id, allow: false, scope: .once) },
                                      onAssistiveAllow: { session.thread.confirmAlert = a })
                    }
                    if !hasHigh {
                        TextAction(V3.thread("wait.later"), secondary: true, underlined: false) {
                            withAnimation(ConversationMotion.animation(.waitingArrival, reduceMotion: reduce)) { session.thread.reviewOpen = false }
                        }
                    }
                }
                .padding(.horizontal, ConversationTokens.sideMargin(dts))
                .padding(.vertical, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: max(280, session.thread.viewportHeight * 0.7))
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .conversationPaper()
        .gesture(DragGesture(minimumDistance: 24).onEnded { v in
            if !hasHigh, v.translation.height > 48 { withAnimation(ConversationMotion.animation(.waitingArrival, reduceMotion: reduce)) { session.thread.reviewOpen = false } }
        })
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

// MARK: - 弹层（系统 sheet / alert 不受容器白名单限制）

struct ThreadSheets: ViewModifier {
    let session: NoteSession
    func body(content: Content) -> some View {
        @Bindable var st = session.thread
        content
            .sheet(item: $st.selectText) { r in
                TextSheet(title: V3.thread("menu.select"), text: r.text, selectable: true)
            }
            .sheet(item: $st.resultSheet) { r in
                TextSheet(title: V3.thread("task.open"), text: r.text, selectable: true)
            }
            .sheet(item: $st.citation) { c in
                CitationSheet(session: session, c: c)
            }
            .sheet(item: $st.editTask) { r in
                EditTaskSheet(session: session, req: r)
            }
            .fullScreenCover(item: $st.viewer) { v in
                MediaViewer(session: session, request: v)
            }
            .alert(
                st.confirmAlert.map { V3.format("appr.alert", .thread, $0.agent, ThreadMapper.lowercaseFirst($0.summary)) } ?? "",
                isPresented: Binding(get: { st.confirmAlert != nil }, set: { if !$0 { st.confirmAlert = nil } }),
                presenting: st.confirmAlert
            ) { a in
                Button(V3.thread("appr.allow")) { session.thread.actions?.decide(a.id, allow: true, scope: .once) }
                Button(V3.thread("wait.later"), role: .cancel) {}
            }
    }
}

/// 选择文字 / 结果全文：原生 sheet（medium），文字可选（页面内不开原生选择，避免和横向翻页争手势）。
struct TextSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let text: String
    let selectable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(verbatim: title).conversationText(.caption)
                Spacer()
                TextAction(V3.thread("wait.later"), secondary: true, underlined: false) { dismiss() }
            }
            ScrollView {
                Text(verbatim: text).conversationText(.hi, ink: 1)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(24)
        .conversationPaper()
        .presentationDetents([.medium, .large])
    }
}

struct CitationSheet: View {
    @Environment(\.dismiss) private var dismiss
    let session: NoteSession
    let c: ThreadState.CitationRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(verbatim: c.title).conversationText(.caption).lineLimit(1)
                Spacer()
                TextAction(V3.thread("wait.later"), secondary: true, underlined: false) { dismiss() }
            }
            ScrollView {
                let t = c.deleted ? V3.thread("cite.deleted") : c.text
                Text(verbatim: t)
                    .conversationText(ConversationRole.forHero(HeroStep.of(t, LanguageModel.shared.current)))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !c.deleted {
                TextAction(V3.thread("ask.show")) { dismiss(); session.jump(to: c.id) }
            }
        }
        .padding(24)
        .conversationPaper()
        .presentationDetents([.medium])
    }
}

struct EditTaskSheet: View {
    @Environment(\.dismiss) private var dismiss
    let session: NoteSession
    let req: ThreadState.EditTaskRequest
    @State private var text: String

    init(session: NoteSession, req: ThreadState.EditTaskRequest) {
        self.session = session; self.req = req
        _text = State(initialValue: req.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                TextAction(V3.thread("wait.later"), secondary: true, underlined: false) { dismiss() }
                Spacer()
                TextAction(V3.thread("task.edit.done")) {
                    session.hub?.setText(req.id, text.trimmingCharacters(in: .whitespacesAndNewlines))
                    session.refreshToday()
                    dismiss()
                }
            }
            TextField("", text: $text, axis: .vertical)
                .conversationText(.composer)
                .lineLimit(1...8)
            Spacer()
        }
        .padding(24)
        .conversationPaper()
        .presentationDetents([.medium])
    }
}

/// 缩略图查看器（轻点缩略图）：纸色底、图片、一个 `Close` 文字词。
struct MediaViewer: View {
    @Environment(\.dismiss) private var dismiss
    let session: NoteSession
    let request: ThreadState.ViewerRequest
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFit() }
                else { ThumbPlaceholderFill().frame(width: 240, height: 240) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            TextAction(V3.thread("viewer.close")) { dismiss() }.padding(.trailing, 24).padding(.top, 12)
        }
        .conversationPaper()
        .task {
            guard let p = request.path else { return }
            image = await ThumbCache.shared.load(url: session.store.vault.filesDirectory.appendingPathComponent(p), maxPixel: 2400)
        }
    }
}
