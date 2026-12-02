#if DEBUG
import Foundation
import HiCore

/// WP-C 拥有（规格 5.5）。WP0 只放空壳让 `DebugScenes.bootstrap()` 编得过：
/// `node-drawer` `node-drawer-awaiting` `pair-invite` `pair-waiting` `pair-notyet` `bg-drawer` `bg-drawer-off` `agents-node` `tasks-inbound` `approval-new-sender`；
/// 夹具用 `FakeNodeControl` / `FakeHarnessEngine`；启动参数 `-HiDrawer node|hub|bg|pair`。
@MainActor
enum V4NodeScenes {
    static func register() {
        // WP-C C1 (spec 7.4): wake(.refresh) against FakeNodeControl with 3 inbound tasks; prints HARNESSTEST PASS/FAIL lines.
        DebugScenes.register(name: "harness-selftest") { _ in await HarnessSelfTest.run() }
    }
}
#endif
