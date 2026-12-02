import HiCore
import SwiftUI

/// 信任档位列表（§7.3）：四个句子，一行一档，>= 56 pt 高，`hi` 24 pt。选中行墨色 1.0 + 右侧 `check` 18 pt，其余 0.55。
/// **降档：点一下即生效。升档：点某行后在其下出现 `Hold to confirm`（按住 600 ms 确认）**；T3 另有一行说明（高风险仍会询问）。
/// 文案由调用方按档位下标给（0…3），改名不影响文案。
public struct TrustList: View {
    let titles: [String]
    let selected: Int
    let holdTitle: String
    let t3Warning: String
    let confirmTitle: (Int) -> String
    let confirmButton: String
    let cancelButton: String
    let onChange: (Int) -> Void

    @State private var pending: Int?
    private let previewPending: Int?
    @State private var assistiveConfirm = false
    @Environment(\.conversationReduceMotion) private var reduce

    public init(titles: [String], selected: Int, holdTitle: String, t3Warning: String, confirmTitle: @escaping (Int) -> String,
                confirmButton: String, cancelButton: String, previewPending: Int? = nil, onChange: @escaping (Int) -> Void) {
        self.previewPending = previewPending
        _pending = State(initialValue: previewPending)
        self.titles = titles; self.selected = selected; self.holdTitle = holdTitle; self.t3Warning = t3Warning
        self.confirmTitle = confirmTitle; self.confirmButton = confirmButton; self.cancelButton = cancelButton; self.onChange = onChange
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(titles.enumerated()), id: \.offset) { i, title in
                VStack(alignment: .leading, spacing: 0) {
                    Button { tap(i) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(title).conversationText(.hi, ink: i == selected ? 1.0 : ConversationTokens.Ink.secondaryAction)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if i == selected { Icon(.check, size: 18).foregroundStyle(Color.sh.foreground) }
                        }
                        .padding(.vertical, 14)
                        .frame(minHeight: 56, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityAddTraits(i == selected ? .isSelected : [])
                    if pending == i {
                        VStack(alignment: .leading, spacing: 6) {
                            if i == 3 { Text(t3Warning).conversationText(.caption).fixedSize(horizontal: false, vertical: true) }
                            HoldWord(holdTitle, onAssistive: { assistiveConfirm = true }, onConfirm: { commit(i) })
                        }
                        .padding(.bottom, 10)
                        .transition(.opacity)
                    }
                    HairlineRule()
                }
            }
        }
        .animation(reduce ? nil : Motion.smoothOut(Motion.fast), value: pending)
        .alert(pending.map(confirmTitle) ?? "", isPresented: $assistiveConfirm) {
            Button(confirmButton) { if let p = pending { commit(p) } }
            Button(cancelButton, role: .cancel) {}
        }
    }

    private func tap(_ i: Int) {
        if i == selected { pending = nil }
        else if i < selected { pending = nil; onChange(i) }              // 降档：一步
        else { pending = pending == i ? nil : i }                        // 升档：先出现按住确认
    }

    private func commit(_ i: Int) {
        pending = nil
        onChange(i)
    }
}
