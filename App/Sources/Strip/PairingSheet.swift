import HiCore
import HiDesign
import SwiftUI

/// `Pair now`（§7.4）。真正的配对流程（与 ANet 网络握手）尚不存在（`UnpairedANetClient` 是唯一实现），
/// 所以这里**诚实地**说明：现在配不了，任务先留在这台手机上，什么都不会发出。配对完成后 Tasks 页会出现 `Send all`。
struct PairingSheet: View {
    let onDone: () -> Void

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 20) {
            Text(verbatim: V3.strip("pair.soon.title")).conversationText(.heroM).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: V3.strip("pair.soon.body")).conversationText(.hi, ink: ConversationTokens.Ink.hi).fixedSize(horizontal: false, vertical: true)
            TextAction(V3.strip("common.done"), action: onDone)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24).padding(.top, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .conversationPaper()
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .hiLanguage()
    }
}
