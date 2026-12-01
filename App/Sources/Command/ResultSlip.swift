import HiCore
import HiDesign
import SwiftUI

/// 结果条（§5.20a）：Agent 的结果以普通记忆写回页末（`agentResult`，来源 bot，批注 `来自 Mail Agent · 已存入记忆`，带未读点）。
struct ResultSlipView: View {
    let slip: SlipModel

    private var agent: String? { if case .result(let r) = slip.payload { r.agent } else { nil } }

    var body: some View {
        HiSlip(label: "RESULT", sub: agent) {
            Text(slip.body ?? slip.title ?? "")
                .hi(.note).foregroundStyle(Color.sh.foreground)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
