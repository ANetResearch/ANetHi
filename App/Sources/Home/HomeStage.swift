import HiCore
import HiDesign
import SwiftUI

/// UX v4 Home：Stage + Trace + Composer（**WP2 拥有，替换本文件全部内容**；`init(session:)` 签名冻结）。
/// 顶栏（`ShSidebarTrigger`）由 Home 自己画：`ShSidebarTrigger(showsDot: session.unreadOrWaiting)`。
/// WP0 占位：问候 + 一个能看出组件的输入组，用来验证 `-HiV4 1` 根与侧栏接线。
struct HomeStage: View {
    let session: NoteSession
    @State private var text = ""

    init(session: NoteSession) { self.session = session }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            HStack {
                ShSidebarTrigger(label: V4.menu("trigger"), closeLabel: V4.menu("trigger.close"), showsDot: session.unreadOrWaiting)
                Spacer()
            }
            .frame(height: 44).padding(.leading, 8)
            Spacer(minLength: 0)
            greeting
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.bottom, 32)
            composer.padding(.horizontal, 16).padding(.bottom, 16)
        }
    }

    @ViewBuilder private var greeting: some View {
        if let g = session.greeting {
            Text(V4.render(g)).font(.custom("Geist-Medium", size: 32, relativeTo: .largeTitle)).tracking(-0.64).foregroundStyle(Color.sh.foreground)
        } else {
            Text(V4.home("first.hi")).font(.custom("Geist-Medium", size: 32, relativeTo: .largeTitle)).tracking(-0.64).foregroundStyle(Color.sh.foreground)
        }
    }

    private var composer: some View {
        ShInputGroup(radius: .xl) {
            ShButton(icon: .plus, variant: .ghost, size: .iconLg) {}
        } field: {
            ShTextarea(text: $text, placeholder: V4.home("composer.placeholder"))
        } end: {
            ShButton(variant: .default, size: .iconLg, shape: .pill, action: {}) {
                MorphIcon(text.isEmpty ? .mic : .arrowUp, size: 20)
            }
                .accessibilityLabel(text.isEmpty ? V4.home("a11y.primary.mic") : V4.home("a11y.primary.send"))
                .padding(.bottom, 4)
        }
    }
}
