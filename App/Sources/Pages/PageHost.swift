import HiCore
import HiDesign
import SwiftUI

/// 兄弟页容器（规格 7.4；**WP3 拥有，替换本文件**；`init(session:destination:)` 签名冻结）。
/// `.home` 渲染 `HomeStage`；其余页在原地切换（Page side-by-side 08），没有 `NavigationStack`。
/// WP0 占位：每页一个顶栏 + 空状态。
struct PageHost: View {
    let session: NoteSession
    let destination: MenuDestination
    init(session: NoteSession, destination: MenuDestination) { self.session = session; self.destination = destination }

    var body: some View {
        let _ = LanguageModel.shared.current
        if destination == .home {
            HomeStage(session: session)
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    ShSidebarTrigger(label: V4.menu("trigger"), closeLabel: V4.menu("trigger.close"), showsDot: session.unreadOrWaiting)
                    Text(V4.menu(destination.titleKey)).font(.custom("Geist-SemiBold", size: 20, relativeTo: .title3)).tracking(-0.2)
                        .foregroundStyle(Color.sh.foreground)
                    Spacer()
                }
                .frame(height: 44).padding(.leading, 8)
                Spacer(minLength: 0)
                ShEmpty { ShEmptyHeader { ShEmptyMedia(.icon(.inbox)); ShEmptyTitle(V4.menu(destination.titleKey)) } }
                Spacer(minLength: 0)
            }
        }
    }
}
