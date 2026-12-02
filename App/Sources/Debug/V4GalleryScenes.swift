#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI

/// WP1 拥有（WP0 只建空壳）。`DebugScenes.bootstrap()` 已调用 `V4GalleryScenes.register()`：
/// 用 `DebugScenes.register(name: "scene-name") { session in … }` 注册场景（规格 12.4 的场景清单）。
/// 场景在根视图 `.task` 里、`session.start()` 之后执行；`scripts/shots.sh` 等 `ready` 标记再截图。
enum V4GalleryScenes {
    @MainActor static func register() {
    }
}
#endif
