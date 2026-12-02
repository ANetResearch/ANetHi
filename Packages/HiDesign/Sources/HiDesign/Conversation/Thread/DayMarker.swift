import SwiftUI

/// 日标记（§3.5）：`Tue 2 Dec`，`day` 角色（Geist Mono 13，muted）。前 56 / 后 28 pt 由调用方的行间距给。点按打开 Memory 该日。
public struct DayMarker: View {
    let title: String
    let action: (() -> Void)?

    public init(_ title: String, action: (() -> Void)? = nil) { self.title = title; self.action = action }

    public var body: some View {
        Group {
            if let action {
                Button(action: action) { label }.buttonStyle(.plain)
            } else { label }
        }
        .accessibilityAddTraits(.isHeader)
    }

    private var label: some View {
        Text(verbatim: title)
            .conversationText(.caption)
            .frame(maxWidth: .infinity, minHeight: ConversationTokens.minHit, alignment: .leading)
            .contentShape(Rectangle())
    }
}
