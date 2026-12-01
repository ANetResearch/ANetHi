import SwiftUI

/// 待办夹（§5.11）：固定在输入行上方、跨日 sticky；内容 = 待批 > 待澄清 > `QUEUED`。不用玻璃：`background` + 顶部 12pt 渐隐遮罩。
/// 在 VoiceOver 顺序里最先（`landmark`）。
public struct HiPendingTray<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let count: Int
    let content: Content

    public init(count: Int, @ViewBuilder content: () -> Content) {
        self.count = count; self.content = content()
    }

    public var body: some View {
        // 「夹在纸上的便签」：内容落在 x=60 的正文线上，页边线从中穿过；不再单独占一行标题——页眉的 `WAITING N` 已说明。
        VStack(alignment: .leading, spacing: 8) {
            content
        }
        .padding(.leading, HiNote.contentX).padding(.trailing, HiNote.gutter)
        .padding(.top, 10).padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topLeading) {
            Color.sh.background.overlay(alignment: .topLeading) { HiMarginRule() }
        }
        .overlay(alignment: .top) { Rectangle().fill(Color.sh.border).frame(height: 1) }
        .overlay(alignment: .top) {
            LinearGradient(colors: [Color.sh.background.opacity(0), Color.sh.background], startPoint: .top, endPoint: .bottom)
                .frame(height: 12).offset(y: -13).allowsHitTesting(false)
        }
        .transition(reduce ? .opacity : .blurFade(blur: 2, dy: 8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(hiL("Waiting \(count)"))
        .accessibilitySortPriority(10)
    }
}

/// `另有 2 条待批 ▸` / `待发 3 ▸` 折叠行。
public struct HiMoreRow: View {
    let title: String
    let onTap: () -> Void
    public init(_ title: String, onTap: @escaping () -> Void) { self.title = title; self.onTap = onTap }
    public var body: some View {
        Button(action: onTap) {
            HStack(spacing: 4) {
                Text(title).hi(.margin)
                Icon(.chevronRight, size: 10)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.sh.mutedForeground)
            .frame(minHeight: 22)
            .hiHitArea(vertical: 11)
        }
        .buttonStyle(.plain)
    }
}
