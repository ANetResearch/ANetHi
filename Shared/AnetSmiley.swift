import SwiftUI

/// The official ANet smiley, byte-identical SVGs in `Assets/Brand.xcassets` (Preserve Vector Data, universal, no appearance variants):
/// `AnetSmiley` = `anet-smiley-dark.svg`, `AnetSmileyLight` = `anet-smiley-light.svg`, `AnetSmileySmall` = the simplified small mark
/// (ring and tail thicker, 3 red corner nodes, eyes, smile).
/// Brand rules (anet-ref brand.html): full mark above 24 pt; at 16-24 pt the simplified small mark (owner decision, doc 30 / 31 D8);
/// clear space on every side >= 1/4 of the mark width; never recoloured, stretched, rotated, outlined, shadowed, glowed or gradient-filled.
/// Dark face on dark backgrounds, light face on light backgrounds (`face: .auto` follows the colour scheme).
/// The Dynamic Island is the one exception (owner approval 2026-12-05, doc 31 4.3 / 4.4): it is always black and the dark face's black
/// network lines vanished on it, so the island passes `face: .island`, which draws the FULL light face (white body, black lines and eyes)
/// at every size, 16-24 pt included, never the small mark. The small mark has the dark face only, so `.auto` / `.dark` / `.light` are
/// ignored at <= 24 pt.
/// This view has no colour, rotation, scale, shadow or animation parameter, and never gets a transition of its own. In the island only,
/// `PresenceMark` moves the whole mark on a state change (owner approval 2026-12-05: a nod when the task needs you, a bounce when it is done;
/// translation and uniform scale inside a system transition, under a second, never looping, never recoloured or rotated).
/// `size` is the mark width (height follows the SVG aspect 1194:1210, the small mark keeps the same aspect and clear-space ratio).
/// With `clearSpace` the layout frame includes the 1/4 margin (so neighbours cannot crowd it); pass `false` where the container already
/// guarantees it (the compact island: `PresenceMark` keeps the 1/4 clear space inside the pill by its size and inset).
struct AnetSmiley: View {
    enum Face {
        case auto, dark, light
        /// The Dynamic Island (always black): the FULL official light face at every size, 16 pt included, never the small mark
        /// (owner approval 2026-12-05: on the black island the dark face's lines vanished). Use it nowhere else.
        case island
    }

    // Private: product code names a mark only through `AnetSmiley(size:face:)`, so the size/face rule cannot be skipped.
    private static let darkAsset = "AnetSmiley"
    private static let lightAsset = "AnetSmileyLight"
    private static let smallAsset = "AnetSmileySmall"
    /// size <= 24 -> `AnetSmileySmall` (face ignored: dark only), except `.island`.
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
        if face == .island { return lightAsset }                  // the island exception: the full light face at every size
        if clamped(size) <= smallThreshold { return smallAsset }
        switch face {
        case .light: return lightAsset
        case .auto: return colorScheme == .light ? lightAsset : darkAsset
        case .dark, .island: return darkAsset                     // (.island returned above)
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
