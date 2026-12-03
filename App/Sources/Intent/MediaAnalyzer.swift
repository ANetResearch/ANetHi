import AVFoundation
import Foundation
import HiIntent
import ImageIO
import UIKit
import Vision

/// 媒体信号（意图规格 §7）：图片 / 视频在**本机、离线**读出 OCR 文字与场景词，供输入框的意图判别当上下文。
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
        return await withLimit(imageLimit, fallback: .empty) { await analyze(image: image) }
    }

    static func analyze(image: CGImage) async -> MediaSignals {
        async let text = ScreenshotIngestor.ocr(image)
        async let labels = classify(image)
        let ocr = MediaOCR.join([await text ?? ""])
        let scene = SceneMapper.scenes(labels: await labels, ocr: ocr)
        return MediaSignals(ocr: ocr, scene: scene.isEmpty && !ocr.isEmpty ? [.other] : scene, frames: 1)
    }

    static func classify(_ image: CGImage) async -> [(identifier: String, confidence: Double)] {
        guard let obs = try? await ClassifyImageRequest().perform(on: image) else { return [] }
        return obs.prefix(12).map { ($0.identifier, Double($0.confidence)) }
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
