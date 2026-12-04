import Foundation
import ImageIO
import SwiftUI

/// One loader for every card picture (doc 31, 1.3): an ImageIO thumbnail decode **off the main thread** at 3x the displayed side
/// (`kCGImageSourceThumbnailMaxPixelSize`), cached in an `NSCache` keyed by URL and size (`countLimit` 48).
/// Every new picture has a new file name (doc 31 D7), so a URL key never shows a stale picture. Home and Moments share it.
public final class CardImageLoader: @unchecked Sendable {
    public static let shared = CardImageLoader()

    private struct Decoded: @unchecked Sendable { let image: CGImage? }
    private final class Box: NSObject { let image: CGImage; init(_ i: CGImage) { image = i } }
    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 48
        return c
    }()

    public init() {}

    /// Pixel size for a displayed side in points (3x, whatever the screen scale, so a 2x device still gets a crisp card).
    public static func pixels(forSide side: CGFloat) -> Int { max(1, Int((side * 3).rounded(.up))) }

    private func key(_ url: URL, _ px: Int) -> NSString { "\(px)|\(url.absoluteString)" as NSString }

    /// A cached picture, if there is one (synchronous; never decodes).
    public func cached(_ url: URL, side: CGFloat) -> CGImage? {
        cache.object(forKey: key(url, Self.pixels(forSide: side)))?.image
    }

    /// The picture at `url`, decoded off the main thread. `nil` when the file is missing or unreadable.
    public func image(_ url: URL, side: CGFloat) async -> CGImage? {
        let px = Self.pixels(forSide: side)
        let k = key(url, px)
        if let hit = cache.object(forKey: k) { return hit.image }
        let decoded = await Task.detached(priority: .userInitiated) { Decoded(image: Self.decode(url, maxPixel: px)) }.value.image
        if let decoded { cache.setObject(Box(decoded), forKey: k) }
        return decoded
    }

    /// ImageIO thumbnail decode. Never on the main thread (asserted under DEBUG: the Moments performance check, doc 31 6.2).
    static func decode(_ url: URL, maxPixel: Int) -> CGImage? {
        #if DEBUG
        assert(!Thread.isMainThread, "CardImageLoader decodes off the main thread")
        #endif
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}
