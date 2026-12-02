#if DEBUG
import Foundation
import HiCore

/// WP3 拥有（WP0 只建空壳）。页面夹具：six-months tasks-mixed tasks-unpaired agents-3 approvals-history insights-full storage-1_2gb（规格 12.5）。
/// `named` 返回 nil = 不是本表的夹具。
enum PageFixtures {
    @MainActor static func named(_ name: String) -> NoteStore? {
        switch name {
        default: nil
        }
    }
}
#endif
