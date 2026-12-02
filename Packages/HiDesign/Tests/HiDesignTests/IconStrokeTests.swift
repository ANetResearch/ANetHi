import CoreGraphics
import Testing
@testable import HiDesign

/// ICON-STD v1 (spec 10.3.1, 10.3.2, 10.3.10): size -> absolute stroke, pixel snap, Dynamic Type cap.
@Suite struct IconStrokeTests {
    @Test func baseStrokeTable() {
        #expect(IconStroke.base(12) == 1.5)
        #expect(IconStroke.base(16) == 1.5)
        #expect(IconStroke.base(20) == 1.75)
        #expect(IconStroke.base(24) == 2.0)
        #expect(IconStroke.base(28) == 2.0)
    }

    @Test func snapsToDevicePixels() {
        // 1.5 pt is 4.5 px at @3x: it must land on a whole pixel (5 px = 1.6667 pt); 1.75 -> 5.25 px -> 5 px.
        for scale in [1.0, 2.0, 3.0] as [CGFloat] {
            for size in IconStroke.allowedSizes {
                let w = IconStroke.forSize(size, displayScale: scale)
                let px = w * scale
                #expect(abs(px - px.rounded()) < 1e-9, "size \(size) @\(scale)x -> \(w) pt is not whole pixels")
                #expect(abs(w - IconStroke.base(size)) <= 0.5 / scale + 1e-9)
            }
        }
        #expect(abs(IconStroke.forSize(16, displayScale: 3) - 5.0 / 3.0) < 1e-9)
        #expect(IconStroke.forSize(16, displayScale: 2) == 1.5)
        #expect(IconStroke.forSize(20, displayScale: 2) == 2.0)
        #expect(IconStroke.forSize(24, displayScale: 3) == 2.0)
    }

    @Test func strokeIsMonotoneInSize() {
        let w = IconStroke.allowedSizes.map { IconStroke.forSize($0, displayScale: 3) }
        #expect(w == w.sorted())
    }

    @Test func forbiddenAndAllowedSizesAreDisjoint() {
        #expect(Set(IconStroke.allowedSizes).isDisjoint(with: IconStroke.forbiddenSizes))
        #expect(IconStroke.forbiddenSizes == [10, 11, 14])
        #expect(IconStroke.allowedSizes == [12, 16, 20, 24, 28])
    }

    @Test func dynamicTypeScalesSmallGlyphsAndCapsAt1p5() {
        #expect(IconStroke.scaledSize(16, factor: 1) == 16)
        #expect(IconStroke.scaledSize(16, factor: 1.25) == 20)
        #expect(IconStroke.scaledSize(16, factor: 3) == 24)       // capped at 1.5x
        #expect(IconStroke.scaledSize(12, factor: 3) == 18)
        #expect(IconStroke.scaledSize(20, factor: 3) == 20)       // 20 and above stay fixed
        #expect(IconStroke.scaledSize(16, factor: 0.8) == 16)     // never smaller than the token
    }

    @Test func strokeFollowsTheBaseTokenNotTheScaledSize() {
        // The stroke function takes the base token; a scaled 16 -> 24 glyph keeps the 16 pt stroke.
        let scaled = IconStroke.scaledSize(16, factor: 3)
        #expect(scaled == 24)
        #expect(IconStroke.forSize(16, displayScale: 3) != IconStroke.forSize(scaled, displayScale: 3))
    }
}

/// Gallery data (spec 10.3.9): no icon outside the allowed sizes, colours only from the standard tones.
@Suite struct IconGalleryTests {
    @Test func everyRoleRowUsesAnAllowedSize() {
        for r in IconStandard.roles { #expect(IconStroke.allowedSizes.contains(r.size), "\(r.role): \(r.size)") }
    }

    @Test func gallerySizesAreAllowed() {
        for s in IconStandard.gallerySizes { #expect(IconStroke.allowedSizes.contains(s)) }
        #expect(IconStandard.galleryScales == [1, 2, 3])
    }

    @Test func everySizeHasARole() {
        let used = Set(IconStandard.roles.map(\.size))
        #expect(used == Set(IconStroke.allowedSizes))
    }

    @Test func destructiveOnlyOnForgetDeleteRows() {
        for r in IconStandard.roles where r.tone == .destructive { #expect(r.role.contains("destructive")) }
    }

    @Test func everyRoleIconExistsInTheCatalogue() {
        for r in IconStandard.roles { #expect(LucideIcon.all.values.contains { $0.name == r.icon.name }, "\(r.icon.name)") }
    }
}
