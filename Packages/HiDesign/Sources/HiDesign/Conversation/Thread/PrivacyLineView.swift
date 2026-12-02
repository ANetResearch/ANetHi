import SwiftUI

/// Ask 回答下面的隐私行（§4.3）：`caption`，一到两行，**永不折叠、永不隐藏**。点按展开「Hidden: a phone number, an email.」（只列类别，不列值）。
public struct PrivacyLineView: View {
    let text: String
    let hidden: String?
    @State private var open = false

    public init(_ text: String, hidden: String?, startsOpen: Bool = false) {
        self.text = text; self.hidden = hidden
        _open = State(initialValue: startsOpen)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: text).conversationText(.caption).fixedSize(horizontal: false, vertical: true)
            if open, let hidden {
                Text(verbatim: hidden).conversationText(.caption).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            guard hidden != nil else { return }
            withAnimation(ConversationMotion.animation(.fade, reduceMotion: ConversationMotion.forceReduceMotion)) { open.toggle() }
        }
        .accessibilityElement(children: .combine)
    }
}
