import AVKit
import HiCore
import HiDesign
import QuickLook
import SwiftUI
import UIKit

// MARK: - E1 全屏编辑器 §5.20

struct EditorCover: View {
    let target: EditorTarget
    @Environment(NoteViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var focused: Bool

    init(target: EditorTarget) { self.target = target; _text = State(initialValue: target.text) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(nL("Cancel")) { dismiss() }.hi(.margin)
                Spacer()
                Text(nL("EDIT")).hi(.stamp).foregroundStyle(Color.sh.foreground).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(nL("Done")) { vm.editText(target.id, to: text); dismiss() }.hi(.margin).fontWeight(.semibold)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.sh.foreground)
            .padding(.horizontal, HiNote.gutter)
            .frame(minHeight: HiNote.minHit)
            HiRuledLine()
            TextEditor(text: $text)
                .hi(.note)
                .foregroundStyle(Color.sh.foreground)
                .tint(Color.sh.foreground)
                .scrollContentBackground(.hidden)
                .focused($focused)
                .padding(.horizontal, HiNote.gutter - 5)
                .padding(.top, 8)
        }
        .background(Color.sh.background)
        .onAppear { focused = true }
    }
}

// MARK: - E2 媒体回放 §5.20

struct MediaCover: View {
    let target: MediaTarget
    @Environment(NoteViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var drag: CGFloat = 0
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
                .offset(y: drag)
                .opacity(1 - min(0.5, Double(abs(drag)) / 400))
        }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Icon(.x, size: 20).foregroundStyle(Color.white).frame(width: HiNote.minHit, height: HiNote.minHit).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(8)
            .accessibilityLabel(nL("Close"))
        }
        .overlay(alignment: .bottom) { bar }
        .task {
            guard target.kind == .image, let url = target.url else { return }
            image = await ThumbCache.shared.load(url: url, maxPixel: 2400)
        }
    }

    @ViewBuilder private var content: some View {
        switch target.kind {
        case .image:
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .scaleEffect(scale).offset(offset)
                    .gesture(MagnifyGesture().onChanged { scale = max(1, base * $0.magnification) }.onEnded { _ in base = scale; if scale <= 1 { offset = .zero } })
                    .simultaneousGesture(dragGesture)
                    .onTapGesture(count: 2) { Motion.animate(Motion.smooth) { scale = scale > 1 ? 1 : 2.5; base = scale; offset = .zero } }
            } else {
                // 素材缺失（例如夹具）：中性占位。
                ThumbPlaceholder(seed: target.id).frame(width: 240, height: 240).clipShape(RoundedRectangle(cornerRadius: 6))
                    .gesture(dragGesture)
            }
        case .video:
            if let url = target.url { VideoPlayer(player: AVPlayer(url: url)).gesture(dragGesture) }
            else { ThumbPlaceholder(seed: target.id).frame(width: 240, height: 240).clipShape(RoundedRectangle(cornerRadius: 6)) }
        case .file:
            if let url = target.url { QuickLookView(url: url) }
            else { Text(target.title).hi(.noteStrong).foregroundStyle(Color.white) }
        }
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { v in
                if scale > 1 { offset = v.translation } else { drag = max(0, v.translation.height) }
            }
            .onEnded { v in
                if scale <= 1, v.translation.height > 120 { dismiss() }
                Motion.animate(Motion.smooth) { drag = 0 }
            }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            Text(target.meta).hi(.time).foregroundStyle(Color.white.opacity(0.8)).lineLimit(2)
            Spacer(minLength: 8)
            if let url = target.url { ShareLink(item: url) { Text(nL("Share")).hi(.margin) } }
            Button(nL("Delete")) { vm.delete(target.id); dismiss() }.hi(.margin)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.white)
        .padding(.horizontal, HiNote.gutter).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
    }
}

struct QuickLookView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> QLPreviewController {
        let c = QLPreviewController(); c.dataSource = context.coordinator; return c
    }
    func updateUIViewController(_ c: QLPreviewController, context: Context) {}
    func makeCoordinator() -> Coord { Coord(url: url) }
    final class Coord: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}

// MARK: - 相机（系统 UIImagePickerController；权限在首次拍照时由系统询问）

struct CameraPicker: UIViewControllerRepresentable {
    let onResult: (URL?) -> Void
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coord { Coord(onResult: onResult) }
    final class Coord: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onResult: (URL?) -> Void
        init(onResult: @escaping (URL?) -> Void) { self.onResult = onResult }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            var url: URL?
            if let img = info[.originalImage] as? UIImage, let d = img.jpegData(compressionQuality: 0.9) {
                let u = FileManager.default.temporaryDirectory.appendingPathComponent("cam-\(UUID().uuidString.prefix(8)).jpg")
                if (try? d.write(to: u)) != nil { url = u }
            }
            picker.dismiss(animated: true) { self.onResult(url) }
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { picker.dismiss(animated: true) { self.onResult(nil) } }
    }
}

// MARK: - 日期跳转：月历下拉 §3.4（不是页面，也不是 sheet）

struct CalendarDropdown: View {
    let rangeMode: Bool
    @Environment(NoteViewModel.self) private var vm
    @State private var month: Date = Date()
    @State private var rangeStart: Date?

    private var cal: Calendar { vm.calendar }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if !rangeMode { shortcuts }
            weekdays
            grid
            if rangeMode {
                Text(rangeStart == nil ? nL("Pick the first day") : nL("Pick the last day")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
            }
        }
        .padding(12)
        .frame(maxWidth: 340)
        .background(Color.sh.background, in: RoundedRectangle(cornerRadius: ShRadius.md))
        .overlay { RoundedRectangle(cornerRadius: ShRadius.md).strokeBorder(Color.sh.border, lineWidth: 1) }
        .padding(.horizontal, HiNote.gutter)
        .frame(maxWidth: .infinity, alignment: .center)
        .onAppear { month = cal.dateInterval(of: .month, for: vm.now)!.start }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Menu {
                ForEach(years, id: \.self) { y in
                    Button(String(y)) { setYear(y) }
                }
            } label: {
                Text(month.formatted(.dateTime.year().month(.wide))).hi(.stamp).foregroundStyle(Color.sh.foreground)
            }
            .accessibilityLabel(nL("Choose year"))
            Spacer()
            nav(.chevronLeft, label: nL("Previous month")) { shift(-1) }
            nav(.chevronRight, label: nL("Next month")) { shift(1) }
        }
    }

    private func nav(_ icon: LucideIcon, label: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Icon(icon, size: 16).frame(width: 36, height: 36).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(Color.sh.foreground).accessibilityLabel(label)
    }

    private var shortcuts: some View {
        HStack(spacing: 8) {
            HiChip(nL("Today")) { pick(vm.now) }
            HiChip(nL("Last week")) { pick(cal.date(byAdding: .day, value: -7, to: cal.dateInterval(of: .weekOfYear, for: vm.now)!.start)!) }
            HiChip(nL("Last month")) { pick(cal.dateInterval(of: .month, for: cal.date(byAdding: .month, value: -1, to: vm.now)!)!.start) }
        }
    }

    private var weekdays: some View {
        let syms = cal.veryShortStandaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                Text(syms[(first + i) % 7]).hi(.time).foregroundStyle(Color.sh.mutedForeground).frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private var grid: some View {
        let days = cells
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                if let d { cell(d) } else { Color.clear.frame(height: 38) }
            }
        }
    }

    private func cell(_ d: Date) -> some View {
        let has = vm.daysWithMemories.contains(d)
        let today = cal.isDate(d, inSameDayAs: vm.now)
        let selected = rangeStart.map { d == $0 } ?? false
        return Button { pick(d) } label: {
            VStack(spacing: 2) {
                Text("\(cal.component(.day, from: d))").hi(.time)
                    .foregroundStyle(has || rangeMode ? Color.sh.foreground : Color.sh.mutedForeground)
                Circle().fill(has ? Color.sh.foreground : Color.clear).frame(width: 3, height: 3)
            }
            .frame(maxWidth: .infinity, minHeight: 38)
            .background { if selected { RoundedRectangle(cornerRadius: 4).fill(Color.sh.accent) } }
            .overlay { if today { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.sh.border, lineWidth: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d.formatted(.dateTime.month(.wide).day()) + (has ? ", " + nL("has notes") : ""))
    }

    private var cells: [Date?] {
        guard let iv = cal.dateInterval(of: .month, for: month) else { return [] }
        let lead = (cal.component(.weekday, from: iv.start) - cal.firstWeekday + 7) % 7
        let n = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        let days: [Date?] = (0..<n).map { cal.date(byAdding: .day, value: $0, to: iv.start) }
        return Array(repeating: nil, count: lead) + days
    }

    private var years: [Int] {
        let y = cal.component(.year, from: vm.now)
        return Array(((y - 5)...y).reversed())
    }

    private func setYear(_ y: Int) {
        var c = cal.dateComponents([.month], from: month); c.year = y; c.day = 1
        if let d = cal.date(from: c) { month = d }
    }

    private func shift(_ n: Int) {
        if let d = cal.date(byAdding: .month, value: n, to: month) { Motion.animate(Motion.smoothOut(Motion.fast)) { month = d } }
    }

    private func pick(_ d: Date) {
        if rangeMode {
            if let s = rangeStart {
                let a = min(s, d), b = max(s, d)
                vm.customRange = cal.startOfDay(for: a)...cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: b))!.addingTimeInterval(-1)
                vm.rangePreset = .custom
                vm.showCustomRange = false
                vm.searchChanged()
            } else { rangeStart = d }
        } else {
            vm.jumpToDay(d)
        }
    }
}
