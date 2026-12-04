import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import HiCore

/// Fixtures drawn in code: a 1024 px watercolour-ish PNG, optionally with a 60 x 60 block of Hi's red (#F52717).
enum CardImageFixture {
    static func png(side: Int = 1024, redBlock: Bool = false) -> Data {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.98, green: 0.97, blue: 0.94, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let g = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0.66, green: 0.83, blue: 0.82, alpha: 1), CGColor(srgbRed: 0.94, green: 0.72, blue: 0.64, alpha: 0.2)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: side / 2, y: side / 2), startRadius: 0, endCenter: CGPoint(x: side / 2, y: side / 2), endRadius: CGFloat(side) * 0.4, options: [])
        if redBlock {
            ctx.setFillColor(CGColor(srgbRed: 245 / 255, green: 39 / 255, blue: 23 / 255, alpha: 1))
            ctx.fill(CGRect(x: 300, y: 300, width: 60, height: 60))
        }
        let img = ctx.makeImage()!
        let out = NSMutableData()
        let dst = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dst, img, nil)
        CGImageDestinationFinalize(dst)
        return out as Data
    }

    static func pixels(_ data: Data) -> (w: Int, h: Int, rgba: [UInt8]) {
        let src = CGImageSourceCreateWithData(data as CFData, nil)!
        let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        let w = img.width, h = img.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (w, h, buf)
    }
}

@Suite struct CardImageTests {
    @Test func downscalesTo512WithoutMetadata() throws {
        let out = try CardImage.process(CardImageFixture.png())
        #expect(out.pixelSide == 512)
        #expect(out.data.count <= 120_000, "\(out.data.count) bytes")
        #expect(["heic", "jpg"].contains(out.fileExtension))
        let src = try #require(CGImageSourceCreateWithData(out.data as CFData, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        #expect(props[kCGImagePropertyGPSDictionary] == nil)
        #expect(props[kCGImagePropertyExifDictionary] == nil)
        #expect((props[kCGImagePropertyPixelWidth] as? Int) == 512)
    }

    @Test func redIsMuted() throws {
        let out = try CardImage.process(CardImageFixture.png(redBlock: true))
        let p = CardImageFixture.pixels(out.data)
        var red = 0
        for i in stride(from: 0, to: p.rgba.count, by: 4) where CardImage.isRed(Int(p.rgba[i]), Int(p.rgba[i + 1]), Int(p.rgba[i + 2])) { red += 1 }
        #expect(red == 0)
        // The input really had red in it.
        let q = CardImageFixture.pixels(CardImageFixture.png(redBlock: true))
        var before = 0
        for i in stride(from: 0, to: q.rgba.count, by: 4) where CardImage.isRed(Int(q.rgba[i]), Int(q.rgba[i + 1]), Int(q.rgba[i + 2])) { before += 1 }
        #expect(before >= 3600)
    }

    @Test func jpegFallback() throws {
        let out = try CardImage.process(CardImageFixture.png(), preferHEIC: false)
        #expect(out.fileExtension == "jpg")
        #expect(out.pixelSide == 512)
    }

    @Test func garbageIsADecodeError() {
        #expect(throws: CardImage.ImageError.decode) { try CardImage.process(Data("not an image".utf8)) }
    }
}
