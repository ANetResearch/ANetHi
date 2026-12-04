import SwiftUI

/// The official ANet smiley, byte-identical SVGs in `Assets/Brand.xcassets` (Preserve Vector Data, universal, no appearance variants):
/// `AnetSmiley` = `anet-smiley-dark.svg`, `AnetSmileyLight` = `anet-smiley-light.svg`, `AnetSmileySmall` = the simplified small mark
/// (ring and tail thicker, 3 red corner nodes, eyes, smile).
/// Brand rules (anet-ref brand.html): full mark above 24 pt; at 16-24 pt the simplified small mark (owner decision, doc 30 / 31 D8);
/// clear space on every side >= 1/4 of the mark width; never recoloured, stretched, rotated, outlined, shadowed, glowed or gradient-filled.
/// Dark face on dark backgrounds and in the island, light face on light backgrounds (`face: .auto` follows the colour scheme;
/// the island passes `.dark` because it is always black). The small mark has the dark face only, so `face` is ignored at <= 24 pt.
/// This view therefore has no colour, rotation, scale, shadow or animation parameter, and never gets a transition.
/// `size` is the mark width (height follows the SVG aspect 1194:1210, the small mark keeps the same aspect and clear-space ratio).
/// With `clearSpace` the layout frame includes the 1/4 margin (so neighbours cannot crowd it); pass `false` where the container already
/// guarantees it (the Dynamic Island pill is 37 pt high, which leaves 6.5 pt above and below a 24 pt mark).
struct AnetSmiley: View {
    enum Face {
        case auto, dark, light
        /// The Dynamic Island (always black): the FULL official light face at every size, 16 pt included, never the small mark
        /// (owner approval 2026-12-05: on the black island the dark face's lines vanished).
        case island
    }

    // Private: product code names a mark only through `AnetSmiley(size:face:)`, so the size/face rule cannot be skipped.
    private static let darkAsset = "AnetSmiley"
    private static let lightAsset = "AnetSmileyLight"
    private static let smallAsset = "AnetSmileySmall"
    /// size <= 24 -> `AnetSmileySmall` (face ignored: dark only).
    static let smallThreshold: CGFloat = 24
    /// Small mark minimum; the full mark is only drawn above `smallThreshold`.
    static let minimumSize: CGFloat = 16
    /// width / height of the SVG viewBox.
    static let aspect: CGFloat = 1194.0 / 1210.0
    static let clearSpaceRatio: CGFloat = 0.25

    let size: CGFloat
    let face: Face
    let clearSpace: Bool
    @Environment(\.colorScheme) private var colorScheme

    init(size: CGFloat = 28, face: Face = .auto, clearSpace: Bool = true) {
        assert(size >= Self.minimumSize, "ANet smiley must be at least 16 pt")
        self.size = Self.clamped(size)
        self.face = face
        self.clearSpace = clearSpace
    }

    static func clamped(_ size: CGFloat) -> CGFloat { max(size, minimumSize) }

    /// Which imageset draws a mark of this width and face under this colour scheme.
    static func assetName(size: CGFloat, face: Face, colorScheme: ColorScheme) -> String {
        if face == .island { return lightAsset }
        if clamped(size) <= smallThreshold { return smallAsset }
        switch face {
        case .island: return lightAsset
        case .dark: return darkAsset
        case .light: return lightAsset
        case .auto: return colorScheme == .light ? lightAsset : darkAsset
        }
    }

    /// "AnetSmileySmall" | "AnetSmileyLight" | "AnetSmiley" for the current environment.
    var assetName: String { Self.assetName(size: size, face: face, colorScheme: colorScheme) }

    /// Height of the mark itself.
    var markHeight: CGFloat { size / Self.aspect }
    var margin: CGFloat { clearSpace ? size * Self.clearSpaceRatio : 0 }

    var body: some View {
        Image(assetName)
            .resizable()
            .interpolation(.high)
            .aspectRatio(Self.aspect, contentMode: .fit)
            .frame(width: size, height: markHeight)
            .padding(margin)
            .accessibilityLabel(Text(verbatim: hiL("ANet Hi")))
    }

    #if DEBUG
    /// DEBUG only, for the brand comparison page (`PresenceGallery -HiGalleryPage smiley`): the FULL mark with this face at any width,
    /// bypassing the small-mark rule, so it can be shown next to the small mark at 16-24 pt. Never use it in product UI
    /// (PresenceTests allows `galleryFullMark(` only in App/Sources/Debug/PresenceGallery.swift).
    enum GalleryFace { case dark, light }
    static func galleryFullMark(_ face: GalleryFace, size: CGFloat) -> some View {
        Image(face == .light ? lightAsset : darkAsset)
            .resizable()
            .interpolation(.high)
            .aspectRatio(aspect, contentMode: .fit)
            .frame(width: size, height: size / aspect)
    }
    #endif
}
