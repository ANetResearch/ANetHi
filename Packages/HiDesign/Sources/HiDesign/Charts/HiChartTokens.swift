import SwiftUI

/// lieflat-charts 风格的灰阶图表令牌（规格 2.1 / 2.8）。**只风格参考**（PolyForm NC，不拷代码）。
/// 最深 = 最重要；仅用于装饰性图形，文字一律 `mutedForeground`。
public enum HiChartTokens {
    public static let lightLadder: [UInt32] = [0x0A0A0A, 0x404040, 0x525252, 0x737373, 0xA3A3A3, 0xD4D4D4, 0xE5E5E5]
    public static let darkLadder: [UInt32] = [0xFAFAFA, 0xE5E5E5, 0xD4D4D4, 0xA3A3A3, 0x737373, 0x525252, 0x404040]

    /// 第 i 级（0 = 最深 / 最重要）。
    public static func ladder(_ i: Int) -> Color {
        let n = min(max(i, 0), 6)
        return Color(light: lightLadder[n], dark: darkLadder[n])
    }
    /// 5 级取 0、1、3、4、6。
    public static let fiveStep = [0, 1, 3, 4, 6]
    public static func series(_ i: Int, of count: Int) -> Color {
        count <= 5 ? ladder(fiveStep[min(i, 4)]) : ladder(min(i, 6))
    }

    public static let hairline: CGFloat = 0.6      // Lupi hairline data
    public static let glance: CGFloat = 2          // Glance 描边
    public static let grid: CGFloat = 0.5          // 水平网格线
    public static let minBarWidth: CGFloat = 6
}
