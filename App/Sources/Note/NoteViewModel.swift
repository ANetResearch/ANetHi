import AVFoundation
import HiCore
import HiDesign
import HiLLM
import Observation
import SwiftUI
import UIKit

struct ScrollRequest: Equatable {
    var id: String
    var anchor: UnitPoint
    var animated: Bool
    var token: Int
}

struct PendingAttachment: Identifiable {
    var id = UUID().uuidString
    var title: String
    var icon: LucideIcon
    var value: Attachment
}

struct EditorTarget: Identifiable { var id: String; var text: String }
struct MediaTarget: Identifiable {
    enum Kind { case image, video, file }
    var id: String
    var kind: Kind
    var url: URL?
    var title: String
    var meta: String
}

enum RangePreset: String, CaseIterable { case all, today, week, lastMonth, custom }

/// 便笺主屏的 UI 状态与动作。数据真相在 `NoteStore`（流）与 `AppModel`（采集器）；这里只放视图态。
@MainActor @Observable
final class NoteViewModel {
    let store: NoteStore
    let model: AppModel
    /// DEBUG 夹具：待办夹/页眉从夹具流推导，不读真实指令中心。
    var isFixture = false

    // 输入行
    var text = ""
    var mode: HiComposer.Mode = .idle
    var attachments: [PendingAttachment] = []
    var dismissedChips: Set<String> = []
    var dateChip: String?
    var notice: String?

    // 搜索 / 过滤
    var kinds: Set<StreamFilter.Kind> = []
    var rangePreset: RangePreset = .all
    var customRange: ClosedRange<Date>?
    var showFilters = false
    var searchDraft = ""

    // 流视图态
    var scrollRequest: ScrollRequest?
    private var scrollToken = 0
    var highlightID: String?
    var expandedClusters: Set<String> = []
    var expandedSlips: Set<String> = []
    var collapsedSlips: Set<String> = []
    var editingLineID: String?
    var infoText: [String: String] = [:]
    var sentVersion: [String: String] = [:]
    var answerText: [String: String] = [:]
    var fresh: Set<String> = []
    var farFromBottom = false
    var scrolled = false
    /// 冷启后的短窗口：内容高度变化时保持贴底。
    var coldAnchoring = false
    var trayExpanded = false

    // 覆盖物 / 面板
    var editor: EditorTarget?
    var media: MediaTarget?
    var showIndex = false
    var showCalendar = false
    var showMoreDialog = false
    var showRangeDialog = false
    var showScopeDialog = false
    var showCustomRange = false
    var showPhotoPicker = false
    var photoFilterScreenshots = false
    var showCamera = false
    var shareText: String?
    var rangeDialogAsk: SlipModel?
    var daysWithMemories: Set<Date> = []
    let player = InlinePlayer()
    /// 仅 DEBUG 截图用：假的录音计时/电平。
    var debugElapsed: TimeInterval?
    var debugLevel: Float?
    var undoSeconds: Double = HiNote.undoSeconds

    private var known: Set<String> = []
    private var loaded = false
    private var startTask: Task<Void, Never>?
    private var askTasks: [Task<Void, Never>] = []
    private var searchTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var chipTask: Task<Void, Never>?

    init(store: NoteStore, model: AppModel) {
        self.store = store; self.model = model
    }

    var now: Date { store.clock() }
    var calendar: Calendar { store.calendar }
    var isSearching: Bool { mode == .search }
    var filter: StreamFilter { StreamFilter(kinds: kinds, query: isSearching ? text : "", range: activeRange) }
    var isRecording: Bool { if case .recording = mode { true } else { false } }

    // MARK: 载入

    func start() async {
        guard !loaded else { return }
        _ = await store.window(around: now, filter: .all)
        known = Set(store.entries.map(\.id))
        loaded = true
    }

    /// 流变化时：只对本次会话新插入的行做「落笔」入场，同时动画行 ≤6（§9.5）。
    func entriesChanged(animated: Bool = true) {
        let ids = store.entries.map(\.id)
        guard loaded else { return }
        let new = ids.filter { !known.contains($0) }
        guard !new.isEmpty else { return }
        known.formUnion(new)
        guard animated else { return }
        fresh = Set(new.suffix(6))
        Task { try? await Task.sleep(for: .seconds(2)); fresh.subtract(new) }
    }

    /// 窗口重定位（搜索 / 日期跳转 / 过滤）：这些行不做入场动画。
    @discardableResult
    func reload(around day: Date? = nil) async -> StreamWindow {
        let w = await store.window(around: day ?? now, filter: filter)
        known.formUnion(store.entries.map(\.id))
        return w
    }

    // MARK: 滚动

    func requestScroll(_ id: String, anchor: UnitPoint = .top, animated: Bool = true) {
        scrollToken += 1
        scrollRequest = ScrollRequest(id: id, anchor: anchor, animated: animated, token: scrollToken)
    }

    /// 外部（设置账本、指令中心）写了新条后，重投影今天。
    func refreshToday() { store.refresh(days: [now]) }

    func jumpToLatest() {
        Task {
            if store.hasMoreAfter || kinds.isEmpty == false { kinds = []; _ = await reload() }
            requestScroll("bottom", anchor: .bottom, animated: true)
        }
    }

    func jumpToDay(_ day: Date) {
        showCalendar = false
        Task {
            if isSearching { await endSearch() }
            let w = await store.window(around: day, filter: .all)
            known.formUnion(store.entries.map(\.id))
            // 目标日若是折叠态，跳转即展开。
            let target = calendar.startOfDay(for: day)
            if let d = store.entries.compactMap({ e -> DayBreak? in if case .dayBreak(let d) = e { d } else { nil } }).last(where: { $0.date <= target }), d.folded {
                store.setDay(d.date, expanded: true)
            }
            try? await Task.sleep(for: .milliseconds(60))
            requestScroll("m_" + (w.anchor ?? ""), anchor: .top, animated: false)
        }
    }

    /// 引用跳转：目标不在窗口时先重定位；折叠日/簇自动展开；滚到并脉冲高亮 600ms。
    func jump(to id: String) {
        Task {
            guard let entry = store.entry(id) else { return }
            if !store.entries.contains(where: { $0.id == id || clusterContains($0, id) }) {
                _ = await store.window(around: entry.at, filter: .all)
                known.formUnion(store.entries.map(\.id))
            }
            let day = calendar.startOfDay(for: entry.at)
            if let d = store.entries.compactMap({ e -> DayBreak? in if case .dayBreak(let d) = e { d } else { nil } }).first(where: { $0.date == day }), d.folded {
                store.setDay(day, expanded: true)
                try? await Task.sleep(for: .milliseconds(80))
            }
            var target = id
            for e in store.entries { if case .cluster(let c) = e, c.members.contains(where: { $0.id == id }) { expandedClusters.insert(c.id); target = id } }
            try? await Task.sleep(for: .milliseconds(60))
            requestScroll(target, anchor: .center, animated: true)
            pulse(target)
        }
    }

    private func clusterContains(_ e: StreamEntry, _ id: String) -> Bool {
        if case .cluster(let c) = e { return c.members.contains { $0.id == id } }
        return false
    }

    func pulse(_ id: String) {
        highlightID = id
        Task { try? await Task.sleep(for: .milliseconds(900)); if highlightID == id { highlightID = nil } }
    }

    // MARK: 输入行

    func focusComposer() { if mode == .idle { mode = .typing } }

    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func send() {
        guard mode != .search else { return }
        let t = text
        let atts = attachments
        guard !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !atts.isEmpty else { return }
        text = ""; attachments = []; mode = .idle; dateChip = nil; dismissedChips = []
        HiHaptics.success()
        Task {
            _ = await store.submitText(t, attachments: atts.map(\.value))
            AccessibilityNotification.Announcement(nL("Saved")).post()
            try? await Task.sleep(for: .milliseconds(140))
            if store.hasMoreAfter { _ = await reload() }
            requestScroll("bottom", anchor: .bottom, animated: true)
        }
    }

    func ask(_ question: String? = nil, range: ClosedRange<Date>? = nil) {
        let q = (question ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let r = range ?? NoteFormat.parseRange(q, now: now, calendar: calendar) ?? (isSearching ? activeRange : nil)
        let wasSearching = isSearching
        text = ""; attachments = []; mode = .idle
        Task {
            if wasSearching { kinds = []; rangePreset = .all; customRange = nil; _ = await reload() }
            else if store.hasMoreAfter { _ = await reload() }
            let stream = store.ask(q, range: r)
            HiHaptics.impactLight()
            try? await Task.sleep(for: .milliseconds(120))
            requestScroll("bottom", anchor: .bottom, animated: true)
            // 必须持有并耗尽事件流：流被释放会取消 Ask 任务。
            let t = Task { @MainActor in
                for await ev in stream {
                    if case .failed = ev { HiHaptics.error() }
                    if case .privacy = ev { HiHaptics.success() }
                }
                requestScroll("bottom", anchor: .bottom, animated: true)
            }
            askTasks.append(t)
        }
    }

    func handToAgent() {
        let t = trimmed
        guard !t.isEmpty else { return }
        text = ""; mode = .idle
        Task {
            if let hub = model.commandCenter {
                // 一步到位：只产生一张 DRAFT 任务条（文字即任务本身），不再另存一行重复的正文。
                _ = hub.draftTask(from: nil, text: t)
                store.refresh(days: [now])
            } else {
                // 仅夹具/预览：没有指令中心，只能存为带批注的正文。
                let id = await store.submitText(t)
                store.annotate(id, kind: .info, text: nL("Not on ANet yet · queued, will send once paired"))
            }
            try? await Task.sleep(for: .milliseconds(160))
            requestScroll("bottom", anchor: .bottom, animated: true)
        }
    }

    // MARK: Hi 解析 chip（v0.1 仅日期，NSDataDetector 本机 <50ms）

    func textChanged() {
        chipTask?.cancel()
        guard mode != .search else { return }
        let t = text
        chipTask = Task {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            dateChip = Self.detectDate(t)
        }
    }

    static func detectDate(_ t: String) -> String? {
        guard t.count >= 2, let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let ns = t as NSString
        guard let m = det.firstMatch(in: t, options: [], range: NSRange(location: 0, length: min(ns.length, 300))), let d = m.date else { return nil }
        return d.formatted(.dateTime.weekday(.abbreviated).month(.twoDigits).day(.twoDigits))
    }

    var parseChips: [ParseChip] {
        guard let c = dateChip, !dismissedChips.contains(c) else { return [] }
        return [ParseChip(id: c, title: c, onRemove: { [weak self] in self?.dismissedChips.insert(c) })]
    }

    var showsAgentChip: Bool { mode == .typing && NoteFormat.looksLikeCommand(text) }

    // MARK: 语音

    func mic(_ g: HiMicGesture) {
        switch g {
        case .tap:
            if model.showTell.isRecording { model.showTell.stop() }
            else if model.voice.isRecording || isRecording { stopVoice() }
            else { startVoiceGated(locked: true) }
        case .holdBegan: startVoiceGated(locked: false)
        case .holdEnded: stopVoice()
        case .slideCancel:
            Task { await startTask?.value; model.voice.cancel(); store.refreshTail() }
            mode = .idle
        case .slideLock:
            model.voice.lock()
            mode = .recording(locked: true)
        }
    }

    /// 首次用到麦克风：先在页内出 PERMISSION 条（预热），点「继续」才弹系统框；被拒则留「打开设置」一行（spec 5.16）。
    private func startVoiceGated(locked: Bool) {
        if AVAudioApplication.shared.recordPermission == .granted { startVoice(locked: locked); return }
        HiHaptics.impactLight()
        PermissionCoordinator.shared.gate(.mic) { [weak self] in self?.startVoice(locked: true) }
    }

    private func startVoice(locked: Bool) {
        guard !model.voice.isRecording, !isRecording else { return }
        if locked { HiHaptics.impactMedium() }
        mode = .recording(locked: locked)
        startTask = Task {
            do {
                try await model.voice.start(entry: .hiInput, vault: store.vault, locked: locked)
                store.refreshTail()
                requestScroll("bottom", anchor: .bottom, animated: true)
            } catch {
                mode = .idle
                if case VoiceRecorder.RecError.micDenied = error { PermissionCoordinator.shared.gate(.mic) {} }
                else { say(Self.voiceFailureLine(error)) }
                HiHaptics.error()
            }
        }
    }

    /// 录音启动失败 -> 本地化文案（NOT SAVED + 可做的事），不暴露 Swift 错误描述。
    private static func voiceFailureLine(_ error: Error) -> String {
        if case VoiceRecorder.RecError.noSpace = error { return nL("Not saved. Free up some space, then try again.") }
        return nL("Couldn’t start recording. Tap the mic to retry.")
    }

    private func stopVoice() {
        mode = .idle
        Task {
            await startTask?.value
            await model.voice.stop()
            HiHaptics.success()
            store.refreshTail()
            AccessibilityNotification.Announcement(nL("Saved")).post()
            try? await Task.sleep(for: .milliseconds(120))
            requestScroll("bottom", anchor: .bottom, animated: true)
        }
    }

    /// 采集器状态变化 → 输入行模式（被打断、分段、S&T 开始/结束）。
    func syncCapture() {
        if model.showTell.isRecording, mode != .showAndTell { mode = .showAndTell }
        if !model.showTell.isRecording, mode == .showAndTell { mode = .idle }
    }

    func voiceEnded() {
        if case .recording = mode, !model.voice.isRecording { mode = .idle }
    }

    // MARK: 加号动词

    func plus(_ v: PlusVerb) {
        let collapse: () -> Void = { [self] in mode = trimmed.isEmpty && attachments.isEmpty ? .idle : .typing }
        switch v {
        case .photo: photoFilterScreenshots = false; showPhotoPicker = true; collapse()
        case .shot: photoFilterScreenshots = true; showPhotoPicker = true; collapse()
        case .tell:
            collapse()
            model.showTell.start(vault: store.vault)
        case .paste: paste(); collapse()
        case .camera: collapse(); if UIImagePickerController.isSourceTypeAvailable(.camera) { PermissionCoordinator.shared.gate(.camera) { [weak self] in self?.showCamera = true } } else { say(nL("This device can’t take photos")) }
        case .more: text = "/" + text; mode = .typing
        }
    }

    var attachLimitReached: Bool { attachments.count >= NoteStore.maxAttachments }

    func paste() {
        let pb = UIPasteboard.general
        if let u = pb.url ?? pb.string.flatMap({ URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }).flatMap({ $0.scheme?.hasPrefix("http") == true ? $0 : nil }) {
            addAttachment(.init(title: u.host() ?? u.absoluteString, icon: .link, value: .link(u)))
        } else if let img = pb.image, let data = img.jpegData(compressionQuality: 0.9) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("paste-\(UUID().uuidString.prefix(6)).jpg")
            try? data.write(to: url)
            addAttachment(.init(title: nL("Pasted image"), icon: .image, value: .image(url)))
        } else if let s = pb.string, !s.isEmpty {
            text += (text.isEmpty ? "" : "\n") + s
            if mode == .idle { mode = .typing }
        }
    }

    func addAttachment(_ a: PendingAttachment) {
        guard attachments.count < NoteStore.maxAttachments else { return }
        attachments.append(a)
        if mode == .idle { mode = .typing }
    }

    var attachChips: [HiAttachment] {
        attachments.map { a in HiAttachment(id: a.id, title: a.title, icon: a.icon, onRemove: { [weak self] in
            self?.attachments.removeAll { $0.id == a.id }
            if let s = self, s.attachments.isEmpty, s.trimmed.isEmpty, s.mode == .typing { s.mode = .idle }
        }) }
    }

    var pasteChip: PasteChipModel? {
        guard mode == .idle, UIPasteboard.general.hasURLs else { return nil }
        return PasteChipModel(title: nL("Paste link")) { [weak self] in self?.paste() }
    }

    func say(_ s: String, seconds: Double = 3.5) {
        notice = s
        noticeTask?.cancel()
        noticeTask = Task { try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { notice = nil } }
    }

    // MARK: 搜索

    var activeRange: ClosedRange<Date>? {
        let cal = calendar
        let start = cal.startOfDay(for: now)
        switch rangePreset {
        case .all: return nil
        case .today: return start...cal.date(byAdding: .day, value: 1, to: start)!.addingTimeInterval(-1)
        case .week:
            let iv = cal.dateInterval(of: .weekOfYear, for: now)!
            return iv.start...iv.end.addingTimeInterval(-1)
        case .lastMonth:
            let m = cal.dateInterval(of: .month, for: cal.date(byAdding: .month, value: -1, to: now)!)!
            return m.start...m.end.addingTimeInterval(-1)
        case .custom: return customRange
        }
    }

    var rangeTitle: String {
        switch rangePreset {
        case .all: nL("All time")
        case .today: nL("Today")
        case .week: nL("This week")
        case .lastMonth: nL("Last month")
        case .custom: NoteFormat.rangeText(customRange?.lowerBound, customRange?.upperBound)
        }
    }

    func beginSearch() {
        guard mode != .search else { return }
        searchDraft = text
        text = ""
        mode = .search
    }

    func endSearch() async {
        guard mode == .search else { return }
        searchTask?.cancel()
        mode = .idle
        text = searchDraft
        searchDraft = ""
        if !text.isEmpty { mode = .typing }
        kinds = []; rangePreset = .all; customRange = nil; showFilters = false
        _ = await reload()
        requestScroll("bottom", anchor: .bottom, animated: false)
    }

    func toggleSearch() {
        if mode == .search { Task { await endSearch() } } else { beginSearch() }
    }

    /// 搜索框内容 / 范围 / 类型变化：debounce 80ms 后重取窗口（FTS 首批 <150ms）。
    func searchChanged() {
        searchTask?.cancel()
        guard mode == .search || !kinds.isEmpty else { return }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            _ = await reload()
            requestScroll("bottom", anchor: .bottom, animated: false)
        }
    }

    func toggleKind(_ k: StreamFilter.Kind?) {
        if let k { if kinds.contains(k) { kinds.remove(k) } else { kinds.insert(k) } } else { kinds = [] }
        searchChanged()
    }

    func setRange(_ p: RangePreset) {
        rangePreset = p
        if p == .custom { showCustomRange = true } else { searchChanged() }
    }

    var searchHasResults: Bool {
        store.entries.contains { e in
            switch e { case .line, .slip, .cluster: true; default: false }
        }
    }

    // MARK: 日历

    func openCalendar() {
        showCalendar = true
        Task.detached { [store] in
            let stubs = (try? store.vault.memoryStubs()) ?? []
            var days = Set<Date>()
            let cal = Calendar.current
            for s in stubs { days.insert(cal.startOfDay(for: s.at)) }
            await MainActor.run { self.daysWithMemories = days }
        }
    }

    // MARK: 条的动作

    func fullText(for id: String) -> String? { store.fullText(id) }

    func copy(_ e: StreamEntry) {
        let t: String?
        switch e {
        case .line(let l): t = l.isTruncated ? (store.fullText(l.id) ?? l.text) : l.text
        case .slip(let s): t = store.fullText(s.id) ?? s.body ?? s.title
        default: t = nil
        }
        if let t { UIPasteboard.general.string = t; HiHaptics.impactLight() }
    }

    func shareString(_ e: StreamEntry) -> String {
        switch e {
        case .line(let l): l.text
        case .slip(let s): [s.title, store.fullText(s.id) ?? s.body].compactMap { $0 }.joined(separator: "\n")
        default: ""
        }
    }

    func delete(_ id: String) { HiHaptics.impactLight(); store.delete(id) }
    func pin(_ id: String, _ on: Bool) { store.pin(id, on) }

    func toggleInfo(_ id: String) {
        if infoText[id] != nil { infoText[id] = nil; return }
        var parts: [String] = []
        if let m = (try? store.vault.get(id: id, includeDeleted: false)) ?? nil {
            parts.append(m.capturedAt.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
            if let app = m.sourceApp { parts.append(nF("from %@", app)) }
            if m.kind == .voice || m.kind == .screenNarration { parts.append(nL("Transcribed on this phone")) }
            if let b = m.assets.first?.bytes { parts.append(NoteFormat.bytes(b)) }
        } else if let e = store.entry(id) {
            parts.append(e.at.formatted(date: .numeric, time: .shortened))
        }
        parts.append(id)
        infoText[id] = parts.joined(separator: " · ")
    }

    func showSent(_ id: String, text: String) {
        if sentVersion[id] != nil { sentVersion[id] = nil; return }
        sentVersion[id] = nL("Preparing…")
        let detectors = model.privacy.detectors()
        Task {
            let r = await RedactionSession.modelView(of: text, detectors: detectors)
            sentVersion[id] = r.text
        }
    }

    func editText(_ id: String, to new: String) {
        let t = new.trimmingCharacters(in: .whitespacesAndNewlines)
        editingLineID = nil
        guard !t.isEmpty, var m = ((try? store.vault.get(id: id)) ?? nil), m.userText != new else { return }
        m.userText = new
        try? store.vault.upsert(m)
        store.refresh(days: [m.capturedAt])
    }

    func openEditor(_ id: String) {
        guard let t = store.fullText(id) else { return }
        editor = EditorTarget(id: id, text: t)
    }

    func openMedia(_ s: SlipModel) {
        let m = (try? store.vault.get(id: s.id)) ?? nil
        let asset = m?.assets.first { $0.role == .original } ?? m?.assets.first
        let url = asset.map { store.vault.url(for: $0) }
        let kind: MediaTarget.Kind = switch s.kind {
        case .showAndTell: .video
        case .file: .file
        default: .image
        }
        var meta = [s.at.formatted(date: .abbreviated, time: .shortened)]
        if let app = m?.sourceApp { meta.append(app) }
        if let b = asset?.bytes { meta.append(NoteFormat.bytes(b)) }
        media = MediaTarget(id: s.id, kind: kind, url: url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil },
                            title: s.title ?? "", meta: meta.joined(separator: " · "))
    }

    func retryVoice(_ id: String) {
        Task { await model.voice.retryTranscription(id: id, vault: store.vault); store.refreshTail() }
    }

    func exportToday() {
        let cal = calendar
        let day = cal.startOfDay(for: now)
        let lines = store.entries.compactMap { e -> String? in
            guard e.at >= day else { return nil }
            switch e {
            case .line(let l): return "\(l.at.formatted(date: .omitted, time: .shortened))  \(l.text)"
            case .slip(let s): return "\(s.at.formatted(date: .omitted, time: .shortened))  \(s.title ?? "")"
            default: return nil
            }
        }
        shareText = lines.joined(separator: "\n")
    }

    // MARK: 待办夹

    /// 优先读 WP4 的 CommandCenter；未接入时从流里推导（待批 > QUEUED），便于单独验收与截图。
    var pending: [PendingItem] {
        if !isFixture, let hub = model.commandCenter { return hub.pending }
        var items: [PendingItem] = []
        for e in store.entries {
            guard case .slip(let s) = e else { continue }
            if s.stamp == .waiting, case .approve(let p) = s.payload {
                items.append(PendingItem(id: s.id, kind: .approval, title: s.title ?? "", agent: nil, risk: p.risk, since: s.at, expiresAt: p.expiresAt))
            } else if s.stamp == .queued, case .task(let p) = s.payload {
                items.append(PendingItem(id: s.id, kind: .queued, title: s.title ?? "", agent: p.agent, risk: 0, since: s.at))
            }
        }
        return items.sorted { ($0.kind == .approval ? 0 : 1, $0.since) < ($1.kind == .approval ? 0 : 1, $1.since) }
    }

    var unreadCount: Int {
        store.entries.reduce(0) { n, e in if case .slip(let s) = e, s.unread { n + 1 } else { n } }
    }

    // MARK: Ask 的后续动作

    func range(for p: RangePreset) -> ClosedRange<Date>? {
        let keep = (rangePreset, customRange)
        rangePreset = p
        defer { rangePreset = keep.0; customRange = keep.1 }
        return activeRange
    }

    func redoAsk(_ id: String) {
        guard let stream = store.redoAsk(id) else { return }
        HiHaptics.impactLight()
        let t = Task { @MainActor in for await _ in stream {} }
        askTasks.append(t)
    }

    func searchInstead(_ question: String) {
        beginSearch()
        text = question
    }

    func redoAnnotation(_ a: AnnotationModel) {
        // 再来：让后台批注再跑一遍（丢弃当前，重新生成）。
        store.dismissAnnotation(a.id)
        if let ref = ((try? store.vault.annotation(id: a.id)) ?? nil)?.entryRef { Task { await store.enrich(ref) } }
    }

    func handToAgent(from slip: SlipModel) {
        let t = [slip.title, slip.body].compactMap { $0 }.joined(separator: " ")
        if let hub = model.commandCenter {
            _ = hub.draftTask(from: slip.id, text: t)
            store.refresh(days: [now])
        } else {
            store.annotate(slip.id, kind: .info, text: nL("Not on ANet yet · queued, will send once paired"))
        }
    }
}
