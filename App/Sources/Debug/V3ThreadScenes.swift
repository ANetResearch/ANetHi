#if DEBUG
import Foundation
import HiCore

/// WP1 拥有。线程场景（规格 13.5）：每个名字同时是 `-HiFixture`（`ThreadFixtures`），这里只做「落地之后」的事：
/// 问候覆盖、配对状态、展开审批、滚动位置、tap-reveal。
/// 截图：`scripts/wp1-shots.sh`（`-HiFixture <scene> -HiScene <scene>`）。
enum V3ThreadScenes {
    /// 每个场景的问候：`nil` = 安静（页面以最新的实质性话轮结尾）。
    private static func greeting(_ scene: String) -> GreetingPolicy.Greeting? {
        switch scene {
        case "typical", "greeting-evening", "typical-day": GreetingPolicy.Greeting(key: "hero.evening")
        case "waiting-line-low", "waiting-low", "approval-low":
            GreetingPolicy.Greeting(key: "hero.waiting.low", action: .review)
        case "unpaired-greeting":
            GreetingPolicy.Greeting(key: "hero.queued", args: [.int(2)], captionKey: "task.queued.sub", action: .pairNow)
        case "typical-ink-aging", "tap-actions", "back-to-now", "dense-day", "six-months", "digest-old": nil
        default: nil
        }
    }

    @MainActor static func register() {
        for name in ThreadFixtures.names {
            DebugScenes.register(name: name) { session in
                let st = session.thread
                switch name {
                case "first-run": st.greetingOverride = .auto
                default:
                    if let g = greeting(name) { st.greetingOverride = .force(g) } else { st.greetingOverride = .none }
                }
                session.debugPaired = ["task-draft-paired", "paired-demo", "task-running", "task-done"].contains(name)
                switch name {
                case "approval-high-expanded": st.autoExpandedHigh = true; st.reviewOpen = true
                case "error-save": st.debugUnsaved = ["fx_lost"]
                default: break
                }
                try? await Task.sleep(for: .milliseconds(350))
                switch name {
                case "tap-actions":
                    if let t = st.model?.items.last(where: { $0.speaker == .you }) { st.toggleTapReveal(t.id) }
                case "back-to-now":
                    if let id = st.model?.items.dropFirst(10).first?.id { session.requestScroll(id, anchor: .top, animated: false) }
                default:
                    session.requestScroll("bottom", anchor: .bottom, animated: false)
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }
}
#endif
