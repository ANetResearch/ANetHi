import SwiftUI

/// shadcn InputOTP：`length` 个槽（40 × 48、边框 `input`、当前槽 ring）。隐藏的 TextField 接键盘；无效时 Error shake 12。
public struct ShInputOTP: View {
    @Binding var value: String
    let length: Int
    let isInvalid: Bool
    @FocusState private var focused: Bool
    @State private var shakes = 0
    public init(value: Binding<String>, length: Int = 6, isInvalid: Bool = false) { self._value = value; self.length = length; self.isInvalid = isInvalid }
    public var body: some View {
        ZStack {
            TextField("", text: $value)
                .keyboardType(.numberPad).textContentType(.oneTimeCode).focused($focused)
                .foregroundStyle(.clear).tint(.clear).opacity(0.02).frame(width: 1, height: 1).clipped()
                .onChange(of: value) { _, v in
                    let clean = String(v.filter(\.isNumber).prefix(length))
                    if clean != v { value = clean }
                }
            HStack(spacing: 0) {
                ForEach(0..<length, id: \.self) { i in slot(i) }
            }
            .shake(trigger: shakes)
            .contentShape(.rect)
            .onTapGesture { focused = true }
        }
        .onChange(of: isInvalid) { _, bad in if bad { shakes += 1; Haptics.error() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(repeating: "•", count: length))
        .accessibilityValue(value)
    }

    @ViewBuilder private func slot(_ i: Int) -> some View {
        let chars = Array(value)
        let active = focused && i == min(chars.count, length - 1)
        let first = i == 0, last = i == length - 1
        let shape = UnevenRoundedRectangle(topLeadingRadius: first ? ShRadius.md : 0, bottomLeadingRadius: first ? ShRadius.md : 0,
                                           bottomTrailingRadius: last ? ShRadius.md : 0, topTrailingRadius: last ? ShRadius.md : 0, style: .continuous)
        Text(i < chars.count ? String(chars[i]) : "")
            .hiType(.title, script: .latin).monospacedDigit().foregroundStyle(Color.sh.foreground)
            .frame(width: 40, height: 48)
            .overlay(shape.strokeBorder(isInvalid ? Color.sh.destructive : (active ? Color.sh.ring : Color.sh.input), lineWidth: 1))
            .overlay { if active { shape.strokeBorder(Color.sh.ring.opacity(0.5), lineWidth: 3) } }
            .padding(.leading, first ? 0 : -1)
    }
}
