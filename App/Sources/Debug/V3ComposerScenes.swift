#if DEBUG
import Foundation

/// WP2 拥有。在这里注册本 WP 的调试场景（名字见规格 13.5）：
///
///     DebugScenes.register(name: "typical") { session in
///         session.requestScroll("bottom", animated: false)
///     }
///
/// 场景在 `-HiScene <name>` 时由根视图在 `session.start()` 之后执行；返回后 0.7 s 写 ready 标记。
/// 夹具由 `-HiFixture`（`StreamFixtures.named`，WP1 维护）提供。
enum V3ComposerScenes {
    @MainActor static func register() {
        // WP2：在此注册场景。
    }
}
#endif
