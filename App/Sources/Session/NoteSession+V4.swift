import Foundation
import HiCore
import HiDesign
import SwiftUI

/// UX v4 引擎外观补充（WP0 拥有，冻结）。WP2 / WP3 通过它读 / 写审批与「有事等你」，不改 `NoteSession`。
extension NoteSession {
    /// 待批准的审批，按 Stage 仲裁器的顺序：风险降序，再时间升序（规格 5.5）。已在本地决定过的（夹具）不再出现。
    var pendingApprovalsSorted: [PendingItem] {
        waiting.filter { $0.kind == .approval && stage.localDecisions[$0.id] == nil }
            .sorted { $0.risk != $1.risk ? $0.risk > $1.risk : ($0.since != $1.since ? $0.since < $1.since : $0.id < $1.id) }
    }

    /// 菜单触发器上的 `ShDot`：有待批准的审批，或有未读结果（P14：红点只给等待 / 未读）。
    var unreadOrWaiting: Bool { unreadCount > 0 || !pendingApprovalsSorted.isEmpty }

    /// 决定一条审批（允许一次 / 拒绝）。配对时走指令中心（含传输确认）；夹具 / 未配对时只记本地决定。
    /// 高风险的「按住」由调用方（`HiHoldToConfirm`）保证；这里不弹确认。
    func decide(_ approvalID: String, allow: Bool) async {
        if let hub, !isFixture {
            _ = await hub.resolve(approvalID, allow ? .allow : .deny, scope: .once, channel: .inApp)
            refreshToday()
        } else {
            stage.localDecisions[approvalID] = allow
        }
    }
}
