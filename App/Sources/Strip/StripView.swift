import SwiftUI

/// WP3 拥有 body。抽屉（160 pt）：顶部 `Hi` + 齿轮；三个文字标签 Memory / Tasks / Agents；底部两行小字。
/// 点标签或齿轮调用 `onSelect`（`HiRootView` 把它交给 `TabPageHost`）。WP0 stub：三个文字行。
struct StripView: View {
    let session: NoteSession
    let onSelect: (StripDestination) -> Void

    init(session: NoteSession, onSelect: @escaping (StripDestination) -> Void) {
        self.session = session
        self.onSelect = onSelect
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach([StripDestination.memory, .tasks, .agents], id: \.self) { d in
                Button { onSelect(d) } label: {
                    Text(verbatim: V3.strip(d.titleKey)).conversationText(.hi)
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 20)
        .frame(width: 160)
        .conversationPaper()
    }
}
