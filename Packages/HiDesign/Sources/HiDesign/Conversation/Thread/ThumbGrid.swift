import SwiftUI

/// 截图爆发（>= 3 张 60 s 内）：2 x 2 方格，每格 84 pt、间距 12 pt。每格单独可点（打开查看器），说明文字不可点。
public struct ThumbGrid<Cell: View>: View {
    let count: Int
    let side: CGFloat
    let gap: CGFloat
    let cell: (Int) -> Cell

    public init(count: Int, side: CGFloat = 84, gap: CGFloat = 12, @ViewBuilder cell: @escaping (Int) -> Cell) {
        self.count = min(4, count); self.side = side; self.gap = gap; self.cell = cell
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: gap) {
            ForEach(0..<((count + 1) / 2), id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { col in
                        let i = row * 2 + col
                        if i < count { cell(i).frame(width: side, height: side) }
                    }
                }
            }
        }
    }
}
