import SwiftUI      // outside #if DEBUG: `extension View { v3DebugHooks }` below is compiled in Release too
#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI

/// UX v3 调试场景注册表与启动参数（§13.8）。**只在这里解析启动参数**；`DebugLaunch.swift` 只保留 v2 的 `-HiFixture`/`-HiScene` 路径。
/// 每个 WP 在自己的 `V3<Name>Scenes.swift` 里实现 `static func register()`，用 `DebugScenes.register(name:handler:)` 注册场景；
/// WP0 已在 `bootstrap()` 里调用三个 `register()`，所以 WP 不需要改本文件。
///
/// 启动参数（`-Arg value`）：
/// `-HiFixture first-run|empty|typical-day|dense-day|six-months|unpaired|paired-demo|waiting-low|waiting-high`
/// `-HiScene <name>` · `-HiLang en|zh-Hans` · `-HiAppearance light|dark` · `-HiDynamicType xs…xxxl|ax1…ax5` · `-HiReduceMotion 1`
/// `-HiClock <ISO-8601>` · `-HiGreeting <key>` · `-HiPaired 0|1` · `-HiLiveScript kv-cache|fail-midway|en-only`
/// `-HiPause send-lift:0.5|age-shift:0.5` · `-HiStrip open` · `-HiTab memory|tasks|agents|settings` · `-HiTapReveal <index>`
///
/// UX v4（WP0，规格 12.5）新增：
/// `-HiMenu open|closed` ·
/// `-HiPage home|tasks|approvals|memory|insights|agents|settings`（别名 `-HiTab x`）·
/// `-HiDrawer peek:<id|last>|source:<n>|sent|marker:<n>|search:<q>|calendar|task:<id>|agent:<id>|pair` ·
/// `-HiLangSwitch en,zh`（场景自己截两张）· 新的 `-HiPause` 名：`menu-open` `handoff` `stream` `hold-approve` `morph` `shake`。
/// 场景注册：各 WP 在自己的 `register()` 里调用 `DebugScenes.register(name:handler:)`
/// （`V4HomeScenes` = WP2、`V4MenuScenes` / `V4PageScenes` = WP3、`V4GalleryScenes` = WP1）；夹具经 `V4Fixtures.named`。
@MainActor
enum DebugScenes {
    typealias Handler = @MainActor (NoteSession) async -> Void

    // MARK: 注册表

    private static var registry: [String: Handler] = [:]
    /// 注册一个场景（名字见规格 13.5）。重复注册覆盖。
    static func register(name: String, handler: @escaping Handler) { registry[name] = handler }
    static var sceneNames: [String] { registry.keys.sorted() }

    /// 画廊场景（WP1 的 `gallery-*`）：整屏替换根视图的纯展示页。`HiRootView`（WP0）在 v4 根下检查 `-HiScene` 是否是画廊名。
    /// 画廊也可以同时 `register(name:)` 一个场景处理器（可选）；ready 标记照常由 `v3DebugHooks` 写。
    typealias GalleryBuilder = @MainActor (NoteSession) -> AnyView
    private static var galleries: [String: GalleryBuilder] = [:]
    static func registerGallery(name: String, _ build: @escaping GalleryBuilder) { galleries[name] = build }
    static func gallery(for session: NoteSession) -> AnyView? {
        guard let n = sceneName, let b = galleries[n] else { return nil }
        return b(session)
    }

    // MARK: 启动参数

    nonisolated static func arg(_ name: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    struct Launch {
        var fixture: String? = DebugScenes.arg("-HiFixture")
        var scene: String? = DebugScenes.arg("-HiScene")
        /// `zh` is accepted for `zh-Hans`: `scripts/mac.sh test ui` passes KB_LANG=zh, and UI tests forward it as `-HiLang`.
        var language: AppLanguage? = DebugScenes.arg("-HiLang").flatMap { $0 == "zh" ? .zhHans : AppLanguage(rawValue: $0) }
        var appearance: ColorScheme? = {
            switch DebugScenes.arg("-HiAppearance") { case "light": .light; case "dark": .dark; default: nil }
        }()
        var dynamicType: DynamicTypeSize? = DebugScenes.arg("-HiDynamicType").flatMap(DebugScenes.dynamicType)
        var reduceMotion = DebugScenes.arg("-HiReduceMotion") == "1"
        var clock: Date? = DebugScenes.arg("-HiClock").flatMap { ISO8601DateFormatter().date(from: $0) }
        var greeting: String? = DebugScenes.arg("-HiGreeting")
        var paired: Bool? = DebugScenes.arg("-HiPaired").map { $0 == "1" }
        var liveScript: String? = DebugScenes.arg("-HiLiveScript")
        /// `("send-lift", 0.5)`：把某个动画冻结在进度 0…1，用来截运动中的画面。
        var pause: (name: String, fraction: Double)? = DebugScenes.arg("-HiPause").flatMap { s in
            let p = s.split(separator: ":"); guard p.count == 2, let f = Double(p[1]) else { return nil }
            return (String(p[0]), min(1, max(0, f)))
        }
        var tapReveal: Int? = DebugScenes.arg("-HiTapReveal").flatMap(Int.init)

        // MARK: UX v4（WP0）
        /// `-HiMenu open`，或 v3 别名 `-HiStrip open`。
        var menuOpen = DebugScenes.arg("-HiMenu") == "open"
        /// `-HiPage x`，或 v3 别名 `-HiTab x`（`memory|tasks|agents|settings`）。
        var page: MenuDestination? = DebugScenes.arg("-HiPage").flatMap(MenuDestination.init(rawValue:))
        /// `-HiDrawer kind[:arg]`。
        var drawer: (kind: String, arg: String?)? = DebugScenes.arg("-HiDrawer").map { s in
            let p = s.split(separator: ":", maxSplits: 1).map(String.init)
            return (p[0], p.count > 1 ? p[1] : nil)
        }
        /// `-HiLangSwitch en,zh`：场景依次切到这些语言各截一张。
        var langSwitch: [AppLanguage] = (DebugScenes.arg("-HiLangSwitch") ?? "").split(separator: ",").compactMap {
            switch $0 { case "en": .en; case "zh", "zh-Hans": .zhHans; default: nil }
        }
    }

    static let launch = Launch()

    /// `-HiScene <name>`；另外 `-HiFixture jev-bench` 是 `-HiScene jev-bench` 的别名（意图模型基准页，见 JevBench.swift）。
    static var sceneName: String? { launch.scene ?? (launch.fixture == "jev-bench" ? "jev-bench" : nil) }

    /// 某个动画被 `-HiPause` 冻结时的进度；否则 nil。
    static func pauseFraction(_ name: String) -> Double? { launch.pause?.name == name ? launch.pause?.fraction : nil }

    nonisolated static func dynamicType(_ s: String) -> DynamicTypeSize? {
        switch s {
        case "xs": .xSmall; case "s": .small; case "m": .medium; case "l": .large; case "xl": .xLarge; case "xxl": .xxLarge; case "xxxl": .xxxLarge
        case "ax1": .accessibility1; case "ax2": .accessibility2; case "ax3": .accessibility3; case "ax4": .accessibility4; case "ax5": .accessibility5
        default: nil
        }
    }

    // MARK: 启动

    private static var bootstrapped = false

    /// `ANetHiApp.init` 里调用一次，**先于第一次渲染**：写语言（不碰 AppleLanguages）、强制减弱动效、注册各 WP 场景。
    static func bootstrap() {
        guard !bootstrapped else { return }
        bootstrapped = true
        if let l = launch.language { LanguageStore.current = l; LanguageModel.shared.refresh() }
        else if ProcessInfo.processInfo.arguments.contains("-HiFixture") || ProcessInfo.processInfo.arguments.contains("-HiScene") {
            // 截图默认英文，与模拟器系统语言无关。
            LanguageStore.current = .en; LanguageModel.shared.refresh()
        }
        // 夹具每次启动都是新库 = 还没发送过：意图规格 9 的首次那一句跟着库走（否则前一个 UI 测试的发送让它永远不出现）。
        if launch.fixture != nil { UserDefaults.standard.removeObject(forKey: NoteSession.firstSendKey) }
        V4HomeScenes.register()       // WP2
        V4MenuScenes.register()       // WP3
        V4PageScenes.register()       // WP3
        V4GalleryScenes.register()    // WP1
        V4NodeScenes.register()       // WP-C
        InboxScenes.register()        // ANet Inbox (phase 4.1)
        HomeTaskScenes.register()     // Home, tasks and requests (ia-spec 3.2, lane ia-h2)
        JevBench.register()           // RUNTIME：意图模型基准
        AgentScenes.register()        // 本机 agent（意图规格 11）
        HistoryScenes.register()      // Home history and folded results (round 6)
        RouterScenes.register()       // 意图路由（意图规格 8、9）
        RouterReview.register()       // 意图路由的真实模型评审（docs/design/intent/21-router-review.md）
        PresenceScenes.register()     // agent presence 接线（文档 17 §9，阶段 2）
        DocumentScenes.register()     // note documents: Markdown / HTML (doc ux-v4/34)
        MarkdownScenes.register()     // rich text: answers, streaming, a report with media (doc ux-v4/36 "markdown")
        register(name: "stub-root") { _ in }
    }

    private static var cachedSession: NoteSession?

    /// v3 根用的会话：`-HiFixture` 给夹具库（独立临时库，不碰真实记忆），否则真实库。
    static func session(for model: AppModel) -> NoteSession {
        if let s = cachedSession { return s }
        let s: NoteSession
        if let fx = launch.fixture {
            let store = StreamFixtures.named(fx)
            if let c = launch.clock { store.clock = { c } }
            s = NoteSession(model: model, store: store, isFixture: true)
            s.debugPaired = launch.paired ?? (fx == "paired-demo")
        } else {
            if let c = launch.clock { model.noteStore.clock = { c } }
            s = NoteSession(model: model)
            if let p = launch.paired, let hub = model.commandCenter as? CommandHub {
                hub.setClient(p ? DemoANetClient(vault: model.vault, script: CommandStrings.demoScript) : UnpairedANetClient())
            }
        }
        s.forcedGreetingKey = launch.greeting
        cachedSession = s
        return s
    }

    /// 根视图 `.task` 里在 `session.start()` 之后调用：执行 `-HiScene` 场景，然后写 ready 标记（`scripts/shots.sh` 等它）。
    static func apply(_ session: NoteSession) async {
        if let name = sceneName, let h = registry[name] { await h(session) }
        try? await Task.sleep(for: .milliseconds(700))
        markReady()
    }

    /// 容器 `tmp/hi-ready` 写入时间戳。`scripts/shots.sh` 启动前删它、轮询它。
    static func markReady() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hi-ready")
        try? "\(Date().timeIntervalSince1970)".write(to: url, atomically: true, encoding: .utf8)
    }

    static func clearReady() {
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hi-ready"))
    }
}

/// 根视图的调试修饰：外观、动态字体、减弱动效、场景脚本、ready 标记。
struct V3DebugHooks: ViewModifier {
    let session: NoteSession
    func body(content: Content) -> some View {
        let l = DebugScenes.launch
        Group {
            if let t = l.dynamicType { content.dynamicTypeSize(t) } else { content }
        }
        .preferredColorScheme(l.appearance)
        // UI 测试读的计数：记忆条数与流里的条数（chat 发送后两者都不该变）。1 x 1、透明、不挡任何点按。
        .overlay(alignment: .topLeading) {
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("debug.counts")
                .accessibilityValue("memories=\((try? session.store.vault.count()) ?? -1) entries=\(session.entries.count) waiting=\((try? session.store.vault.approvals(states: [.waiting]).count) ?? -1) listen=\(session.model.listen.activeID == nil ? "off" : "on") end=\(session.model.listen.lastEnd?.rawValue ?? "-") turn=\(session.model.listen.turn.map { "\($0)" } ?? "-") said=\(session.model.listen.classifyCount) verdict=\(session.model.listen.lastHeardVerdict?.rawValue ?? "-") resumes=\(session.model.listen.resumeCount) understood=\(session.stage.understandingShownCount) out=\(session.router.outcome.map { "\($0.mode.rawValue)" } ?? "-")")
                .allowsHitTesting(false)
        }
        .task {
            await session.start()
            await DebugScenes.apply(session)
        }
    }
}
#endif

extension View {
    /// `HiRootView` 根上调用一次。Release 为空操作。
    func v3DebugHooks(session: NoteSession) -> some View {
        #if DEBUG
        modifier(V3DebugHooks(session: session))
        #else
        self
        #endif
    }
}
