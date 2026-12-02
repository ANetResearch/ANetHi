import SwiftUI

/// shadcn Tooltip：图表值提示。`foreground` 底、`background` 字、12/16、px 12 py 6、半径 md。
public struct ShTooltip: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).font(.sh(.xs)).foregroundStyle(Color.sh.background)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.sh.foreground, in: RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous))
            .accessibilityHidden(true)
    }
}
