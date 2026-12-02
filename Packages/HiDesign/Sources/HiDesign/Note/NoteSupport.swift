import HiCore
import SwiftUI
import UIKit

// MARK: - 本地化（String Catalog 表 "HiDesign"）

/// 取 HiDesign 表内文案。源码写英文，译文在 Resources/HiDesign.xcstrings（en + zh-Hans）。
/// UX v3：经 `AppLanguage` 自管 lproj 查表（`Bundle.module.hi`），随 App 内语言实时切换，与系统语言无关。
func hiL(_ key: String.LocalizationValue) -> String {
    String(localized: key, table: "HiDesign", bundle: Bundle.module.hi, locale: .hi)
}

// MARK: - 触感（§7.1）

@MainActor public enum HiHaptics {
    public static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    public static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    public static func rigid() { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
    public static func impactMedium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    public static func impactLight() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    public static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    public static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    public static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    public static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

// MARK: - 落笔：新内容入场（§2.6）

private struct HiLandModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let active: Bool
    let delay: Double
    @State private var shown = false
    /// 行出现时就是「新行」才入场；先出现、之后才被标成新行的（例如指令中心原位改写的条）不再隐藏，否则会永久透明。
    @State private var landsOnAppear: Bool
    init(active: Bool, delay: Double) {
        self.active = active; self.delay = delay
        _landsOnAppear = State(initialValue: active)
    }
    private var hidden: Bool { active && landsOnAppear && !shown }
    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .blur(radius: hidden && !reduce ? Motion.blurSm : 0)
            .offset(y: hidden && !reduce ? 6 : 0)
            .onAppear {
                guard active, !shown else { return }
                let a: Animation = reduce ? .linear(duration: 0.12) : Motion.smoothOut(Motion.fast).delay(delay)
                Motion.animate(a) { shown = true }
            }
    }
}

public extension View {
    /// 「落笔」入场：blurFade(blur 2, dy 6)，`delay` 用于行级 stagger（`Motion.stagger` × 行号）。
    /// 减弱动效：仅 120ms 淡入。只对本次会话新插入的行启用（`active`），历史行直接出现。
    func hiLand(active: Bool = true, delay: Double = 0) -> some View {
        modifier(HiLandModifier(active: active, delay: delay))
    }
}

// MARK: - 页边线 / 横格线（§2.1 签名 5、6）

/// 页边线：x = 54、1px、`border` 60%（增强对比度 100%）。AX 字号隐藏。**不是红色。**
public struct HiMarginRule: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dts
    public init() {}
    public var body: some View {
        if !dts.isAccessibilitySize {
            Rectangle()
                .fill(Color.sh.border.opacity(contrast == .increased ? 1 : 0.6))
                .frame(width: 1)
                .padding(.leading, HiNote.ruleX)
                .accessibilityHidden(true)
        }
    }
}

public extension View {
    /// 在滚动内容上画**一根**贯穿全高的页边线（单个 background，不逐行绘制）。
    func hiMarginRule() -> some View {
        background(alignment: .topLeading) { HiMarginRule() }
    }
}

/// 横格线（仅输入行与空页）：`border` 40%，在页边线处断开（16…54 | 60…末）。
public struct HiRuledLine: View {
    @Environment(\.dynamicTypeSize) private var dts
    var color: Color
    public init(color: Color = HiNote.ruled) { self.color = color }
    public var body: some View {
        if dts.isAccessibilitySize {
            Rectangle().fill(color).frame(height: 1)
        } else {
            HStack(spacing: 0) {
                Color.clear.frame(width: HiNote.gutter, height: 1)
                Rectangle().fill(color).frame(width: HiNote.ruleX - HiNote.gutter, height: 1)
                Color.clear.frame(width: HiNote.contentX - HiNote.ruleX, height: 1)
                Rectangle().fill(color).frame(height: 1)
            }
            .accessibilityHidden(true)
        }
    }
}

/// 1px 虚线 `[3,3]`（折线）。
struct HiDashedLine: View {
    var body: some View {
        Rectangle().fill(Color.clear).frame(height: 1)
            .overlay {
                GeometryReader { g in
                    Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: g.size.width, y: 0)) }
                        .stroke(Color.sh.border, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - 按钮 chip（mono，outline / primary 反相）

public struct HiChip: View {
    public enum Style: Sendable { case outline, primary, plain }
    let title: String
    let icon: LucideIcon?
    let trailingIcon: LucideIcon?
    let style: Style
    let disabled: Bool
    let caps: Bool
    let action: () -> Void
    /// `caps`：mono 章字体 + 大写（如页眉的 `WAITING 3`，与流里的章同一种声音）。
    public init(_ title: String, icon: LucideIcon? = nil, trailingIcon: LucideIcon? = nil, style: Style = .outline,
                disabled: Bool = false, caps: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.trailingIcon = trailingIcon; self.style = style
        self.disabled = disabled; self.caps = caps; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Icon(icon, size: 12) }
                Text(title).hi(caps ? .stamp : .margin).textCase(caps ? .uppercase : nil).lineLimit(1)
                if let trailingIcon { Icon(trailingIcon, size: 10) }
            }
            .foregroundStyle(fg)
            .padding(.horizontal, style == .plain ? 0 : 8)
            .frame(minHeight: 26)
            .background { if style == .primary { RoundedRectangle(cornerRadius: ShRadius.sm).fill(Color.sh.primary) } }
            .overlay {
                if style == .outline { RoundedRectangle(cornerRadius: ShRadius.sm).strokeBorder(Color.sh.border, lineWidth: 1) }
            }
            .hiHitArea(vertical: 9, horizontal: 2)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
    private var fg: Color {
        switch style {
        case .outline: Color.sh.foreground
        case .primary: Color.sh.primaryForeground
        case .plain: Color.sh.mutedForeground
        }
    }
}

// MARK: - 可截断检测（批注 ≤2 行，更长 `展开 ▾`）

private struct HiHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct HiTruncationProbe: ViewModifier {
    let limit: Int?
    @Binding var truncated: Bool
    @State private var full: CGFloat = 0
    @State private var clipped: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .background(GeometryReader { g in Color.clear.preference(key: HiHeightKey.self, value: g.size.height) })
            .onPreferenceChange(HiHeightKey.self) { clipped = $0; update() }
            .background(
                content.lineLimit(nil).fixedSize(horizontal: false, vertical: true).hidden()
                    .background(GeometryReader { g in Color.clear.onAppear { full = g.size.height; update() }
                        .onChange(of: g.size.height) { _, h in full = h; update() } })
            )
    }
    private func update() {
        let t = limit != nil && full > clipped + 1
        if t != truncated { truncated = t }
    }
}

extension View {
    /// 当 `lineLimit(limit)` 实际截断了文字时把 `truncated` 置 true。
    func hiDetectTruncation(limit: Int?, truncated: Binding<Bool>) -> some View {
        modifier(HiTruncationProbe(limit: limit, truncated: truncated))
    }
}
