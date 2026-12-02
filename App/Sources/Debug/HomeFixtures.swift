#if DEBUG
import Foundation
import HiCore

/// WP2 拥有（WP0 只建空壳）。Home 夹具：empty returning ask-3-sources ask-long ask-none ask-offline ask-failed ask-deleted-source ask-with-redactions approval-low approval-high approval-queue-3 task-draft task-queued-unpaired mic-denied typical-day dense-day burst-screenshots（规格 12.5）。
/// `named` 返回 nil = 不是本表的夹具。
enum HomeFixtures {
    @MainActor static func named(_ name: String) -> NoteStore? {
        switch name {
        default: nil
        }
    }
}
#endif
