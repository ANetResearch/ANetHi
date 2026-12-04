import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The stored card picture (doc 31 section 3.3): a 512 px sRGB thumbnail with Hi's alert red muted, HEIC (JPEG fallback), no metadata.
public enum CardImage {
    public static let side = 512
    public static let heicQuality = 0.72
    public static let jpegQuality = 0.8

    public struct Output: Sendable, Equatable {
        public var data: Data
        /// `heic` or `jpg`.
        public var fileExtension: String
        public var pixelSide: Int
    }

    public enum ImageError: Error, Equatable { case decode, encode }

    /// `scripts/check-red.py`'s `is_red`: Hi's red (#F52717 / #FF3B2B and their neighbours).
    public static func isRed(_ r: Int, _ g: Int, _ b: Int) -> Bool { r >= 235 && (25...75).contains(g) && (8...65).contains(b) }

    /// Decode, downscale, mute red, encode. The 1024 px input never lands anywhere.
    public static func process(_ input: Data, preferHEIC: Bool = true) throws -> Output {
        guard let src = CGImageSourceCreateWithData(input as CFData, nil) else { throw ImageError.decode }
        let opts: [CFString: Any] = [kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { throw ImageError.decode }
        let muted = try muteRed(thumb)
        if preferHEIC, let d = encode(muted, type: UTType.heic, quality: heicQuality) { return Output(data: d, fileExtension: "heic", pixelSide: max(muted.width, muted.height)) }
        guard let d = encode(muted, type: UTType.jpeg, quality: jpegQuality) else { throw ImageError.encode }
        return Output(data: d, fileExtension: "jpg", pixelSide: max(muted.width, muted.height))
    }

    /// Redraws the image in sRGB and moves every pixel near the alert red out of that window (no second paid call).
    /// The window muted here is a little wider than `isRed`, so lossy encoding cannot push a neighbour back in.
    public static func muteRed(_ image: CGImage) throws -> CGImage {
        let w = image.width, h = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { throw ImageError.decode }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { throw ImageError.decode }
        let p = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            let r = Int(p[i]), g = Int(p[i + 1]), b = Int(p[i + 2])
            if r >= 225 && (15...85).contains(g) && b <= 75 {
                p[i + 1] = UInt8(max(g, 96))
                p[i + 2] = UInt8(max(b, 88))
            }
        }
        guard let out = ctx.makeImage() else { throw ImageError.decode }
        return out
    }

    static func encode(_ image: CGImage, type: UTType, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dst), out.length > 0 else { return nil }
        return out as Data
    }
}

extension CardImage {
    /// PNG of a stored picture (the live test hands it to `scripts/check-red.py`).
    static func pngForCheck(_ data: Data) throws -> Data {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let d = encode(img, type: .png, quality: 1) else { throw ImageError.encode }
        return d
    }
}
