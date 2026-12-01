import Foundation
import HiCore
import Photos
import UIKit
import Vision

/// Hi Snap：按水位线从相册"截屏"智能相簿取新截图 → 存入 Vault → OCR。
/// 不依赖 Shortcuts 截屏自动化传图；自动化只负责及时唤醒（design v1 §4 #2）。
final class ScreenshotIngestor {
    private let vault: Vault
    private let watermarkKey = "screenshots.watermark"
    private var running = false

    init(vault: Vault) { self.vault = vault }

    var authorized: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized }

    /// 首次使用时才请求权限（R5）。`prompt=false` 时不弹窗，只在已授权时工作。
    @discardableResult
    func ingestNew(prompt: Bool = false) async throws -> Int {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined && prompt { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        guard status == .authorized || status == .limited, !running else { return 0 }
        running = true
        defer { running = false }

        // 首次启用：水位线设为"现在"，不导入历史截图（历史导入是单独功能）。
        guard let wm = try vault.value(for: watermarkKey).flatMap(Double.init) else {
            try vault.setValue(String(Date().timeIntervalSince1970), for: watermarkKey)
            return 0
        }
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0 AND creationDate > %@",
                                     PHAssetMediaSubtype.photoScreenshot.rawValue, Date(timeIntervalSince1970: wm) as NSDate)
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let assets = PHAsset.fetchAssets(with: .image, options: opts)
        var newest = wm
        var count = 0
        for i in 0..<assets.count {
            let a = assets.object(at: i)
            let id = "shot_" + a.localIdentifier.replacingOccurrences(of: "/", with: "_")
            if try vault.get(id: id) != nil { continue }      // 去重：同一相册资源只收一次
            guard let data = await imageData(a) else { continue }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(id).heic")
            try data.write(to: tmp)
            let (path, bytes) = try vault.importFile(tmp, preferredName: "\(id).heic")
            var item = MemoryItem(id: id, kind: .screenshot, capturedAt: a.creationDate ?? Date(), entry: .screenshotAutomation,
                                  assets: [.init(role: .original, path: path, mime: "image/heic", bytes: bytes)])
            item.contentText = await Self.ocr(data)
            item.title = Titler.title(for: item)
            try vault.upsert(item)
            count += 1
            newest = max(newest, (a.creationDate ?? Date()).timeIntervalSince1970)
        }
        try vault.setValue(String(newest), for: watermarkKey)
        return count
    }

    private func imageData(_ asset: PHAsset) async -> Data? {
        await withCheckedContinuation { cont in
            let o = PHImageRequestOptions()
            o.isNetworkAccessAllowed = true
            o.deliveryMode = .highQualityFormat
            o.version = .current
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: o) { data, _, _, _ in
                cont.resume(returning: data)
            }
        }
    }

    /// 端侧 OCR（中英）。截图里的文字属于第三方内容，进 contentText，不会成为指令。
    static func ocr(_ data: Data) async -> String? {
        var req = RecognizeTextRequest()
        req.recognitionLanguages = [Locale.Language(identifier: "zh-Hans"), Locale.Language(identifier: "en-US")]
        req.recognitionLevel = .accurate
        guard let obs = try? await req.perform(on: data) else { return nil }
        let text = obs.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }
}
