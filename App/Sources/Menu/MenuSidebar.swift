import HiCore
import HiDesign
import SwiftUI

/// 左侧菜单的内容（规格 7.5）：只有导航。没有历史、没有预览，只有数字。
/// Header：logo + `Hi` + 新笔记；搜索；NOW / MEMORY / NETWORK 三组；底部：Settings、语言（EN | 中文，实时切换）、配对状态。
struct MenuSidebar: View {
    let session: NoteSession
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var menu: MenuState { session.menu }
    private var approvals: Int { session.pendingApprovalsSorted.count }

    var body: some View {
        let _ = LanguageModel.shared.current
        ShSidebarHeader {
            Image("AnetSmile").resizable().scaledToFit().frame(width: 24, height: 24)
                .accessibilityHidden(true)
            Text(V4.menu("brand")).font(.sh(.lg, .semibold)).foregroundStyle(Color.sh.sidebarForeground)
            Spacer(minLength: 0)
            ShButton(icon: .squarePen, variant: .ghost, size: .iconSm) { newNote() }
                .accessibilityLabel(V4.menu("new"))
        }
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
                        HStack(spacing: 6) {
                            if approvals > 0 { ShDot(size: 8).accessibilityLabel(V4.menu("dot.waiting")) }
                            ShSidebarMenuBadge(approvals)
                        }
                    }
                    .reveal(4, on: menu.progress > 0.02, once: menu)
                }
            }
            ShSidebarGroup {
                ShSidebarGroupLabel(V4.menu("group.memory")).reveal(5, on: menu.progress > 0.02, once: menu)
                ShSidebarMenu {
                    item(.memory, .bookOpenText, index: 6)
                    ShSidebarMenuItem {
                        ShSidebarMenuButton(icon: .calendarDays, title: V4.menu("calendar")) { calendar() }
                    }
                    .reveal(7, on: menu.progress > 0.02, once: menu)
                    item(.insights, .chartNoAxesColumn, index: 8)
                }
            }
            ShSidebarGroup {
                ShSidebarGroupLabel(V4.menu("group.network")).reveal(9, on: menu.progress > 0.02, once: menu)
                ShSidebarMenu { item(.agents, .bot, index: 10) }
            }
        }
        ShSidebarFooter {
            ShSidebarSeparator()
            ShSidebarMenu {
                ShSidebarMenuItem {
                    ShSidebarMenuButton(icon: .settings, title: V4.menu("settings"), isActive: menu.destination == .settings) { menu.select(.settings, reduceMotion: reduce) }
                }
            }
            languageRow
            pairingRow
        }
        .padding(.bottom, 4)
    }

    private func item(_ d: MenuDestination, _ icon: LucideIcon, index: Int) -> some View {
        ShSidebarMenuItem {
            ShSidebarMenuButton(icon: icon, title: V4.menu(d.titleKey), isActive: menu.destination == d) { menu.select(d, reduceMotion: reduce) }
        }
        .reveal(index, on: menu.progress > 0.02, once: menu)
    }

    // MARK: 语言（实时切换，不重启、不导航）

    @ViewBuilder private var languageRow: some View {
        let toggle = ShToggleGroup(
            selection: Binding(get: { LanguageModel.shared.current }, set: { session.setLanguage($0) }),
            items: [(AppLanguage.en, V4.menu("lang.en"), nil), (AppLanguage.zhHans, V4.menu("lang.zh"), nil)],
            variant: .outline, size: .sm)
        if dts >= .accessibility3 {
            VStack(alignment: .leading, spacing: 8) {
                languageLabel
                toggle
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
        } else {
            HStack(spacing: 8) {
                languageLabel
                Spacer(minLength: 8)
                toggle.frame(width: 132)
            }
            .padding(.horizontal, 8).frame(minHeight: 44)
        }
    }

    private var languageLabel: some View {
        HStack(spacing: 8) {
            Icon(.languages, size: 16).foregroundStyle(Color.sh.sidebarForeground.opacity(0.8))
            Text(V4.menu("lang")).font(.custom("Geist-Regular", size: 15, relativeTo: .body)).foregroundStyle(Color.sh.sidebarForeground.opacity(0.8))
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 配对状态

    private var pairingRow: some View {
        let paired = session.isPaired
        let agent = session.hub?.agents.first?.name
        return ShItem(variant: .default, size: .xs) {
            ShItemMedia(.icon(paired ? .wifi : .wifiOff))
            ShItemContent {
                ShItemTitle(paired ? (agent.map { V4.menu("paired", $0) } ?? V4.menu("paired.plain")) : V4.menu("unpaired"))
            }
            if !paired {
                ShItemActions { ShButton(V4.menu("pair"), variant: .outline, size: .sm) { pair() } }
            }
        }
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
            if menu.destination != .memory { menu.go(.memory) }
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
    let index: Int
    let open: Bool
    let menu: MenuState
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || menu.revealed || reduce ? 1 : 0)
            .offset(y: shown || menu.revealed || reduce ? 0 : Motion.td.d12)
            .onChange(of: open) { _, o in
                guard o, !menu.revealed else { return }
                withAnimation(Motion.td.smoothOut(Motion.td.verySlow).delay(Double(index) * Motion.td.stagger)) { shown = true }
                if index == 10 { Task { @MainActor in try? await Task.sleep(for: .seconds(1)); menu.revealed = true } }
            }
    }
}
