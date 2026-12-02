import SwiftUI

/// WP3 拥有 body。v3 根：横向两页（便笺 + 160 pt 抽屉）+ 标签页覆盖层。
/// WP0 stub 约定（WP3 必须保留）：
/// - `init(model:session:)` 签名；`session` 缺省时用 `DebugScenes`（DEBUG 夹具）或真实库创建。
/// - 根上调用 `.v3DebugHooks(session:)` 一次（外观 / 动态字体 / 减弱动效 / 场景脚本 / ready 标记）。
/// - 根上 `.hiLanguage()`（环境 locale + LanguageModel），并把 `scenePhase` 转发给 `session.sceneChanged(_:)`。
/// - 消费并清空 `session.route`（`ShellRoute`）；`session.isPagerLocked` 为真时禁用横向翻页。
struct HiRootView: View {
    let model: AppModel
    @State private var session: NoteSession
    @State private var stripOpen = false
    @State private var destination: StripDestination?
    @Environment(\.scenePhase) private var phase

    init(model: AppModel, session: NoteSession? = nil) {
        self.model = model
        _session = State(initialValue: session ?? NoteSession(model: model))
    }

    var body: some View {
        ZStack {
            StripPager(isOpen: $stripOpen, isLocked: session.isPagerLocked) {
                ConversationPage(session: session)
            } strip: {
                StripView(session: session) { dest in destination = dest }
            }
            TabPageHost(session: session, destination: $destination)
        }
        .hiLanguage()
        .onChange(of: phase) { _, p in session.sceneChanged(p) }
        .onChange(of: session.route) { _, r in
            guard let r else { return }
            switch r {
            case .openStrip: stripOpen = true
            case .closeStrip: stripOpen = false
            case .tab(let d): destination = d
            default: break
            }
            session.routeHandled()
        }
        .task { await session.start() }
        .v3DebugHooks(session: session)
    }
}
