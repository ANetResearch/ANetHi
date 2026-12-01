import SwiftUI

/// 便笺字体角色（§2.2）：两种声音——你 = Sans 墨色；Hi = Mono 灰。mono 仅用于 margin / stamp / time / ID。
/// 全部 `relativeTo:` 随 Dynamic Type 缩放；`stamp`/`time` 封顶 `.xxxLarge`，`note`/`margin`/`answer` 到 AX5。
public enum HiTextRole: Sendable {
    case note, noteStrong, answer, margin, stamp, time

    static var isChinese: Bool { Locale.current.language.languageCode?.identifier == "zh" }

    var size: CGFloat {
        switch self {
        case .note, .noteStrong: 16
        case .answer: 15
        case .margin: Self.isChinese ? 13 : 12
        case .stamp: Self.isChinese ? 12 : 11
        case .time: 11
        }
    }
    /// 目标行高（pt）。
    var lineHeight: CGFloat {
        let zh = Self.isChinese
        switch self {
        case .note, .noteStrong: return zh ? 28 : 24
        case .answer: return zh ? 26 : 24
        case .margin: return zh ? 20 : 18
        case .stamp: return 13
        case .time: return 14
        }
    }
    var style: Font.TextStyle {
        switch self {
        case .note, .noteStrong: .body
        case .answer: .callout
        case .margin: .footnote
        case .stamp, .time: .caption2
        }
    }
    public var font: Font { font(plus: false) }
    /// `plus`：E4「批注字号 +1」——只放大 `.margin`（Hi 的批注），其余不变。
    func font(plus: Bool) -> Font {
        let size = self.size + (plus && self == .margin ? 1 : 0)
        switch self {
        case .note: return .custom("Geist-Regular", size: size, relativeTo: style)
        case .noteStrong: return .custom("Geist-SemiBold", size: size, relativeTo: style)
        case .answer: return .custom("Geist-Regular", size: size, relativeTo: style)
        case .margin: return .custom("GeistMono-Regular", size: size, relativeTo: style)
        case .stamp: return .custom("GeistMono-Medium", size: size, relativeTo: style)
        case .time: return .custom("GeistMono-Regular", size: size, relativeTo: style)
        }
    }
    var maxSize: DynamicTypeSize { (self == .stamp || self == .time) ? .xxxLarge : .accessibility5 }
}

public extension Font {
    static var hiNote: Font { HiTextRole.note.font }
    static var hiNoteStrong: Font { HiTextRole.noteStrong.font }
    static var hiAnswer: Font { HiTextRole.answer.font }
    static var hiMargin: Font { HiTextRole.margin.font }
    static var hiStamp: Font { HiTextRole.stamp.font }
    static var hiTime: Font { HiTextRole.time.font }
}

private struct HiTextStyle: ViewModifier {
    let role: HiTextRole
    @Environment(\.hiMarginPlus) private var plus
    @ScaledMetric private var spacing: CGFloat
    init(role: HiTextRole) {
        self.role = role
        _spacing = ScaledMetric(wrappedValue: max(0, role.lineHeight - role.size * 1.2), relativeTo: role.style)
    }
    func body(content: Content) -> some View {
        content
            .font(role.font(plus: plus))
            .lineSpacing(spacing)
            .tracking(role == .stamp ? role.size * 0.06 : 0)
            .dynamicTypeSize(...role.maxSize)
    }
}

public extension View {
    /// 套用便笺字体角色：字体 + 行高 + 字距 + Dynamic Type 上限。颜色另设。
    func hi(_ role: HiTextRole) -> some View { modifier(HiTextStyle(role: role)) }
}

// MARK: - 偏好（E4「显示」）

private struct HiMarginPlusKey: EnvironmentKey { static let defaultValue = false }
private struct HiEnterSavesKey: EnvironmentKey { static let defaultValue = true }

public extension EnvironmentValues {
    /// 批注字号 +1（E4「显示」）。
    var hiMarginPlus: Bool {
        get { self[HiMarginPlusKey.self] }
        set { self[HiMarginPlusKey.self] = newValue }
    }
    /// 回车 = 保存（默认）；false = 换行（用 ↑ 保存）。
    var hiEnterSaves: Bool {
        get { self[HiEnterSavesKey.self] }
        set { self[HiEnterSavesKey.self] = newValue }
    }
}
