import SwiftUI

/// WP3 拥有 body。标签页覆盖层（全宽，从右滑入，盖住便笺与抽屉）；`destination == nil` 时不显示、不拦截手势。
/// 返回 = 一步回到便笺（右滑 / 左上角 `Hi`）。WP0 stub：不显示任何内容。
struct TabPageHost: View {
    let session: NoteSession
    @Binding var destination: StripDestination?

    init(session: NoteSession, destination: Binding<StripDestination?>) {
        self.session = session
        _destination = destination
    }

    var body: some View {
        if let destination {
            Text(verbatim: V3.strip(destination.titleKey)).conversationText(.hero)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .conversationPaper()
        }
    }
}
