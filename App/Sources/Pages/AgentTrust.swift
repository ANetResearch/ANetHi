import HiCore
import HiDesign
import Observation
import SwiftUI

/// 每个代理的默认信任档（0…3，规格 §7.3 的 T0…T3）。存 App Group（`agent.trust.<name>`）。
///
/// **接线（评审修复）**：`NoteSession.handToAgent` 建草稿后把这里的档设成该草稿的 `trust`（T3 封顶为 T2，因为 T3 要逐任务 Face ID）。
/// **与引擎的对应**：引擎 `TrustLevel` = lookOnly 0 / askEveryStep 1 / trustedForTask 2 / autopilot 3，信任是**每个任务**一份
/// （`TaskRecord.trust`，`CommandHub.setTrust` / `grantAutopilot`，T3 需要 Face ID + 范围 + 到期）。规格的 T0…T3 是**每个代理**的默认偏好，
/// 引擎里没有这一层，所以这里只存与展示（文案按下标取，改名不改文案），不改任务创建时的默认档。
/// T3 的「高风险仍会询问」由引擎保证：自动放行只覆盖 `ActionCategory`（send / calendar / files），外发原文、付款、删除永远不在其列（`TrustGrant.covers`，AgentTests）。
enum AgentTrust {
    /// 没设过 = T1（每步都问）。以前这里把没设过读成 0（只看），于是新代理的草稿默认是「只看」、列表里挂一个 T0 徽标。
    static func level(for agent: String) -> Int {
        guard let v = HiSharedDefaults.store.object(forKey: "agent.trust." + agent) as? Int else { return TrustLevel.askEveryStep.rawValue }
        return min(3, max(0, v))
    }
    static func set(_ level: Int, for agent: String) {
        HiSharedDefaults.store.set(min(3, max(0, level)), forKey: "agent.trust." + agent)
    }
}
