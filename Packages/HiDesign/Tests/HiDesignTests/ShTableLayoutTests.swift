import SwiftUI
import Testing
@testable import HiDesign

@Suite struct ShTableLayoutTests {
    @Test func widthsSumToTotalMinusSpacing() {
        let w = ShTableLayout.widths(weights: [1.6, 1, 1], total: 396)
        #expect(abs(w.reduce(0, +) + 2 * ShTableLayout.spacing - 396) < 0.001)
        #expect(w[0] > w[1] && w[1] == w[2])
    }
    @Test func weightsFavourTheLeadingTextColumn() {
        let cols = [ShTableColumn(title: "Field"), ShTableColumn(title: "Sent as", mono: true), ShTableColumn(title: "Status")]
        #expect(ShTableLayout.weights(cols) == [1.6, 1, 1])
        #expect(ShTableLayout.weights([ShTableColumn(title: "N", alignment: .trailing, mono: true)]) == [1])
    }
    @Test func atMostThreeColumnsOnPhone() { #expect(ShTableLayout.maxColumns == 3) }
    @Test func rowsAreAtLeastTouchHeight() { #expect(ShTableLayout.rowMinHeight >= 44) }
    @Test func twoColumnTableGivesTheTextColumnMore() {
        let cols = [ShTableColumn(title: "A"), ShTableColumn(title: "B", alignment: .trailing, mono: true)]
        let w = ShTableLayout.widths(weights: ShTableLayout.weights(cols), total: 380)
        #expect(w[0] > w[1])
    }
    @Test func emptyWeights() { #expect(ShTableLayout.widths(weights: [], total: 100).isEmpty) }
}
