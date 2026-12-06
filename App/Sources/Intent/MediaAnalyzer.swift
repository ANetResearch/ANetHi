import AVFoundation
import CoreImage
import Foundation
import HiIntent
import ImageIO
import UIKit
import Vision

/// 媒体信号（意图规格 §7）：图片 / 视频在**本机、离线**读出 OCR 文字与场景词，供输入框的意图判别当上下文；
/// 图片另有条码 / QR、文档轮廓、人脸个数（§7.1 照片的问题用）。
/// - 图片：`RecognizeTextRequest`（准确、zh-Hans + en-US、语言纠正，与 `ScreenshotIngestor` 同一份配置）+ `ClassifyImageRequest`，分类标签经 `SceneMapper` 固定查表，再加 OCR 启发式。
/// - 视频：至多 6 个关键帧（第一、最后、均匀；`AVAssetImageGenerator`），逐帧 OCR，OCR 文字近似重复的帧跳过，文字按行合并；场景取第一帧。
/// - 预算：图片 <= 400 ms（A15）、视频 <= 1.5 s 为目标；这里再设硬上限（图片 1.5 s、视频 3 s），超时返回已有的部分。在附件加入时跑（不是发送时），结果缓存在附件上。
/// - 隐私：从不上传；调用方只拿文字与场景词，原图 / 原视频不进任何提示。
nonisolated enum MediaAnalyzer {
    static let imageLimit: TimeInterval = 1.5
    static let videoLimit: TimeInterval = 3.0
    /// OCR 前把长边压到这么多像素：12 MP 的照片直接 OCR 会慢，文字识别用不着那么大。
    static let maxPixel = 2000

    // MARK: 图片

    static func analyze(imageAt url: URL) async -> MediaSignals {
        guard let image = downsampled(url: url, maxPixel: maxPixel) else { return .empty }
        // Past the limit, what has finished is kept (the first Vision use after launch loads its models and can take longer than the
        // limit; the text is usually back first). Before round 6 a slow classifier threw the OCR away too.
        let partial = PartialImage()
        let full: MediaSignals? = await withLimit(imageLimit, fallback: nil) { await analyze(image: image, into: partial) }
        return full ?? partial.signals
    }

    /// One image, all on the device and in parallel: text (zh-Hans + en), classification labels, barcodes / QR codes, a document
    /// outline, and faces as a count (never identified). What the photo question offers comes from these (`PhotoQuestion`).
    static func analyze(image: CGImage, into partial: PartialImage = PartialImage()) async -> MediaSignals {
        async let text: Void = partial.set(ocr: MediaOCR.join([await ScreenshotIngestor.ocr(image) ?? ""]))
        async let labels: Void = partial.set(labels: await classify(image))
        async let codes: Void = partial.set(codes: await barcodes(image))
        async let faces: Void = partial.set(faces: await faceCount(image))
        async let document: Void = partial.set(document: await hasDocument(image))
        _ = await (text, labels, codes, faces, document)
        return partial.signals
    }

    /// The results of one image's requests as they finish (read at the limit, or at the end).
    nonisolated final class PartialImage: @unchecked Sendable {
        private let lock = NSLock()
        private var ocr = "", labels: [(identifier: String, confidence: Double)] = [], codes: [String] = [], faces = 0, document = false
        func set(ocr v: String) { lock.withLock { ocr = v } }
        func set(labels v: [(identifier: String, confidence: Double)]) { lock.withLock { labels = v } }
        func set(codes v: [String]) { lock.withLock { codes = v } }
        func set(faces v: Int) { lock.withLock { faces = v } }
        func set(document v: Bool) { lock.withLock { document = v } }
        var signals: MediaSignals {
            lock.withLock {
                let scene = SceneMapper.scenes(labels: labels, ocr: ocr)
                return MediaSignals(ocr: ocr, scene: scene.isEmpty && !ocr.isEmpty ? [.other] : scene, frames: 1, codes: codes, faces: faces, document: document)
            }
        }
    }

    static func classify(_ image: CGImage) async -> [(identifier: String, confidence: Double)] {
        guard let obs = try? await ClassifyImageRequest().perform(on: image) else { return [] }
        return obs.prefix(12).map { ($0.identifier, Double($0.confidence)) }
    }

    /// QR codes and barcodes: their payloads, de-duplicated, at most 3. Vision first; when it finds nothing (its barcode model is not
    /// available everywhere, e.g. the simulator), Core Image's QR detector, also on the device.
    static func barcodes(_ image: CGImage) async -> [String] {
        var payloads: [String] = []
        if let obs = try? await DetectBarcodesRequest().perform(on: image) { payloads = obs.compactMap(\.payloadString) }
        if payloads.isEmpty {
            let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
            payloads = (detector?.features(in: CIImage(cgImage: image)) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        }
        var out: [String] = []
        for p in payloads.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !p.isEmpty && !out.contains(p) { out.append(p) }
        return Array(out.prefix(3))
    }

    /// Faces: how many, nothing else. No landmarks, no prints, nothing stored.
    static func faceCount(_ image: CGImage) async -> Int {
        (try? await DetectFaceRectanglesRequest().perform(on: image))?.count ?? 0
    }

    /// A document outline (paper, a receipt, a page) that fills a fair part of the photo.
    static func hasDocument(_ image: CGImage) async -> Bool {
        guard let o = try? await DetectDocumentSegmentationRequest().perform(on: image) else { return false }
        let r = o.boundingBox.cgRect
        return o.confidence >= 0.6 && r.width * r.height >= 0.15
    }

    // MARK: 视频

    static func analyze(videoAt url: URL) async -> MediaSignals {
        await withLimit(videoLimit, fallback: .empty) {
            let asset = AVURLAsset(url: url)
            let duration = (try? await asset.load(.duration).seconds) ?? 0
            let times = MediaOCR.keyframeTimes(duration: duration).map { CMTime(seconds: $0, preferredTimescale: 600) }
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            // 允许落在附近的关键帧上（快），但不要差得太远，否则稀疏关键帧的视频会 6 帧都取到同一张。
            gen.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
            gen.maximumSize = CGSize(width: maxPixel, height: maxPixel)
            var texts: [String] = []
            var first: CGImage?
            for time in times {
                if Task.isCancelled { break }
                guard let cg = try? await gen.image(at: time).image else { continue }
                if first == nil { first = cg }
                texts.append(await ScreenshotIngestor.ocr(cg) ?? "")
            }
            let kept = MediaOCR.dedupeFrames(texts)
            let ocr = MediaOCR.join(kept)
            var labels: [(identifier: String, confidence: Double)] = []
            if let first { labels = await classify(first) }
            let scene = SceneMapper.scenes(labels: labels, ocr: ocr)
            return MediaSignals(ocr: ocr, scene: scene.isEmpty && !ocr.isEmpty ? [.other] : scene, frames: texts.count)
        }
    }

    // MARK: 辅助

    /// ImageIO 缩略图（不把整张大图解码进内存）。
    static func downsampled(url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// 限时：`seconds` 内没做完就返回 `fallback`，工作任务被取消（Vision 请求自己结束后结果丢弃）。
    /// 用无结构的任务竞赛而不是任务组：任务组离开作用域要等所有子任务结束，不响应取消的 Vision 调用会让限时失效。
    static func withLimit<T: Sendable>(_ seconds: TimeInterval, fallback: T, _ work: @escaping @Sendable () async -> T) async -> T {
        await withCheckedContinuation { (cont: CheckedContinuation<T, Never>) in
            let once = Once(cont)
            let job = Task.detached(priority: .userInitiated) { once.resume(await work()) }
            Task.detached {
                try? await Task.sleep(for: .seconds(seconds))
                if once.resume(fallback) { job.cancel() }
            }
        }
    }

    nonisolated private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<T, Never>?
        init(_ c: CheckedContinuation<T, Never>) { cont = c }
        @discardableResult func resume(_ v: T) -> Bool {
            let c = lock.withLock { () -> CheckedContinuation<T, Never>? in defer { cont = nil }; return cont }
            guard let c else { return false }
            c.resume(returning: v)
            return true
        }
    }
}
