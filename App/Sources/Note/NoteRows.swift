import HiCore
import HiDesign
import SwiftUI

private struct NoteNamespaceKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    /// 条 → E1/E2 的 zoom 过渡命名空间。
    var noteNS: Namespace.ID? {
        get { self[NoteNamespaceKey.self] }
        set { self[NoteNamespaceKey.self] = newValue }
    }
}

// MARK: - 一行

/// 流里的一行：按类型分发；统一的行距、命中高亮、入场动效、长按菜单。
struct EntryRow: View {
    let entry: StreamEntry
    @Environment(NoteViewModel.self) private var vm
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let highlighted = vm.highlightID == entry.id
        content
            .padding(.vertical, isCompact ? HiNote.clusterGap / 2 : HiNote.rowGap / 2)
            .background {
                if highlighted {
                    Color.sh.accent.transition(.opacity)
                }
            }
            .animation(reduce ? nil : Motion.smoothOut(0.6), value: highlighted)
            .hiLand(active: vm.fresh.contains(entry.id))
            .contextMenu { RowMenu(entry: entry) }
    }

    private var isCompact: Bool { if case .hidden = entry { true } else { false } }

    @ViewBuilder private var content: some View {
        switch entry {
        case .dayBreak: EmptyView()
        case .line(let l): LineRow(line: l)
        case .slip(let s): SlipRow(slip: s)
        case .cluster(let c): ClusterRow(cluster: c)
        case .summary(let s): SummaryRowView(row: s)
        case .undo(let u): UndoRowView(row: u)
        case .hidden(let h): HiddenRowView(run: h)
        }
    }
}

// MARK: - 长按菜单（§3.5：复制 · 钉住 · 看发给模型的版本 · 分享 · 信息 · 删除）

struct RowMenu: View {
    let entry: StreamEntry
    @Environment(NoteViewModel.self) private var vm

    var body: some View {
        switch entry {
        case .line(let l):
            Button(nL("Copy")) { vm.copy(entry) }
            Button(l.pinned ? nL("Unpin") : nL("Pin")) { vm.pin(l.id, !l.pinned) }
            Button(nL("See what the model got")) { vm.showSent(l.id, text: l.text) }
            ShareLink(item: l.text) { Text(nL("Share")) }
            Button(nL("Info")) { vm.toggleInfo(l.id) }
            Button(nL("Delete"), role: .destructive) { vm.delete(l.id) }
        case .slip(let s):
            slipMenu(s)
        case .cluster(let c):
            Button(c.id.isEmpty ? "" : nL("Expand")) { vm.expandedClusters.insert(c.id) }
        default:
            EmptyView()
        }
    }

    @ViewBuilder private func slipMenu(_ s: SlipModel) -> some View {
        switch s.kind {
        case .approve, .setting, .permission, .setup:
            Button(s.pinned ? nL("Unpin") : nL("Pin")) { vm.pin(s.id, !s.pinned) }
            Button(nL("Info")) { vm.toggleInfo(s.id) }
        case .task, .taskDraft:
            Button(s.pinned ? nL("Unpin") : nL("Pin")) { vm.pin(s.id, !s.pinned) }
            Button(nL("Info")) { vm.toggleInfo(s.id) }
            if canDeleteTask(s) { Button(nL("Delete"), role: .destructive) { vm.delete(s.id) } }
        case .ask:
            Button(nL("Copy")) { vm.copy(.slip(s)) }
            Button(nL("Redo")) { vm.redoAsk(s.id) }
            Button(s.pinned ? nL("Unpin") : nL("Pin")) { vm.pin(s.id, !s.pinned) }
            Button(nL("See what the model got")) { vm.showSent(s.id, text: s.title ?? "") }
            ShareLink(item: vm.shareString(.slip(s))) { Text(nL("Share")) }
            Button(nL("Delete"), role: .destructive) { vm.delete(s.id) }
        default:
            Button(nL("Copy")) { vm.copy(.slip(s)) }
            Button(s.pinned ? nL("Unpin") : nL("Pin")) { vm.pin(s.id, !s.pinned) }
            ShareLink(item: vm.shareString(.slip(s))) { Text(nL("Share")) }
            Button(nL("Info")) { vm.toggleInfo(s.id) }
            Button(nL("Delete"), role: .destructive) { vm.delete(s.id) }
        }
    }

    private func canDeleteTask(_ s: SlipModel) -> Bool {
        if case .task(let p) = s.payload { return [.done, .failed, .cancelled, .draft].contains(p.state) }
        return false
    }
}

// MARK: - 纯文字行 §5.3

struct LineRow: View {
    let line: NoteLineModel
    @Environment(NoteViewModel.self) private var vm
    @Environment(\.noteNS) private var ns
    @State private var expanded = false
    @State private var draft = ""
    @FocusState private var editFocus: Bool

    private var isEditing: Bool { vm.editingLineID == line.id }
    private var long: Bool { line.lineCount > 6 || line.isTruncated }
    private var fresh: Bool { vm.fresh.contains(line.id) }

    var body: some View {
        swipe {
            HiMarginRow(time: line.at, showTime: line.showsTime, source: line.sourceIcon.lucide, unread: false) {
                VStack(alignment: .leading, spacing: 6) {
                    textBlock
                    if line.save == .notSaved { retry }
                    rewrite
                    ForEach(Array(line.annotations.enumerated()), id: \.element.id) { i, a in
                        if a.kind != .rewrite { AnnotationView(annotation: a, index: i, fresh: fresh) }
                    }
                    ExtraBlocks(id: line.id)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func swipe<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        HiSwipeRow(
            leading: [HiSwipeAction(id: "del", title: nL("Delete"), icon: .trash) { vm.delete(line.id) }],
            trailing: [HiSwipeAction(id: "pin", title: line.pinned ? nL("Unpin") : nL("Pin"), icon: .pin) { vm.pin(line.id, !line.pinned) }]
        ) { c() }
    }

    @ViewBuilder private var textBlock: some View {
        if isEditing {
            VStack(alignment: .leading, spacing: 6) {
                TextField("", text: $draft, axis: .vertical)
                    .hi(.note).foregroundStyle(Color.sh.foreground).tint(Color.sh.foreground)
                    .focused($editFocus).submitLabel(.done)
                    .onSubmit { vm.editText(line.id, to: draft) }
                HiChip(nL("Done"), icon: .check) { vm.editText(line.id, to: draft) }
            }
            .onAppear { editFocus = true }
            .onChange(of: editFocus) { _, f in if !f, vm.editingLineID == line.id { vm.editText(line.id, to: draft) } }
        } else {
            let full = expanded && line.isTruncated ? (vm.fullText(for: line.id) ?? line.text) : line.text
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(highlight(full))
                    .hi(.note)
                    .foregroundStyle(Color.sh.foreground)
                    .underline(line.original != nil, color: Color.sh.border)
                    .lineLimit(expanded ? nil : 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(line.save == .saving ? 0.6 : 1)
                    .contentShape(Rectangle())
                    .onTapGesture { beginEdit() }
                    .modifier(ZoomSource(id: line.id, ns: ns))
                    .accessibilityAddTraits(.isButton)
                    .hiSwipeActions()
                if line.save == .notSaved { HiStamp(.notSaved) }
                else if fresh { HiStamp(.saved, fadeAfter: 1.2) }
                if line.pinned { Icon(.pin, size: 12).foregroundStyle(Color.sh.mutedForeground) }
            }
            if long {
                HiChip(expanded ? nL("Collapse") : nL("Expand"), trailingIcon: expanded ? .chevronUp : .chevronDown, style: .plain) {
                    Motion.animate(Motion.smooth) { expanded.toggle() }
                }
            }
        }
    }

    private func beginEdit() {
        if line.lineCount > 8 { vm.openEditor(line.id); return }
        draft = line.isTruncated ? (vm.fullText(for: line.id) ?? line.text) : line.text
        vm.editingLineID = line.id
    }

    private var retry: some View {
        HiChip(nL("Retry"), icon: .refreshCw) { _ = vm.store.retrySave(line.id) }
    }

    @ViewBuilder private var rewrite: some View {
        if let original = line.original, let ann = line.annotations.first(where: { $0.kind == .rewrite }) {
            HStack(alignment: .top, spacing: 0) {
                Rectangle().fill(Color.sh.border).frame(width: 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(nF("Changed from: %@", original)).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                    HiChip(nL("Revert"), icon: .refreshCw, style: .plain) { vm.store.revertRewrite(ann.id) }
                }
                .padding(.leading, HiNote.annotationInset)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func highlight(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        guard vm.isSearching else { return a }
        let q = vm.text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return a }
        var from = a.startIndex
        while let r = a[from...].range(of: q, options: .caseInsensitive) {
            a[r].backgroundColor = Color.sh.accent
            from = r.upperBound
            if from >= a.endIndex { break }
        }
        return a
    }
}

/// Hi 批注（带 stagger 入场）。接受/丢弃/再来接到 NoteStore。
struct AnnotationView: View {
    let annotation: AnnotationModel
    let index: Int
    let fresh: Bool
    @Environment(NoteViewModel.self) private var vm
    var body: some View {
        HiMarginNote(annotation.text, style: annotation.isOwnInk ? .ownInk : .hi,
                     onAccept: { vm.store.acceptAnnotation(annotation.id) },
                     onDiscard: { vm.store.dismissAnnotation(annotation.id) },
                     onRedo: { vm.redoAnnotation(annotation) })
            .hiLand(active: fresh, delay: Motion.stagger * Double(index + 1))
    }
}

/// 信息 / 看发给模型的版本：条下内联展开的 mono 小块。
struct ExtraBlocks: View {
    let id: String
    @Environment(NoteViewModel.self) private var vm
    var body: some View {
        if let info = vm.infoText[id] {
            Text(info).hi(.time).foregroundStyle(Color.sh.mutedForeground).textSelection(.enabled)
                .transition(.blurFade(blur: 1, dy: 3))
        }
        if let sent = vm.sentVersion[id] {
            VStack(alignment: .leading, spacing: 4) {
                Text(nL("What the model got")).hi(.stamp).foregroundStyle(Color.sh.mutedForeground)
                Text(sent).hi(.margin).foregroundStyle(Color.sh.foreground).textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay { RoundedRectangle(cornerRadius: HiNote.slipRadius).strokeBorder(Color.sh.border, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
            .transition(.blurFade(blur: 1, dy: 3))
        }
    }
}

// MARK: - 条（外壳：rail + 批注）

struct SlipRow: View {
    let slip: SlipModel
    @Environment(NoteViewModel.self) private var vm

    private var fresh: Bool { vm.fresh.contains(slip.id) }

    var body: some View {
        let row = HiMarginRow(time: slip.at, showTime: slip.showsTime, source: slip.sourceIcon.lucide, unread: slip.unread) {
            VStack(alignment: .leading, spacing: 6) {
                if slip.kind == .ask, let q = slip.title {
                    Text(q).hi(.note).foregroundStyle(Color.sh.foreground).frame(maxWidth: .infinity, alignment: .leading)
                }
                SlipBody(slip: slip)
                ForEach(Array(slip.annotations.enumerated()), id: \.element.id) { i, a in
                    AnnotationView(annotation: a, index: i, fresh: fresh)
                }
                SlipNotes(slip: slip)
                ExtraBlocks(id: slip.id)
            }
        }
        Group {
            if swipeable {
                HiSwipeRow(
                    leading: [HiSwipeAction(id: "del", title: nL("Delete"), icon: .trash) { vm.delete(slip.id) }],
                    trailing: [HiSwipeAction(id: "pin", title: slip.pinned ? nL("Unpin") : nL("Pin"), icon: .pin) { vm.pin(slip.id, !slip.pinned) }]
                ) { row }
            } else { row }
        }
        .task(id: slip.unread) {
            guard slip.unread else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { vm.store.markSeen(slip.id) }
        }
    }

    /// 仅纯文字行与采集条可滑动；任务/审批条不滑动（§3.5）。
    private var swipeable: Bool {
        switch slip.kind {
        case .voice: if case .voice(let p) = slip.payload { p.state != .live } else { true }
        case .showAndTell: if case .showAndTell(let p) = slip.payload { p.state != .live } else { true }
        case .shot, .photo, .link, .file, .ask: true
        default: false
        }
    }
}

// MARK: - STACK 簇 / 汇总 / 撤销 / 隐藏

struct ClusterRow: View {
    let cluster: ClusterModel
    @Environment(NoteViewModel.self) private var vm

    private var expanded: Binding<Bool> {
        Binding(get: { vm.expandedClusters.contains(cluster.id) }, set: { on in
            if on { vm.expandedClusters.insert(cluster.id) } else { vm.expandedClusters.remove(cluster.id) }
        })
    }
    private var title: String {
        switch cluster.kind {
        case .shot: nF("%lld screenshots", cluster.members.count)
        case .photo: nF("%lld photos", cluster.members.count)
        case .voice: nF("%lld voice notes", cluster.members.count)
        }
    }
    private var range: String {
        HiTimeText.hm(cluster.from) + "–" + HiTimeText.hm(cluster.to)
    }

    var body: some View {
        HiMarginRow(time: cluster.from, showTime: true, source: cluster.members.first?.sourceIcon.lucide, unread: false) {
            VStack(alignment: .leading, spacing: 6) {
                HiSlip(label: nL("STACK"), sub: title + " " + range) {
                    if cluster.kind == .voice {
                        Text(cluster.members.compactMap(\.body).first ?? "").hi(.note).lineLimit(2)
                    } else if !expanded.wrappedValue {
                        HStack(spacing: 6) {
                            ForEach(Array(cluster.thumbPaths.prefix(4).enumerated()), id: \.offset) { i, p in
                                NoteThumb(path: p, seed: cluster.id + "\(i)", side: 56)
                            }
                            if cluster.members.count > 4 {
                                Text("+\(cluster.members.count - 4)").hi(.time).foregroundStyle(Color.sh.mutedForeground)
                            }
                        }
                    } else {
                        Text(nL("Tap to collapse")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { Motion.animate(Motion.smooth) { expanded.wrappedValue.toggle() } }
                .accessibilityAddTraits(.isButton)
                .accessibilityValue(expanded.wrappedValue ? nL("Expanded") : nL("Collapsed"))
                if expanded.wrappedValue {
                    VStack(alignment: .leading, spacing: HiNote.clusterGap) {
                        ForEach(cluster.members) { m in SlipMemberRow(slip: m) }
                    }
                    .transition(.blurFade(blur: 1, dy: 4))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// 簇展开后的成员：只有内容与批注，不重复 rail。
struct SlipMemberRow: View {
    let slip: SlipModel
    @Environment(NoteViewModel.self) private var vm
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SlipBody(slip: slip)
            ForEach(Array(slip.annotations.enumerated()), id: \.element.id) { i, a in AnnotationView(annotation: a, index: i, fresh: false) }
        }
        .contextMenu { RowMenu(entry: .slip(slip)) }
    }
}

enum HiTimeText {
    static func hm(_ d: Date) -> String {
        d.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                              locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: .current))
    }
}

/// 截屏汇总行（§5.6）：`截屏 3 张已入库 · 2 张重复已合并 ▸`，一行，非通知。
struct SummaryRowView: View {
    let row: SummaryRow
    @Environment(NoteViewModel.self) private var vm
    var body: some View {
        HiMarginRow(time: row.at, showTime: false, source: .image) {
            Button {
                vm.store.acknowledgeShotsSummary()
                if let id = row.memoryIDs.first { vm.jump(to: id) }
            } label: {
                HStack(spacing: 4) {
                    HiMarginNote(text, editable: false)
                    Icon(.chevronRight, size: 10).foregroundStyle(Color.sh.mutedForeground)
                }
                .hiHitArea(vertical: 8)
            }
            .buttonStyle(.plain)
        }
    }
    private var text: String {
        row.duplicates > 0
            ? nF("%lld screenshots saved · %lld duplicates merged", row.count, row.duplicates)
            : nF("%lld screenshots saved", row.count)
    }
}

struct UndoRowView: View {
    let row: UndoRowModel
    @Environment(NoteViewModel.self) private var vm
    var body: some View {
        HiMarginRow(time: nil, showTime: false, source: nil) {
            HiUndoRow(nL("Deleted"), seconds: vm.undoSeconds, onUndo: { vm.store.undoDelete(row.targetID) }, onExpire: { vm.store.expireUndo(row.targetID) })
        }
    }
}

struct HiddenRowView: View {
    let run: HiddenRun
    var body: some View {
        HiMarginRow(time: nil, showTime: false, source: nil) {
            Text("· · · " + nF("%lld hidden", run.count)).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel(nF("%lld hidden", run.count))
    }
}
