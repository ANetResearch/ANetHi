import HiCore
import HiDesign
import SwiftUI

/// UX v4 根（**WP3 拥有，替换本文件**；`init(model:session:)` 签名冻结）。
/// 义务（与 v3 `HiRootView` 同）：`.hiLanguage()`、`.v3DebugHooks(session:)`、`scenePhase` 转发、`session.start()`、
/// 消费自己负责的 `session.route`（`.openMenu .closeMenu .go .calendar .search .pairing .memory(day:)`，只清自己处理的）、
/// 录音 / 批准按住期间锁菜单手势、`-HiMenu` / `-HiPage` / `-HiDrawer` / `-HiPause menu-open` 调试参数。
/// WP0 占位：`ShSidebarProvider` + `PageHost` + 一份最小侧栏，点触发器可开合。
struct V4Root: View {
    let model: AppModel
    @State private var session: NoteSession
    @Environment(\.scenePhase) private var phase

    init(model: AppModel, session: NoteSession? = nil) {
        self.model = model
        _session = State(initialValue: session ?? NoteSession(model: model))
    }

    var body: some View {
        @Bindable var menu = session.menu
        let _ = LanguageModel.shared.current
        ShSidebarProvider(isOpen: $menu.isOpen, progress: $menu.progress) {
            ShSidebarInset { PageHost(session: session, destination: menu.destination) }
            ShSidebar { sidebar }
        }
        .background(Color.sh.background)
        .hiLanguage()
        .onChange(of: phase) { _, p in session.sceneChanged(p) }
        .onChange(of: session.route) { _, r in consume(r) }
        .task {
            SettingsLedger.shared.model = model
            await session.start()
            #if DEBUG
            applyLaunchState()
            #endif
        }
        .v3DebugHooks(session: session)
    }

    // MARK: 侧栏占位（WP3 重做）

    @ViewBuilder private var sidebar: some View {
        ShSidebarHeader { Text("Hi").font(.sh(.lg, .semibold)).foregroundStyle(Color.sh.sidebarForeground).padding(.horizontal, 8) }
        ShSidebarContent {
            ShSidebarGroup {
                ShSidebarGroupLabel(V4.menu("group.now"))
                ShSidebarMenu {
                    ForEach(MenuDestination.allCases, id: \.self) { d in
                        ShSidebarMenuItem {
                            ShSidebarMenuButton(icon: icon(d), title: V4.menu(d.titleKey), isActive: session.menu.destination == d) { session.menu.go(d) }
                        }
                    }
                }
            }
        }
        ShSidebarFooter {
            ShSidebarSeparator()
            ShToggleGroup(selection: Binding(get: { LanguageModel.shared.current }, set: { session.setLanguage($0) }),
                          items: [(AppLanguage.en, V4.menu("lang.en"), nil), (AppLanguage.zhHans, V4.menu("lang.zh"), nil)])
        }
    }

    private func icon(_ d: MenuDestination) -> LucideIcon {
        switch d {
        case .home: .home
        case .tasks: .listTodo
        case .approvals: .checkCheck
        case .memory: .bookOpenText
        case .insights: .chartNoAxesColumn
        case .agents: .bot
        case .settings: .settings
        }
    }

    private func consume(_ r: ShellRoute?) {
        guard let r else { return }
        switch r {
        case .openMenu: session.menu.open(); session.routeHandled()
        case .closeMenu: session.menu.close(); session.routeHandled()
        case .go(let d): session.menu.go(d); session.routeHandled()
        default: break      // 其余路由由各自的消费者处理（WP2 / WP3 补全）
        }
    }

    #if DEBUG
    /// `-HiMenu open` / `-HiPage x`（别名 `-HiStrip open`、`-HiTab x`）/ `-HiPause menu-open:0.5`。
    private func applyLaunchState() {
        let l = DebugScenes.launch
        if let d = l.page { session.menu.destination = d }
        if let f = DebugScenes.pauseFraction("menu-open") { session.menu.progress = CGFloat(f) }
        else if l.menuOpen { session.menu.isOpen = true }
    }
    #endif
}
