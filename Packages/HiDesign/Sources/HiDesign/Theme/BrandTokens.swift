import SwiftUI

/// ANet 官方品牌色（anet-brand-colors.md v1.1）。**只增不改**：shadcn 令牌（`Color.sh.*`）不动。
/// - `logoRed` 只属于标志本身（笑脸资源里已带），界面不得用它；不得用 `accentRed` 代替标志红。
/// - `accentRed` 是界面强调红：App 里只表示「有东西在等你」（Needs Attention），不作成功 / 警告 / 错误色。
/// 用法：`Color.anet.accentRed`。
public enum HiBrandHex {
    public static let logoRed: UInt32 = 0xE93024
    public static let accentRed: UInt32 = 0xE60000
    public static let nearBlack: UInt32 = 0x0D0D0F
    public static let lightBackground: UInt32 = 0xF7F8FB
    public static let white: UInt32 = 0xFFFFFF
}

public struct HiBrandColors: Sendable {
    /// 标志红 `#E93024`（标志用色；界面里不要用）。
    public let logoRed = Color(light: HiBrandHex.logoRed, dark: HiBrandHex.logoRed)
    /// 界面强调红 `#E60000`（仅「有东西在等你」）。
    public let accentRed = Color(light: HiBrandHex.accentRed, dark: HiBrandHex.accentRed)
    /// 近黑 `#0D0D0F`。
    public let nearBlack = Color(light: HiBrandHex.nearBlack, dark: HiBrandHex.nearBlack)
    /// 浅灰背景 `#F7F8FB`。
    public let lightBackground = Color(light: HiBrandHex.lightBackground, dark: HiBrandHex.lightBackground)
    public let white = Color(light: HiBrandHex.white, dark: HiBrandHex.white)
    /// 品牌表面：浅色 = 浅灰背景，深色 = 近黑（锁屏 Live Activity 背板用）。
    public let surface = Color(light: HiBrandHex.lightBackground, dark: HiBrandHex.nearBlack)
    public init() {}
}

public extension Color {
    static let anet = HiBrandColors()
}
