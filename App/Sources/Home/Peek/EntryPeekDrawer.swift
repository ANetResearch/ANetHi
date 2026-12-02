import HiCore
import HiDesign
import SwiftUI

/// Trace / Memory 行的 Peek 抽屉内容（规格 4.4；**WP2 拥有，替换本文件**；`init(session:entryID:)` 签名冻结）。
/// WP3 的 Memory 行 / 搜索结果用 `EntryPeekDrawer` 作为 `ShDrawer` 的内容；WP2 的 Trace 点按也用它。
struct EntryPeekDrawer: View {
    let session: NoteSession
    let entryID: String
    init(session: NoteSession, entryID: String) { self.session = session; self.entryID = entryID }

    var body: some View {
        ShDrawerHeader {
            ShDrawerTitle(entryID)
        }
    }
}
