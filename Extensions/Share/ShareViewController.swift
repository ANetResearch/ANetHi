import HiCore
import HiDesign
import ImageIO
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private let model = ShareModel()
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        HiDesign.bootstrap()
        view.backgroundColor = .clear
        let root = ShareSlip(model: model, retry: { [weak self] in self?.start() },
                             cancel: { [weak self] in self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled)) },
                             done: { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) })
        let host = UIHostingController(rootView: root.frame(maxHeight: .infinity, alignment: .bottom).hiLanguage())
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        start()
    }

    private func start() {
        model.phase = .saving
        Task { await save() }
    }

    private func save() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        var preview: String?
        do {
            preview = try await ShareCollector.collect(items: items)
        } catch {
            NSLog("HiShare failed: \(error)")
        }
        guard let preview else {
            HiHaptics.error()
            withAnimation(Motion.smooth) { model.phase = .failed }
            return
        }
        model.preview = preview
        HiHaptics.success()
        withAnimation(Motion.smooth) { model.phase = .saved }
        try? await Task.sleep(for: .milliseconds(800))
        if !model.touched { extensionContext?.completeRequest(returningItems: nil) }
    }
}

enum ShareCollector {
    /// 把分享内容整理为一个 spool 条目。返回预览行（1 行）；没有可保存的内容返回 nil。
    static func collect(items: [NSExtensionItem]) async throws -> String? {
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
                    if var f = try await loadFile(p, type: .image) {
                        if let (small, mime) = downsample(f.0) {
                            try? FileManager.default.removeItem(at: f.0)
                            f = (small, (f.1 as NSString).deletingPathExtension + ".jpg", mime)
                        }
                        files.append(f); kind = .photo
                    }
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
        guard url != nil || !text.isEmpty || !files.isEmpty else { return nil }
        if url == nil && files.isEmpty { kind = .text }

        // 内存预算：文字 ≤2MB；图片降采样；视频 / 文件只拷贝（不解码）。
        let capped = text.utf8.count > maxText ? String(decoding: text.utf8.prefix(maxText), as: UTF8.self) : text
        let entry = Spool.Entry(kind: kind, entry: .shareExtension,
                                contentText: capped.isEmpty ? nil : capped,   // 分享来的文字是第三方内容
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
        return previewLine(url: url, text: capped, files: files.map { $0.1 })
    }

    static let maxText = 2 * 1024 * 1024

    static func previewLine(url: URL?, text: String, files: [String]) -> String {
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        let host = url?.host()?.replacingOccurrences(of: "www.", with: "")
        if let host { return first.isEmpty || first == url?.absoluteString ? host : "\(first.prefix(40))  \(host)" }
        if !first.isEmpty { return String(first.prefix(80)) }
        if let f = files.first { return files.count > 1 ? "\(f) +\(files.count - 1)" : f }
        return ""
    }

    /// 大图降采样到长边 ≤2560 的 JPEG（ImageIO 缩略图路径，不解码整图）。
    static func downsample(_ src: URL) -> (URL, String)? {
        guard let s = CGImageSourceCreateWithURL(src as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 2560]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(s, 0, opts as CFDictionary) else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        guard let d = CGImageDestinationCreateWithURL(out as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, cg, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(d) ? (out, "image/jpeg") : nil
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
