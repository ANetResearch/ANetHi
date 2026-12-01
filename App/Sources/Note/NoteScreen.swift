import HiCore
import HiDesign
import PhotosUI
import SwiftUI
import UIKit

/// 便笺主屏（design ux-v2 §3.2）：整个 App 就是这一页。无 NavigationStack / TabView；
/// 页眉 → 流（按日分段、sticky 折线）→ 待办夹 → 输入行。E1/E2 是 fullScreenCover，E4 是 sheet。
struct NoteScreen: View {
    @Environment(AppModel.self) private var model
    @State private var vm: NoteViewModel
    @Namespace private var ns
    @State private var pickerItems: [PhotosPickerItem] = []
    #if DEBUG
    private let debug: NoteDebug.Config?
    #endif

    init(model: AppModel, store: NoteStore) {
        _vm = State(initialValue: NoteViewModel(store: store, model: model))
        #if DEBUG
        debug = nil
        #endif
    }

    #if DEBUG
    init(model: AppModel, debug: NoteDebug.Config) {
        let v = NoteViewModel(store: debug.store, model: model)
        v.isFixture = true
        _vm = State(initialValue: v)
        self.debug = debug
    }
    #endif

    var body: some View {
        @Bindable var vm = vm
        ZStack(alignment: .top) {
            NoteStreamView()
            if vm.showCalendar {
                Color.clear.contentShape(Rectangle()).ignoresSafeArea().onTapGesture { vm.showCalendar = false }
                CalendarDropdown(rangeMode: false).padding(.top, 52).transition(.blurFade(blur: 2, dy: -6))
            }
            if vm.showCustomRange {
                Color.clear.contentShape(Rectangle()).ignoresSafeArea().onTapGesture { vm.showCustomRange = false }
                CalendarDropdown(rangeMode: true).padding(.top, 52).transition(.blurFade(blur: 2, dy: -6))
            }
        }
        .background(Color.sh.background)
        .environment(vm)
        .environment(\.noteNS, ns)
        .motion(Motion.smoothOut(), value: vm.showCalendar)
        .motion(Motion.smoothOut(), value: vm.showCustomRange)
        .task {
            await vm.start()
            // 冷启：懒加载估高会让初始贴底差一行。不用定时器猜——启动后 1.5 秒内，内容高度每变一次就重新贴底
            // （见 `.onScrollGeometryChange(contentSize)`）；读者一开始翻动就立即停止。
            var scripted = false
            #if DEBUG
            scripted = debug != nil || NoteDebug.arg("-HiLive") != nil
            #endif
            vm.requestScroll("bottom", anchor: .bottom, animated: false)
            if !scripted {
                vm.coldAnchoring = true
                Task { try? await Task.sleep(for: .milliseconds(1500)); vm.coldAnchoring = false }
            }
            // E4「启动时」= 弹出键盘：仅冷启一次，且不打断调试脚本。
            if model.settings.launchToKeyboard, !scripted { vm.focusComposer() }
            #if DEBUG
            if let debug { await debug.apply(vm) }
            else if let live = NoteDebug.arg("-HiLive") { await LiveScript.run(live, vm: vm) }
            #endif
        }
        .onChange(of: model.voice.isRecording) { _, _ in vm.voiceEnded() }
        .onChange(of: model.showTell.isRecording) { _, _ in vm.syncCapture() }
        .onChange(of: model.lastNotice) { _, n in if let n { vm.say(n); model.lastNotice = nil } }
        .onChange(of: model.lastError) { _, e in if let e { vm.say(e); model.lastError = nil } }
        .onChange(of: model.focusInputToken) { _, _ in vm.focusComposer() }
        .onChange(of: vm.text) { _, _ in vm.textChanged(); if vm.isSearching { vm.searchChanged() } }
        .onChange(of: vm.store.entries.count) { _, _ in vm.entriesChanged() }
        .photosPicker(isPresented: $vm.showPhotoPicker, selection: $pickerItems, maxSelectionCount: max(1, NoteStore.maxAttachments - vm.attachments.count),
                      matching: vm.photoFilterScreenshots ? .screenshots : .images)
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            let picked = items
            pickerItems = []
            Task { await loadPicked(picked) }
        }
        .fullScreenCover(item: $vm.editor) { t in
            EditorCover(target: t).modifier(ZoomDestination(id: t.id, ns: ns)).environment(vm)
        }
        .fullScreenCover(item: $vm.media) { t in
            MediaCover(target: t).modifier(ZoomDestination(id: t.id, ns: ns)).environment(vm)
        }
        .fullScreenCover(isPresented: $vm.showCamera) {
            CameraPicker { url in if let url { vm.addAttachment(.init(title: nL("Photo"), icon: .camera, value: .image(url))) } }.ignoresSafeArea()
        }
        .onReceive(NotificationCenter.default.publisher(for: HiRoutes.openArchiveNotification)) { _ in vm.showIndex = true }
        .sheet(isPresented: $vm.showIndex, onDismiss: { vm.refreshToday() }) {
            IndexView().presentationDetents([.medium, .large])
        }
        .confirmationDialog(nL("More"), isPresented: $vm.showMoreDialog, titleVisibility: .hidden) {
            Button(nL("Filter by type")) { vm.showFilters.toggle() }
            Button(nL("Jump to date")) { vm.openCalendar() }
            Button(nL("Export today")) { vm.exportToday(); presentShare(vm.shareText) }
            Button(nL("Open profile")) { vm.showIndex = true }
            Button(nL("Cancel"), role: .cancel) {}
        }
        .confirmationDialog(nL("Range"), isPresented: $vm.showRangeDialog, titleVisibility: .visible) {
            let ask = vm.rangeDialogAsk
            ForEach([RangePreset.today, .week, .lastMonth, .all], id: \.self) { p in
                Button(Self.title(p)) {
                    guard let ask, case .ask(let a) = ask.payload else { return }
                    vm.ask(a.question, range: vm.range(for: p))
                }
            }
            Button(nL("Cancel"), role: .cancel) {}
        }
        .confirmationDialog(nL("Range"), isPresented: $vm.showScopeDialog, titleVisibility: .visible) {
            ForEach([RangePreset.all, .today, .week, .lastMonth, .custom], id: \.self) { p in
                Button(Self.title(p)) { vm.setRange(p) }
            }
            Button(nL("Cancel"), role: .cancel) {}
        }
    }

    static func title(_ p: RangePreset) -> String {
        switch p {
        case .all: nL("All time")
        case .today: nL("Today")
        case .week: nL("This week")
        case .lastMonth: nL("Last month")
        case .custom: nL("Custom")
        }
    }

    private func loadPicked(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("pick-\(UUID().uuidString.prefix(8)).\(ext)")
            guard (try? data.write(to: url)) != nil else { continue }
            vm.addAttachment(.init(title: vm.photoFilterScreenshots ? nL("Screenshot") : nL("Photo"), icon: vm.photoFilterScreenshots ? .scan : .image, value: .image(url)))
        }
    }
}

struct ZoomDestination: ViewModifier {
    let id: String
    let ns: Namespace.ID
    func body(content: Content) -> some View { content.navigationTransition(.zoom(sourceID: id, in: ns)) }
}

@MainActor func presentShare(_ text: String?) {
    guard let text, !text.isEmpty,
          let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
          let root = scene.keyWindow?.rootViewController else { return }
    var top = root
    while let p = top.presentedViewController { top = p }
    top.present(UIActivityViewController(activityItems: [text], applicationActivities: nil), animated: true)
}

// MARK: - 流 + 页眉 + 底部（待办夹 / 输入行）

struct NoteStreamView: View {
    @Environment(NoteViewModel.self) private var vm
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        @Bindable var vm = vm
        let store = vm.store
        let sections = DaySection.build(store.entries)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if store.hasMoreBefore {
                        Color.clear.frame(height: 1).onAppear { Task { await store.loadEarlier() } }
                    }
                    ForEach(sections) { sec in
                        Color.clear.frame(height: 0).id("m_" + sec.id)
                        Section {
                            ForEach(sec.rows) { row in EntryRow(entry: row) }
                        } header: {
                            if let d = sec.day {
                                HiDayBreak(date: d.date, count: d.count, folded: d.folded, summary: d.folded ? NoteFormat.daySummary(d.counts) : nil) {
                                    if d.folded { Motion.animate(Motion.smooth) { store.setDay(d.date, expanded: true) } } else { vm.openCalendar() }
                                }
                            }
                        }
                    }
                    emptyState(sections)
                    if store.hasMoreAfter {
                        Color.clear.frame(height: 1).onAppear { Task { await store.loadLater() } }
                    }
                    Color.clear.frame(height: 10).id("bottom")
                }
                .padding(.top, 4)
            }
            // 页边线：一根，画在滚动视图（而非内容）背后——内容再短也贯穿到输入行，不随最后一行提前结束。
            .hiMarginRule()
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .refreshable { await store.loadEarlier() }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, _ in
                if vm.coldAnchoring { vm.requestScroll("bottom", anchor: .bottom, animated: false) }
            }
            .onScrollPhaseChange { _, new in if new == .interacting { vm.coldAnchoring = false } }
            .onScrollGeometryChange(for: Bool.self) { g in g.contentOffset.y + g.contentInsets.top > 6 } action: { _, v in vm.scrolled = v }
            .onScrollGeometryChange(for: Bool.self) { g in g.contentSize.height - g.contentOffset.y - g.containerSize.height > g.containerSize.height * 2 } action: { _, v in
                withAnimation(reduce ? nil : Motion.smoothOut()) { vm.farFromBottom = v }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                // 键盘出现：输入行上移，流内最后一条保持可见（除非读者正翻看远处）。
                if !vm.isSearching { vm.requestScroll("bottom", anchor: .bottom, animated: true) }
            }
            .onChange(of: vm.scrollRequest) { _, r in
                guard let r else { return }
                if r.animated { withAnimation(reduce ? nil : Motion.smoothOut(0.6)) { proxy.scrollTo(r.id, anchor: r.anchor) } }
                else { proxy.scrollTo(r.id, anchor: r.anchor) }
            }
            .safeAreaInset(edge: .top, spacing: 0) { NoteTopBar() }
            .safeAreaInset(edge: .bottom, spacing: 0) { NoteBottom() }
        }
    }

    @ViewBuilder private func emptyState(_ sections: [DaySection]) -> some View {
        let isEmpty = !sections.contains { !$0.rows.isEmpty }
        if vm.isSearching && !vm.trimmed.isEmpty && !vm.searchHasResults {
            VStack(alignment: .leading, spacing: 8) {
                Text(nF("Nothing for “%@”.", vm.trimmed)).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
            }
            .padding(.leading, HiNote.contentX).padding(.top, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if !vm.kinds.isEmpty && isEmpty {
            Text(nL("Nothing of this type")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                .padding(.leading, HiNote.contentX).padding(.top, 24)
        } else if vm.store.entries.isEmpty || sections.isEmpty {
            HiEmptyPage(nL("This page is empty. Say something and I’ll keep it.")).padding(.top, 16)
        }
    }
}

/// 页眉 + 过滤 chip。单独成 View：`scrolled` / 待办数 的变化只重算它，不重跑整条流的分日分组。
struct NoteTopBar: View {
    @Environment(NoteViewModel.self) private var vm
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        VStack(spacing: 0) {
            HiNoteHeader(pending: !vm.isFixture && model.commandCenter != nil ? vm.pending.count : max(vm.store.pendingCount, vm.pending.count),
                         searching: vm.isSearching, scrolled: vm.scrolled,
                         onLogo: { vm.jumpToLatest() },
                         onLogoLongPress: { vm.showIndex = true },
                         onPending: { Motion.animate(Motion.smooth) { vm.trayExpanded = true } },
                         onSearch: { vm.toggleSearch() },
                         onMore: { vm.showMoreDialog = true })
            if vm.showFilters || vm.isSearching { FilterChips().transition(.blurFade(blur: 1, dy: -4)) }
        }
        .background { if !vm.scrolled { Color.sh.background.ignoresSafeArea(edges: .top) } }
        .animation(reduce ? nil : Motion.smooth, value: vm.showFilters)
    }
}

/// 类型 chip 行：`全部 · 语音 · 截图 · 链接 · 任务 · 问答 · 钉住`。
struct FilterChips: View {
    @Environment(NoteViewModel.self) private var vm
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                HiChip(nL("All"), style: vm.kinds.isEmpty ? .primary : .outline) { vm.toggleKind(nil) }
                ForEach(Self.items, id: \.0) { k, title in
                    HiChip(title(), style: vm.kinds.contains(k) ? .primary : .outline) { vm.toggleKind(k) }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, HiNote.gutter, for: .scrollContent)
        .padding(.bottom, 4)
    }
    static let items: [(StreamFilter.Kind, () -> String)] = [
        (.voice, { nL("Voice") }), (.shot, { nL("Shots") }), (.link, { nL("Links") }),
        (.task, { nL("Tasks") }), (.ask, { nL("Asks") }), (.pinned, { nL("Pinned") }),
    ]
}

/// 底部：回到最新 · 待办夹 · 提示行 · `/` 命令 · 输入行。
struct NoteBottom: View {
    @Environment(NoteViewModel.self) private var vm
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var vm = vm
        VStack(alignment: .leading, spacing: 0) {
            if vm.farFromBottom {
                HStack {
                    Spacer()
                    HiChip(vm.unreadCount > 0 ? nL("Jump to latest") + " \(vm.unreadCount)" : nL("Jump to latest"), icon: .arrowDown, style: .outline) { vm.jumpToLatest() }
                        .background(Color.sh.background)
                }
                .padding(.horizontal, HiNote.gutter).padding(.bottom, 4)
                .transition(.blurFade(blur: 1, dy: 6))
            }
            TrayView()
            if let n = vm.notice {
                HiMarginNote(n, editable: false)
                    .padding(.leading, HiNote.contentX).padding(.trailing, HiNote.gutter).padding(.bottom, 6)
                    .transition(.blurFade(blur: 1, dy: 4))
            }
            if vm.text.hasPrefix("/") { SlashList() }
            composer
        }
        .motion(Motion.smooth, value: vm.notice)
        // 底部（待办夹/粘贴 chip/提示行）变高变矮时，贴底的读者保持贴底，最后一条不被盖住。
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { old, new in
            if old > 0, abs(new - old) > 1, !vm.farFromBottom, !vm.isSearching { vm.requestScroll("bottom", anchor: .bottom, animated: false) }
        }
    }

    private var composer: some View {
        @Bindable var vm = vm
        let live = model.voice.isRecording || model.showTell.isRecording || vm.debugElapsed != nil
        return TimelineView(.animation(minimumInterval: 0.25, paused: !live)) { ctx in
            HiComposer(
                text: $vm.text, mode: $vm.mode,
                level: vm.debugLevel ?? model.voice.level,
                elapsed: vm.debugElapsed ?? elapsed(ctx.date),
                onMic: { vm.mic($0) },
                onSend: { vm.send() },
                onAsk: { vm.ask() },
                onPlus: { vm.plus($0) },
                pasteChip: vm.pasteChip,
                chips: vm.parseChips,
                attachments: vm.attachChips,
                attachLimitReached: vm.attachLimitReached,
                showsAgentChip: vm.showsAgentChip,
                onAgent: { vm.handToAgent() },
                transcript: "",
                statusText: nL("Recording the screen · listening too"),
                searchScope: vm.isSearching ? vm.rangeTitle : nil,
                onScope: { vm.showScopeDialog = true },
                onClose: { Task { await vm.endSearch() } }
            )
        }
    }

    private func elapsed(_ now: Date) -> TimeInterval {
        if model.showTell.isRecording, let s = model.showTell.startedAt { return now.timeIntervalSince(s) }
        if let s = model.voice.startedAt { return now.timeIntervalSince(s) }
        return 0
    }
}

/// `/` 命令：确定性动词列表（WP5 `OnboardingCommands`），不是自然语言猜测（§5.4）。
/// 设置类在页内留 SETTING 条；其余打开 E4 对应区段。
struct SlashList: View {
    @Environment(NoteViewModel.self) private var vm
    var body: some View {
        let list = OnboardingCommands.matching(vm.text)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list) { c in
                Button {
                    vm.text = ""; vm.mode = .idle
                    if OnboardingCommands.run(c) != nil { vm.refreshToday(); vm.requestScroll("bottom", anchor: .bottom, animated: true) }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(c.title).hi(.margin).foregroundStyle(Color.sh.foreground)
                        Text(c.hint).hi(.margin).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .hiHitArea(vertical: 7)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, HiNote.contentX).padding(.trailing, HiNote.gutter).padding(.bottom, 4)
        .transition(.blurFade(blur: 1, dy: 4))
    }
}

// MARK: - 待办夹 §5.11

struct TrayView: View {
    @Environment(NoteViewModel.self) private var vm
    @Environment(AppModel.self) private var model

    var body: some View {
        // 有指令中心（WP4）：用它的待办夹宿主；否则从流里推导（预览/截图用）。
        if !vm.isFixture, let center = model.commandCenter {
            PendingTrayHost(center: center) { id in vm.jump(to: id) }
        } else {
            fallback
        }
    }

    @ViewBuilder private var fallback: some View {
        let items = vm.pending
        if !items.isEmpty {
            let approvals = items.filter { $0.kind != .queued }
            let queued = items.filter { $0.kind == .queued }
            HiPendingTray(count: items.count) {
                // 预览/截图路径：同样是「一条一行」，点一下跳到流里的完整条。
                let rest = approvals.dropFirst()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array((vm.trayExpanded ? Array(approvals) : Array(approvals.prefix(1))))) { item in
                        Button { vm.jump(to: item.id) } label: {
                            HStack(spacing: 8) {
                                HiStamp(.waiting, animate: false)      // 反相章：待批的唯一实心元素
                                Text(item.title).hi(.note).foregroundStyle(Color.sh.foreground).lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Icon(.arrowUpRight, size: 12).foregroundStyle(Color.sh.mutedForeground)
                            }
                            .frame(minHeight: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if !queued.isEmpty { HiMoreRow(nF("%lld queued", queued.count)) { if let f = queued.first { vm.jump(to: f.id) } }.fixedSize() }
                    if !vm.trayExpanded, !rest.isEmpty {
                        HiMoreRow(nF("%lld more waiting", rest.count)) { Motion.animate(Motion.smooth) { vm.trayExpanded = true } }.fixedSize()
                    }
                }
            }
        }
    }
}
