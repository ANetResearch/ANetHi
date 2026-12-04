import HiDesign
import SwiftUI

/// Hi's mark on the Stage (docs/design/ux-v4/32-round5.md, motion c): the official ANet smiley, full mark at 28 pt, light face on the light
/// paper and dark face in Dark Mode (`AnetSmiley(face: .auto)`), left edge on the text gutter, 16 pt above the first line Hi says.
///
/// Brand rules: the mark is never recoloured, rotated, stretched, scaled, shadowed or blurred, so it does not take part in the occupant
/// swap (blur + offset) and has no transition. Showing and hiding fade this container's opacity only (150 ms, showing waits for the
/// keyboard to settle); the mark inside is drawn
/// as is. Clear space: 24 pt gutter on the left, 16 pt to the text below, empty paper above and to the right (all >= 1/4 of 28 = 7).
/// Red keeps its meaning: the ring is the brand, it never appears as a dot, badge or alert. Decorative for VoiceOver (the greeting
/// and the answer are what is read).
struct HiStageMark: View {
    static let size: CGFloat = 28
    /// Mark bottom to the first line of the occupant.
    static let gap: CGFloat = 16

    let shown: Bool

    var body: some View {
        AnetSmiley(size: Self.size, face: .auto, clearSpace: false)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Out at once, back after the keyboard has settled (`HomeMetrics.keyboardSettle`, same as the greeting).
            .animation(shown ? Motion.td.easeInOut(Motion.td.quick).delay(HomeMetrics.keyboardSettle) : Motion.td.easeInOut(Motion.td.quick)) {
                $0.opacity(shown ? 1 : 0)
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}
