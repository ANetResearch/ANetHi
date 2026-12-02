import HiCore
import HiDesign
import SwiftUI

/// 标签页覆盖层（§6.3）：全宽，从右滑入，盖住便笺与抽屉（**不是** `NavigationStack`）。`destination == nil` 时不显示、不拦截手势。
/// - 返回 = 一步回到便笺：右滑 >= 64 pt（或预测 >= 112 pt），或左上角 `‹ Hi`。页面背景点按什么都不做。
/// - 唯一有两层的地方：Memory > 某月、Agents > 某代理、Settings > 子页；页内用交叉淡入替换，右滑只退一级。
/// - 页内没有横向滚动，所以唯一的横向手势就是右滑返回（SwiftUI `DragGesture`，与内层竖向 `ScrollView` 同时存在，只在水平占优时才响应）。
struct TabPageHost: View {
    let session: NoteSession
    @Binding var destination: StripDestination?

    @State private var dragX: CGFloat = 0
    @State private var agents = AgentsModel()
    @Environment(\.conversationReduceMotion) private var reduce

    init(session: NoteSession, destination: Binding<StripDestination?>) {
        self.session = session
        _destination = destination
    }

    private var shell: ShellState { session.shell }

    var body: some View {
        let _ = LanguageModel.shared.current
        ZStack {
            if let d = destination {
                page(d)
                    .offset(x: dragX)
                    .transition(reduce ? .opacity : .move(edge: .trailing))
                    .simultaneousGesture(backGesture)
            }
        }
        .animation(reduce ? Motion.smoothOut(Motion.fast) : Motion.smoothOut(Motion.medium), value: destination)
        .accessibilityAction(.escape) { shell.back() }
    }

    // MARK: 页

    private func page(_ d: StripDestination) -> some View {
        let t = titles(d)
        return TabPageScaffold(backLabel: t.back, title: t.title, onBack: { withAnimation(anim) { shell.back() } }) {
            content(d)
        }
        .id(t.key)
        .transition(.opacity)
        .animation(Motion.smoothOut(Motion.fast), value: t.key)
    }

    @ViewBuilder private func content(_ d: StripDestination) -> some View {
        switch d {
        case .memory: MemoryTab(session: session)
        case .tasks: TasksTab(session: session)
        case .agents:
            if let n = shell.agentName, let a = agents.agents.first(where: { $0.name == n }) { AgentPage(session: session, agent: a) }
            else { AgentsTab(session: session, model: agents) }
        case .settings:
            if let sub = shell.settingsSub { SettingsSubPage(session: session, sub: sub) } else { SettingsPage(session: session) }
        }
    }

    private func titles(_ d: StripDestination) -> (title: String, back: String, key: String) {
        let hi = V3.strip("back.hi")
        switch d {
        case .memory:
            if let m = shell.memoryMonth { return (StripFormat.month(m), V3.strip("tab.memory"), "memory.month") }
            return (V3.strip("tab.memory"), hi, "memory")
        case .tasks: return (V3.strip("tab.tasks"), hi, "tasks")
        case .agents:
            if let n = shell.agentName { return (n, V3.strip("tab.agents"), "agent." + n) }
            return (V3.strip("tab.agents"), hi, "agents")
        case .settings:
            if let s = shell.settingsSub { return (SettingsPage.title(for: s), V3.strip("tab.settings"), "settings." + s.rawValue) }
            return (V3.strip("tab.settings"), hi, "settings")
        }
    }

    private var anim: Animation { reduce ? Motion.smoothOut(Motion.fast) : Motion.smoothOut(Motion.medium) }

    // MARK: 右滑返回

    private var backGesture: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .onChanged { v in
                let t = v.translation
                guard t.width > 0, StripTargets.beginsHorizontally(dx: t.width, dy: t.height) || dragX > 0 else { return }
                dragX = reduce ? 0 : t.width
            }
            .onEnded { v in
                let t = v.translation
                let commits = StripTargets.backCommits(dx: t.width, dy: t.height, predictedDx: v.predictedEndTranslation.width)
                if commits {
                    let deeper = shell.hasSubPage
                    withAnimation(anim) { shell.back(); if deeper { dragX = 0 } }
                    if !deeper { Task { try? await Task.sleep(for: .milliseconds(400)); dragX = 0 } }
                    ConversationHaptics.soft()
                } else {
                    withAnimation(Motion.smooth) { dragX = 0 }
                }
            }
    }
}
