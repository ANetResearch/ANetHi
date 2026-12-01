import HiCore
import HiDesign
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Hi Share：默认直接保存，不要标题、不要文件夹、不要确认页（R1）。
/// 只写 App Group spool，不联网、不开数据库；主 App 下次前台时入库（R8）。
/// 反馈卡用 HiDesign（shadcn Card + Lucide 图标 + 成功对勾绘制）。
@Observable
final class ShareState {
    enum Phase { case saving, saved, empty }
    var phase: Phase = .saving
}

struct ShareCard: View {
    let state: ShareState
    @State private var appear = false
    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                switch state.phase {
                case .saving: Icon(.loaderCircle, size: 28).spinning(true).foregroundStyle(Color.sh.mutedForeground)
                case .saved: AnimatedCheck(size: 28)
                case .empty: Icon(.circleAlert, size: 28).foregroundStyle(Color.sh.mutedForeground)
                }
            }
            .frame(height: 28)
            Text(label).font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground)
                .id(state.phase).transition(.blurFade(dy: 4))
        }
        .frame(width: 240, height: 120)
        .background(Color.sh.card, in: RoundedRectangle(cornerRadius: ShRadius.xl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ShRadius.xl, style: .continuous).strokeBorder(Color.sh.border))
        .shShadow(.lg)
        .scaleEffect(appear ? 1 : 0.96).opacity(appear ? 1 : 0)
        .animation(Motion.smoothOut(Motion.base), value: appear)
        .animation(Motion.smoothOut(Motion.base), value: state.phase)
        .onAppear { appear = true }
    }
    private var label: LocalizedStringKey {
        switch state.phase { case .saving: "Saving to ANet Hi…"; case .saved: "Saved to ANet Hi"; case .empty: "Nothing to save" }
    }
}

final class ShareViewController: UIViewController {
    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        HiDesign.bootstrap()
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: ShareCard(state: state))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            host.view.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            host.view.widthAnchor.constraint(equalToConstant: 260),
            host.view.heightAnchor.constraint(equalToConstant: 150),
        ])
        host.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task { await save() }
    }

    private func save() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        var ok = false
        do {
            ok = try await ShareCollector.collect(items: items)
        } catch {
            NSLog("HiShare failed: \(error)")
        }
        state.phase = ok ? .saved : .empty
        try? await Task.sleep(for: .milliseconds(ok ? 800 : 1200))
        extensionContext?.completeRequest(returningItems: nil)
    }
}

enum ShareCollector {
    /// 把分享内容整理为一个 spool 条目。返回是否保存了东西。
    static func collect(items: [NSExtensionItem]) async throws -> Bool {
        var url: URL?
        var texts: [String] = []
        var files: [(URL, String, String)] = []     // (临时文件, 文件名, mime)
        var kind: MemoryItem.Kind = .text

        for item in items {
            if let t = item.attributedContentText?.string, !t.isEmpty { texts.append(t) }
            for p in item.attachments ?? [] {
                if p.hasItemConformingToTypeIdentifier(UTType.url.identifier), url == nil,
                   let u = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                    if u.isFileURL { if let f = copy(u) { files.append(f) } } else { url = u; kind = .link }
                    continue
                }
                if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if let f = try await loadFile(p, type: .image) { files.append(f); kind = .photo }
                    continue
                }
                if p.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                    if let f = try await loadFile(p, type: .movie) { files.append(f); kind = .file }
                    continue
                }
                if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let t = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    // 国内 App 常把链接塞在文字里：提取第一个 URL。
                    if url == nil, let u = firstURL(in: t) { url = u; kind = .link }
                    texts.append(t)
                    continue
                }
                if p.hasItemConformingToTypeIdentifier(UTType.data.identifier) {
                    if let f = try await loadFile(p, type: .data) { files.append(f); kind = .file }
                }
            }
        }
        let text = texts.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: "\n")
        guard url != nil || !text.isEmpty || !files.isEmpty else { return false }
        if url == nil && files.isEmpty { kind = .text }

        let entry = Spool.Entry(kind: kind, entry: .shareExtension,
                                contentText: text.isEmpty ? nil : text,   // 分享来的文字是第三方内容
                                url: url?.absoluteString)
        try HiPaths.spool.write(entry) { dir in
            var out: [Spool.Entry.File] = []
            for (src, name, mime) in files {
                let dst = dir.appendingPathComponent(name)
                try? FileManager.default.removeItem(at: dst)
                try FileManager.default.moveItem(at: src, to: dst)
                out.append(.init(name: name, mime: mime))
            }
            return out
        }
        return true
    }

    static func firstURL(in s: String) -> URL? {
        let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        return d?.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))?.url
    }

    private static func copy(_ u: URL) -> (URL, String, String)? {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + u.lastPathComponent)
        guard (try? FileManager.default.copyItem(at: u, to: tmp)) != nil else { return nil }
        let mime = UTType(filenameExtension: u.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return (tmp, u.lastPathComponent, mime)
    }

    private static func loadFile(_ p: NSItemProvider, type: UTType) async throws -> (URL, String, String)? {
        let typeID = p.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: type) == true } ?? type.identifier
        return try await withCheckedThrowingContinuation { cont in
            _ = p.loadFileRepresentation(forTypeIdentifier: typeID) { url, err in
                guard let url else { cont.resume(returning: nil); return }
                // 回调返回后系统会删除该文件，所以要立刻拷走。
                let ut = UTType(typeID)
                let ext = url.pathExtension.isEmpty ? (ut?.preferredFilenameExtension ?? "bin") : url.pathExtension
                let name = (p.suggestedName ?? "shared") + "." + ext
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name)
                do {
                    try FileManager.default.copyItem(at: url, to: tmp)
                    cont.resume(returning: (tmp, name, ut?.preferredMIMEType ?? "application/octet-stream"))
                } catch { cont.resume(throwing: error) }
            }
        }
    }
}
