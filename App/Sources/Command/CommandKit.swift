import HiCore
import HiDesign
import SwiftUI

// WP4 共用的小零件：取串、章映射、步骤图标、风险刻度、键值行。仅在 Command/ 内使用。

/// 取 Command 表内文案（源码写英文，译文在 App/Resources/Command.xcstrings，en + zh-Hans）。
nonisolated func cL(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Command") }

extension StampKind {
    /// HiCore 的章 → HiDesign 的章。
    var hi: HiStampKind {
        switch self {
        case .saved: .saved
        case .done: .done
        case .waiting: .waiting
        case .allowed: .allowed
        case .denied: .denied
        case .queued: .queued
        case .draft: .draft
        case .running: .running
        case .live: .live
        case .retry: .retry
        case .notSaved: .notSaved
        case .failed: .failed
        case .expired: .expired
        case .dup: .dup
        case .local: .local
        }
    }
}

enum CKFormat {
    /// `周五 12-05` / `Fri 12-05`。
    static func due(_ d: Date) -> String {
        let wd = d.formatted(.dateTime.weekday(.abbreviated))
        let md = d.formatted(.verbatim("\(month: .twoDigits)-\(day: .twoDigits)", locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: .current))
        return wd + " " + md
    }

    /// `14:22`。
    static func clock(_ d: Date) -> String {
        d.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                              locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: .current))
    }

    /// `23 h 后过期` / `Expires in 23 h`。
    static func expiresIn(_ d: Date, now: Date = Date()) -> String {
        let s = max(0, d.timeIntervalSince(now))
        let h = Int(s / 3600), m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
        if h >= 1 { return cL("Expires in \(h) h") }
        return cL("Expires in \(max(1, m)) min")
    }

    static func agentTitle(_ name: String?) -> String {
        guard let name, !name.isEmpty else { return cL("Any available agent") }
        return cL("\(name) Agent")
    }
}

/// 键值行：mono 小标 + 值。AX 字号下纵向。
struct CKRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dts
    let label: String
    let content: Content
    init(_ label: String, @ViewBuilder content: () -> Content) { self.label = label; self.content = content() }
    var body: some View {
        if dts.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) { labelView; content.frame(maxWidth: .infinity, alignment: .leading) }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                labelView.frame(width: 60, alignment: .leading)
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private var labelView: some View {
        Text(label).hi(.margin).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
    }
}

/// 任务步骤图标：MorphIcon circle-dashed → loader（转）→ circle-help（等你）→ check / x。减弱动效：不转。
struct CKStepIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let state: TaskStep.State
    @State private var spin = false

    static func icon(_ s: TaskStep.State) -> LucideIcon {
        switch s {
        case .pending: .circleDashed
        case .running: .loader
        case .waiting: .circleHelp
        case .done: .check
        case .failed: .x
        }
    }

    var body: some View {
        MorphIcon(Self.icon(state), size: 14)
            .rotationEffect(.degrees(state == .running && spin ? 360 : 0))
            .frame(width: 18, height: 18)
            .onAppear { update() }
            .onChange(of: state) { _, _ in update() }
    }

    private func update() {
        if state == .running && !reduce {
            spin = false
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { spin = true }
        } else {
            withAnimation(.linear(duration: 0)) { spin = false }
        }
    }

    static func spoken(_ s: TaskStep.State) -> String {
        switch s {
        case .pending: cL("Pending")
        case .running: cL("In progress")
        case .waiting: cL("Waiting for you")
        case .done: cL("Done")
        case .failed: cL("Failed")
        }
    }
}

/// n 格风险刻度（与 HiTrustMeter 同款 6×10 矩形）。
struct CKCells: View {
    let filled: Int
    let total: Int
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

/// 一段内联小面板（信任选择、确认等）：`muted` 50% 底、`ShRadius.sm`。
struct CKPanel<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: ShRadius.sm).fill(Color.sh.muted.opacity(0.5)))
    }
}

extension View {
    /// mono 小字（Hi 的声音）。
    func ckMargin(_ strong: Bool = false) -> some View {
        hi(.margin).foregroundStyle(strong ? Color.sh.foreground : Color.sh.mutedForeground)
    }
}

extension String {
    var ckTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
