import HiCore
import HiDesign
import SwiftUI

/// 兄弟页容器（规格 7.4；**WP3 拥有**；`init(session:destination:)` 签名冻结）。
/// `.home` 渲染 `HomeStage`；其余页在原地切换（Page side-by-side 08：250 ms 滑入 + 淡入，8 pt，出向低 index、入自高 index）。
/// **没有 `NavigationStack`、没有 push 页、没有返回按钮、没有系统边缘返回手势**；详情一律是底部 Drawer。
struct PageHost: View {
    let session: NoteSession
    let destination: MenuDestination
    init(session: NoteSession, destination: MenuDestination) { self.session = session; self.destination = destination }

    var body: some View {
        let _ = LanguageModel.shared.current
        ZStack {
            page
                .id(destination)
                .transition(.pageSwap(menu: session.menu))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.sh.background)
        #if DEBUG
        // UI tests read which page is showing (MenuSwipeUITests: a swipe along a menu row must not navigate).
        .overlay(alignment: .topLeading) {
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("page.destination")
                .accessibilityValue(destination.rawValue)
                .allowsHitTesting(false)
        }
        #endif
    }

    @ViewBuilder private var page: some View {
        switch destination {
        case .home: HomeList(session: session)      // ia-spec 3.2 (lane ia-h2); `HomeStage` stays for the debug scenes until it is removed
        case .memory: MemoryPage(session: session)
        case .moments: MomentsPage(session: session)
        case .insights: InsightsPage(session: session)
        case .tasks: TasksPage(session: session)
        case .approvals: ApprovalsPage(session: session)
        case .agents, .anet: AgentsPage(session: session)      // `anet` (ia-spec 3.1) shows the Agents page until the ANet tab ships
        case .settings: AppSettingsPage(session: session)
        }
    }
}

// MARK: - 页面骨架：同一个顶栏（触发器在左、标题 20/600、可选的右侧动作）

struct PageScaffold<Trailing: View, Content: View>: View {
    let session: NoteSession
    let title: String
    let trailing: Trailing
    let content: Content

    init(session: NoteSession, title: String, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.session = session; self.title = title; self.trailing = trailing(); self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ShSidebarTrigger(label: V4.menu("trigger"), closeLabel: V4.menu("trigger.close"),
                                 showsDot: session.unreadOrWaiting, dotLabel: V4.menu("dot.waiting"))
                Text(title).hiType(.title, strong: true, script: .of(title)).foregroundStyle(Color.sh.foreground)
                    .lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                trailing
            }
            .frame(height: 44).padding(.leading, HomeMetrics.triggerLeading).padding(.trailing, 8)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

extension PageScaffold where Trailing == EmptyView {
    init(session: NoteSession, title: String, @ViewBuilder content: () -> Content) {
        self.init(session: session, title: title, trailing: { EmptyView() }, content: content)
    }
}

// MARK: - Page side-by-side 08

private struct PageSwapModifier: ViewModifier {
    let active: Bool
    let exiting: Bool
    let menu: MenuState
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        // 方向在动画发生时现读（`go` 先写方向再写目的地），所以出场的旧页也拿到新方向。
        let dir = CGFloat(menu.pageDirection)
        content
            .opacity(active ? 0 : 1)
            .offset(x: active && !reduce ? (exiting ? -dir : dir) * Motion.td.d8 : 0)
    }
}

extension AnyTransition {
    /// 新页自高 index 方向滑入 8 pt 并淡入；旧页向低 index 方向滑出并淡出。减弱动效：只淡入淡出。
    static func pageSwap(menu: MenuState) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(active: PageSwapModifier(active: true, exiting: false, menu: menu), identity: PageSwapModifier(active: false, exiting: false, menu: menu)),
            removal: .modifier(active: PageSwapModifier(active: true, exiting: true, menu: menu), identity: PageSwapModifier(active: false, exiting: true, menu: menu)))
    }
}
