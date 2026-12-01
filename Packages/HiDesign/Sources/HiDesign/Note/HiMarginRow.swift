import SwiftUI

enum HiTimeFormat {
    /// 24 小时制 `14:02`（rail 与计时统一，不随地区变 AM/PM）。
    static func hm(_ date: Date) -> String {
        date.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                 locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: .current))
    }
    /// `00:47` / `1:02:03`。
    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t)), h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }
}

/// 页边栏行（§4.2）：左 44pt rail（时间 / 来源图标 / 未读点）+ 内容（对齐 x=60）。批注直接作为内容的子项写在条/正文下。
/// AX 字号：rail 消失，时间与图标改为内容上方一行。
public struct HiMarginRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dts
    let time: Date?
    let showTime: Bool
    let source: LucideIcon?
    let unread: Bool
    let content: Content

    public init(time: Date?, showTime: Bool, source: LucideIcon?, unread: Bool = false,
                @ViewBuilder content: () -> Content) {
        self.time = time; self.showTime = showTime; self.source = source; self.unread = unread
        self.content = content()
    }

    public var body: some View {
        if dts.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if unread { UnreadDot() }
                    if let source { Icon(source, size: 14) }
                    if let time { Text(HiTimeFormat.hm(time)).hi(.time) }
                }
                .foregroundStyle(Color.sh.mutedForeground)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(unread ? hiL("Unread") + (time.map { " " + HiTimeFormat.hm($0) } ?? "") : (time.map(HiTimeFormat.hm) ?? ""))
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, HiNote.gutter)
        } else {
            HStack(alignment: .top, spacing: 0) {
                rail
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, HiNote.gutter)
            }
        }
    }

    private var rail: some View {
        VStack(alignment: .trailing, spacing: 3) {
            if showTime, let time {
                Text(HiTimeFormat.hm(time)).hi(.time).foregroundStyle(Color.sh.mutedForeground)
                    .padding(.top, 5)
                if let source { Icon(source, size: 12).foregroundStyle(Color.sh.mutedForeground) }
            } else if let source {
                Icon(source, size: 12).foregroundStyle(Color.sh.mutedForeground).padding(.top, 6)
            }
        }
        .padding(.trailing, HiNote.contentX - HiNote.railTrailingX)
        .frame(width: HiNote.contentX, alignment: .topTrailing)
        .overlay(alignment: .topTrailing) {
            if unread { UnreadDot().padding(.top, 2).padding(.trailing, HiNote.contentX - HiNote.ruleX + 1) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel((unread ? hiL("Unread") + " " : "") + (showTime ? (time.map(HiTimeFormat.hm) ?? "") : ""))
    }
}

/// 未读点：6pt brand 红（品牌红的三处用途之一）。
struct UnreadDot: View {
    var body: some View {
        Circle().fill(Color.sh.brand).frame(width: 6, height: 6).accessibilityHidden(true)
    }
}
