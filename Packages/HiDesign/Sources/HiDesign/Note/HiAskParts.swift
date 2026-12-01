import SwiftUI

// MARK: - 信任刻度（§11.3）

/// 4 格 6×10pt 矩形，实心 = 已达档，空心 = 未达，`foreground` / `border`；无颜色。
/// `level` 为信任档 T0…T3（0…3）；实心格数 = level + 1，使四档各不相同（见 WP1 报告「规格取舍」）。
public struct HiTrustMeter: View {
    let level: Int
    let showsLabel: Bool
    public init(level: Int, showsLabel: Bool = true) { self.level = min(3, max(0, level)); self.showsLabel = showsLabel }

    static func label(_ level: Int) -> String {
        switch level {
        case 0: hiL("Look only · T0")
        case 1: hiL("Ask every step · T1")
        case 2: hiL("Trusted for this task · T2")
        default: hiL("Autopilot in scope · T3")
        }
    }

    public var body: some View {
        HStack(spacing: 8) {
            HiCells(filled: level + 1, total: 4)
            if showsLabel { Text(Self.label(level)).hi(.margin).foregroundStyle(Color.sh.mutedForeground) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hiL("Trust level \(level + 1) of 4, ") + Self.label(level))
    }
}

/// n 格实心/空心矩形（信任刻度、风险刻度共用）。
struct HiCells: View {
    var filled: Int
    var total: Int
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<total, id: \.self) { i in
                Rectangle()
                    .fill(i < filled ? Color.sh.foreground : Color.clear)
                    .overlay { Rectangle().strokeBorder(i < filled ? Color.sh.foreground : Color.sh.border, lineWidth: 1) }
                    .frame(width: 6, height: 10)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 引用 chip（§5.12）

/// `[1] 11-27 语音 · 会议 ↗`。点按 → 页面滚动到原条 + accent 脉冲（由宿主实现）。
/// `isDeleted`：引用的记忆已被删除 → 灰显 `已删除`，不可跳转，回答文字保留。
public struct HiCitationChip: View {
    let index: Int
    let title: String
    let source: LucideIcon
    let isDeleted: Bool
    let onTap: () -> Void

    public init(index: Int, title: String, source: LucideIcon, isDeleted: Bool = false, onTap: @escaping () -> Void) {
        self.index = index; self.title = title; self.source = source; self.isDeleted = isDeleted; self.onTap = onTap
    }

    public var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Text("[\(index)]").hi(.time).foregroundStyle(Color.sh.mutedForeground)
                Icon(source, size: 12).foregroundStyle(Color.sh.mutedForeground)
                Text(title).hi(.margin)
                    .foregroundStyle(isDeleted ? Color.sh.mutedForeground : Color.sh.foreground)
                    .strikethrough(isDeleted, color: Color.sh.mutedForeground)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isDeleted {
                    Text(hiL("Deleted")).hi(.stamp).foregroundStyle(Color.sh.mutedForeground)
                } else {
                    Icon(.arrowUpRight, size: 12).foregroundStyle(Color.sh.mutedForeground)
                }
            }
            .frame(minHeight: 22)
            .hiHitArea(vertical: 11)
        }
        .buttonStyle(.plain)
        .disabled(isDeleted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hiL("Source \(index): ") + title + (isDeleted ? ", " + hiL("Deleted") : ""))
        .accessibilityAddTraits(isDeleted ? [] : .isButton)
    }
}

// MARK: - 隐私行（§5.12）

/// `shield-check 用了 2 条记忆 · 已脱敏 3 处 / 发送至 DeepSeek · 本机还原`，blocked > 0 时多一行可点的 `N 条因含敏感信息未发送 ▸`。
public struct HiPrivacyLine: View {
    let used: Int
    let redacted: Int
    let blocked: Int
    let model: String?
    let onTap: () -> Void

    public init(used: Int, redacted: Int, blocked: Int = 0, model: String?, onTap: @escaping () -> Void) {
        self.used = used; self.redacted = redacted; self.blocked = blocked; self.model = model; self.onTap = onTap
    }

    // 两行、各自一句：`用了 N 条记忆 · 已脱敏 N 处` / `发送至 X，本机还原`。（英文 1 条用单数。）
    private var line1: String {
        (used == 1 ? hiL("Used 1 memory") : hiL("Used \(used) memories")) + " · " + hiL("\(redacted) redacted")
    }
    private var line2: String { model.map { hiL("Sent to \($0), restored here") } ?? hiL("Only on this phone") }

    public var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 6) {
                Icon(.shieldCheck, size: 14).foregroundStyle(Color.sh.mutedForeground).padding(.top, 2)
                VStack(alignment: .leading, spacing: 0) {
                    Text(line1).hi(.margin)
                    Text(line2).hi(.margin)
                    if blocked > 0 {
                        HStack(spacing: 2) {
                            Text(hiL("\(blocked) not sent: sensitive"))
                            Icon(.chevronRight, size: 10)
                        }
                        .hi(.margin).foregroundStyle(Color.sh.foreground).padding(.top, 2)
                    }
                }
                .foregroundStyle(Color.sh.mutedForeground)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([line1, line2, blocked > 0 ? hiL("\(blocked) not sent: sensitive") : nil].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(.isButton)
    }
}
