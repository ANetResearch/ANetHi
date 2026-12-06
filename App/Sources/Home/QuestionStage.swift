import HiCore
import HiDesign
import SwiftUI

/// Hi asks one short question (`StageNotice.Kind.question`; round 6: a photo sent without words). Small and generic: what it is
/// about in one muted line (or nothing), the question, then 2-3 answers as quiet outline pills that wrap. Nothing else: the composer
/// below stays open for any other answer, typed or spoken.
struct QuestionStage: View {
    let driver: StageDriver
    let notice: StageNotice

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if let d = notice.detail { HiText(V4.render(d), .caption).lineLimit(2) }
                HiText(V4.render(notice.title), .display).stageBlock()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("stage.question")
            .accessibilityAddTraits(.isHeader)
            WrapRow(spacing: 8) {
                ForEach(Array(notice.actions.enumerated()), id: \.offset) { _, a in
                    ShButton(V4.render(a.title), variant: .outline, size: .default, shape: .pill) { driver.perform(a.id) }
                        .accessibilityIdentifier(a.id.replacingOccurrences(of: ":", with: "."))
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// Lays its children out left to right and wraps to a new row when the next one does not fit (the answers at 375 pt, long English).
struct WrapRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        for (i, p) in rows.origins.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (origins: [CGPoint], width: CGFloat, height: CGFloat) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (origins, widest, y + rowHeight)
    }
}
