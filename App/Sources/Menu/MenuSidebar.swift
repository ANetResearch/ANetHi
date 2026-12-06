import HiCore
import HiDesign
import SwiftUI

/// 左侧菜单的内容（规格 7.5）：只有导航。没有历史、没有预览，只有数字。
/// Header：logo + `Hi` + 新笔记；搜索；NOW / MEMORY / NETWORK 三组；底部：Settings、语言（EN | 中文，实时切换）、配对状态。
struct MenuSidebar: View {
    let session: NoteSession
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var menu: MenuState { session.menu }
    private var approvals: Int { session.pendingApprovalsSorted.count }

    var body: some View {
        let _ = LanguageModel.shared.current
        // 一条 24 pt gutter：外层再收 8，logo / 图标 / 分组标签 / 页脚都从同一条线起；右侧 compose 对齐行高亮右缘。
        VStack(spacing: 0) { content }.padding(.horizontal, 8).frame(maxHeight: .infinity)
    }

    @ViewBuilder private var content: some View {
        ShSidebarHeader {
            // 品牌标（round 5, doc 32 motion c）：官方 ANet smiley（28 pt 全标，浅色底用浅脸、深色模式用深脸）+ `Hi`。
            // 红色只在标里（品牌，不是提醒）；红点在本 App 里只表示「等你处理」，品牌处没有单独的红点。HStack 间距 8 >= 留白 7。
            AnetSmiley(size: HiStageMark.size, face: .auto, clearSpace: false).accessibilityHidden(true)
            Text(V4.menu("brand")).hiType(.body, strong: true).foregroundStyle(Color.sh.sidebarForeground)
            Spacer(minLength: 0)
            ShButton(icon: .squarePen, variant: .ghost, size: .iconSm) { newNote() }
                .accessibilityLabel(V4.menu("new"))
        }
        .padding(.leading, 8)
        .padding(.trailing, -6)      // 32 pt 按钮里 20 pt 图标的内边距：按钮右缘 = 行高亮右缘
        .padding(.top, 4)
        ShSidebarContent {
            ShSidebarGroup {
                ShSidebarMenu {
                    ShSidebarMenuItem {
                        ShSidebarMenuButton(icon: .search, title: V4.menu("search")) { search() }
                    }
                    .reveal(0, on: menu.progress > 0.02, once: menu)
                }
            }
            ShSidebarGroup {
                ShSidebarGroupLabel(V4.menu("group.now")).reveal(1, on: menu.progress > 0.02, once: menu)
                ShSidebarMenu {
                    item(.home, .home, index: 2)
                    ShSidebarMenuItem {
                        ShSidebarMenuButton(icon: .listTodo, title: V4.menu("tasks"), isActive: menu.destination == .tasks) { menu.select(.tasks, reduceMotion: reduce) }
                        ShSidebarMenuBadge(menu.activeTasks)
                    }
                    .reveal(3, on: menu.progress > 0.02, once: menu)
                    ShSidebarMenuItem {
                        ShSidebarMenuButton(icon: .checkCheck, title: V4.menu("approvals"), isActive: menu.destination == .approvals) { menu.select(.approvals, reduceMotion: reduce) }
                        ShSidebarMenuBadge(approvals)          // 只在 > 0 时出现（组件内部 0 隐藏）；不再叠红点
                    }
                    .reveal(4, on: menu.progress > 0.02, once: menu)
                }
            }
            ShSidebarGroup {
                ShSidebarGroupLabel(V4.menu("group.memory")).reveal(5, on: menu.progress > 0.02, once: menu)
                ShSidebarMenu {
                    item(.memory, .bookOpenText, index: 6)
                    item(.moments, .image, index: 7)             // watercolor cards (doc 31, 1.7): always present
                    ShSidebarMenuItem {
                        ShSidebarMenuButton(icon: .calendarDays, title: V4.menu("calendar")) { calendar() }
                    }
                    .reveal(8, on: menu.progress > 0.02, once: menu)
                    item(.insights, .chartNoAxesColumn, index: 9)
                }
            }
            ShSidebarGroup {
                ShSidebarGroupLabel(V4.menu("group.network")).reveal(10, on: menu.progress > 0.02, once: menu)
                ShSidebarMenu { item(.agents, .bot, index: 11) }
            }
        }
        ShSidebarFooter {
            ShSidebarSeparator()
            ShSidebarMenu {
                ShSidebarMenuItem {
                    ShSidebarMenuButton(icon: .settings, title: V4.menu("settings"), isActive: menu.destination == .settings) { menu.select(.settings, reduceMotion: reduce) }
                }
            }
            pairingRow
        }
        .padding(.bottom, 4)
    }

    private func item(_ d: MenuDestination, _ icon: LucideIcon, index: Int) -> some View {
        ShSidebarMenuItem {
            ShSidebarMenuButton(icon: icon, title: V4.menu(d.titleKey), isActive: menu.destination == d) { menu.select(d, reduceMotion: reduce) }
                .accessibilityIdentifier("menu." + d.rawValue)
        }
        .reveal(index, on: menu.progress > 0.02, once: menu)
    }

    // MARK: 配对状态

    /// 配对状态：一行安静的小字，图标列与上面的菜单项对齐；未配对时才出现 Pair 按钮。
    private var pairingRow: some View {
        let paired = session.isPaired
        let agent = session.hub?.agents.first?.name
        // A computer was added but has not accepted this phone yet: say so instead of "Not paired" (spec 3.3 step 4, harness on only).
        let waiting = !paired && NodeModel.shared.computers.contains { $0.pairing != .refused }
        let label = paired ? (agent.map { V4.menu("paired", $0) } ?? V4.menu("paired.plain")) : (waiting ? V4.node("pair.wait") : V4.menu("unpaired"))
        return HStack(spacing: 8) {
            Icon(paired ? .wifi : .wifiOff, size: 16).foregroundStyle(Color.sh.mutedForeground)
            Text(label).hiType(.caption, script: .of(label)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
            Spacer(minLength: 0)
            if !paired && !waiting { ShButton(V4.menu("pair"), variant: .outline, size: .sm) { pair() } }
        }
        .padding(.horizontal, 8).frame(minHeight: 40)
        .accessibilityElement(children: .contain)
    }

    // MARK: 动作

    private func search() {
        menu.isOpen = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduce ? 0 : 250))
            menu.present(.search(""))
        }
    }

    private func calendar() {
        menu.isOpen = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduce ? 0 : 250))
            menu.present(.calendar)
        }
    }

    private func pair() {
        menu.isOpen = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduce ? 0 : 250))
            menu.present(.pair)
        }
    }

    /// `New note`：回到首页并把焦点给输入区。
    private func newNote() {
        menu.select(.home, reduceMotion: reduce)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduce ? 0 : 450))
            session.requestFocus()
        }
    }
}

// MARK: - Texts reveal 18（首次打开）

private extension View {
    /// 菜单项在每次启动后的**第一次**打开时依序浮现（stagger 40、12 pt；规格 9.3 的硬规则：拖动期间只用 opacity + offset，所以省掉 blur 3）；之后只滑动。
    func reveal(_ index: Int, on open: Bool, once menu: MenuState) -> some View {
        modifier(MenuReveal(index: index, open: open, menu: menu))
    }
}

private struct MenuReveal: ViewModifier {
    /// The last revealed row (Agents).
    static let last = 11
    let index: Int
    let open: Bool
    let menu: MenuState
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || menu.revealed || reduce ? 1 : 0)
            .offset(y: shown || menu.revealed || reduce ? 0 : Motion.td.d12)
            // `initial: true`: the panel is mounted only once the menu starts to show, and a quick swipe can already be past 0.02 on
            // the first frame it exists; without it the rows stayed invisible for the whole first open (found by MenuSwipeUITests).
            .onChange(of: open, initial: true) { _, o in
                guard o, !menu.revealed else { return }
                withAnimation(Motion.td.smoothOut(Motion.td.verySlow).delay(Double(index) * Motion.td.stagger)) { shown = true }
                if index == MenuReveal.last { Task { @MainActor in try? await Task.sleep(for: .seconds(1)); menu.revealed = true } }
            }
    }
}
