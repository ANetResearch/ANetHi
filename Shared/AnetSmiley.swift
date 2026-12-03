import SwiftUI

/// The official ANet smiley (`anet-smiley-dark.svg`, byte-identical, in `Assets/Brand.xcassets`, Preserve Vector Data).
/// Brand rules (anet-ref brand.html): minimum 24 pt; clear space on every side >= 1/4 of the mark width; never recoloured,
/// stretched, rotated, outlined, shadowed, glowed or gradient-filled. The dark-face version is used on every background.
/// This view therefore has no colour, rotation, scale, shadow or animation parameter, and never gets a transition.
/// `size` is the mark width (height follows the SVG aspect 1194:1210). With `clearSpace` the layout frame includes the 1/4 margin
/// (so neighbours cannot crowd it); pass `false` where the container already guarantees it (the Dynamic Island pill is 37 pt high,
/// which leaves 6.5 pt above and below a 24 pt mark).
struct AnetSmiley: View {
    static let assetName = "AnetSmiley"
    static let minimumSize: CGFloat = 24
    /// width / height of the SVG viewBox.
    static let aspect: CGFloat = 1194.0 / 1210.0
    static let clearSpaceRatio: CGFloat = 0.25

    let size: CGFloat
    let clearSpace: Bool

    init(size: CGFloat = AnetSmiley.minimumSize, clearSpace: Bool = true) {
        assert(size >= Self.minimumSize, "ANet smiley must be at least 24 pt")
        self.size = max(size, Self.minimumSize)
        self.clearSpace = clearSpace
    }

    /// Height of the mark itself.
    var markHeight: CGFloat { size / Self.aspect }
    var margin: CGFloat { clearSpace ? size * Self.clearSpaceRatio : 0 }

    var body: some View {
        Image(Self.assetName)
            .resizable()
            .interpolation(.high)
            .aspectRatio(Self.aspect, contentMode: .fit)
            .frame(width: size, height: markHeight)
            .padding(margin)
            .accessibilityLabel(Text(verbatim: hiL("ANet Hi")))
    }
}
