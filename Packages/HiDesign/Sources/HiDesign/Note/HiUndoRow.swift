import SwiftUI

/// 撤销行（§5.10）：原位替换被删条（不用 Toast，不遮输入行）；底部细线线性 5s 倒计时；超时 `onExpire`（宿主塌缩）。
public struct HiUndoRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let text: String
    let seconds: Double
    let onUndo: () -> Void
    let onExpire: () -> Void
    @State private var progress: CGFloat = 1
    @State private var finished = false

    public init(_ text: String, seconds: Double = HiNote.undoSeconds, onUndo: @escaping () -> Void, onExpire: @escaping () -> Void) {
        self.text = text; self.seconds = seconds; self.onUndo = onUndo; self.onExpire = onExpire
    }

    public var body: some View {
        HStack(spacing: 6) {
            Text(text).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
            Text("·").hi(.margin).foregroundStyle(Color.sh.mutedForeground).accessibilityHidden(true)
            Button {
                guard !finished else { return }
                finished = true
                HiHaptics.impactLight()
                onUndo()
            } label: {
                Text(hiL("Undo")).hi(.margin).foregroundStyle(Color.sh.foreground).underline()
                    .hiHitArea(vertical: 12, horizontal: 6)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottomLeading) {
            GeometryReader { g in
                Rectangle().fill(Color.sh.foreground.opacity(0.5)).frame(width: g.size.width * progress, height: 1.5)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: HiNote.slipRadius))
        .overlay {
            RoundedRectangle(cornerRadius: HiNote.slipRadius)
                .strokeBorder(Color.sh.border, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(text + ", " + hiL("Undo"))
        .accessibilityAction { if !finished { finished = true; onUndo() } }
        .task {
            withAnimation(.linear(duration: seconds)) { progress = 0 }
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, !finished { finished = true; onExpire() }
        }
    }
}
