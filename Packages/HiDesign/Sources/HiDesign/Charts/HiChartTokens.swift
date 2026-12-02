import HiCore
import SwiftUI

/// lieflat-charts 风格的灰阶图表令牌（规格 2.1 / 2.8）。**只风格参考**（PolyForm NC，不拷代码）：数值与纪律在 SwiftUI 里重写。
/// 最深 = 最重要；仅用于装饰性图形，文字一律 `mutedForeground`。
public enum HiChartTokens {
    public static let lightLadder: [UInt32] = [0x0A0A0A, 0x404040, 0x525252, 0x737373, 0xA3A3A3, 0xD4D4D4, 0xE5E5E5]
    public static let darkLadder: [UInt32] = [0xFAFAFA, 0xE5E5E5, 0xD4D4D4, 0xA3A3A3, 0x737373, 0x525252, 0x404040]
    public static let lightBackground: UInt32 = 0xFFFFFF
    public static let darkBackground: UInt32 = 0x0A0A0A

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

    /// 揭示动效：首次绘制 500 ms smooth-out；条形 / 梯级行错开 40 ms，点错开 12 ms（规格 2.8）。
    public static let reveal: Double = 0.5
    public static let barStagger: Double = 0.04
    public static let dotStagger: Double = 0.012

    // MARK: 对比度（纯函数，测试用）

    /// WCAG 相对亮度。
    public static func luminance(_ hex: UInt32) -> Double {
        func ch(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * ch((hex >> 16) & 0xFF) + 0.7152 * ch((hex >> 8) & 0xFF) + 0.0722 * ch(hex & 0xFF)
    }
    public static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

/// 图表数字格式（规格 2.8）：随语言的 `NumberFormatter`；> 9,999 用紧凑写法（12.4k）；真正的减号；单位写在标签里。
public enum HiChartFormat {
    @MainActor public static func number(_ v: Double, locale: Locale = .hi) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.minusSign = "\u{2212}"
        if abs(v) > 9_999 {
            let k = v / 1000
            f.maximumFractionDigits = 1; f.minimumFractionDigits = 0
            return (f.string(from: NSNumber(value: k)) ?? "\(k)") + "k"
        }
        f.maximumFractionDigits = v == v.rounded() ? 0 : 1
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }
    /// 不依赖主线程的版本（固定 POSIX 语言环境，测试用）。
    public static func plain(_ v: Double) -> String {
        if abs(v) > 9_999 {
            let s = String(format: "%.1f", v / 1000)
            return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s).replacingOccurrences(of: "-", with: "\u{2212}") + "k"
        }
        let s = v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
        return s.replacingOccurrences(of: "-", with: "\u{2212}")
    }
}

/// cubic-bezier 缓动求值（transitions.dev 的 smooth-out 等；同一曲线供 `Canvas` 绘制的揭示动画用）。
public struct HiBezierEase: Sendable {
    let x1, y1, x2, y2: Double
    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) { self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2 }
    public static let smoothOut = HiBezierEase(0.22, 1, 0.36, 1)
    public func value(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        // 解 bx(t) = x（牛顿 + 二分兜底），再取 by(t)。
        func bx(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t }
        func by(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<40 {
            let v = bx(t)
            if abs(v - x) < 1e-6 { break }
            if v < x { lo = t } else { hi = t }
            t = (lo + hi) / 2
        }
        return by(t)
    }
}
