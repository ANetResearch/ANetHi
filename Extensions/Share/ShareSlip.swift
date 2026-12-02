import HiCore
import HiDesign
import Observation
import SwiftUI

/// Hi Share（design ux-v2 §10.4）：不是表单，是一张小便笺自底部落下。
/// 没有附言、没有保存按钮：打开即存（只写 App Group spool，不联网、不开数据库、不加载模型），
/// `已存` 章落下后 0.8 秒自动收起回到原 App；用户碰了便笺则留住，由 `完成` 收起。
/// 失败不自动关闭：`NOT SAVED` + `重试 / 取消`。
@MainActor @Observable
final class ShareModel {
    enum Phase { case saving, saved, failed }
    var phase: Phase = .saving
    var preview = ""
    var touched = false
}

struct ShareSlip: View {
    let model: ShareModel
    let retry: () -> Void
    let cancel: () -> Void
    let done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var landed = false

    var body: some View {
        HiLiveSlipView(.share(preview: model.preview.isEmpty ? Bundle.main.hi.localizedString(forKey: "Saving…", value: nil, table: nil) : model.preview,
                              state: shareState)) { trailing }
            .background { RoundedRectangle(cornerRadius: HiNote.slipRadius).fill(Color.sh.background).shShadow(.md) }
            .padding(.horizontal, 16).padding(.bottom, 12)
            .offset(y: landed || reduce ? 0 : 120).opacity(landed || reduce ? 1 : 0)
            .animation(reduce ? nil : Motion.smoothOut(Motion.base), value: landed)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { model.touched = true })
            .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { _ in model.touched = true })
            .onAppear { landed = true }
    }

    private var shareState: ShareState {
        switch model.phase { case .saving: .saving; case .saved: .saved; case .failed: .failed }
    }

    @ViewBuilder private var trailing: some View {
        switch model.phase {
        case .failed:
            HStack(spacing: 6) {
                Button(action: cancel) { Text(verbatim: Bundle.main.hi.localizedString(forKey: "Cancel", value: nil, table: nil)).fixedSize() }.buttonStyle(.sh(.ghost, size: .sm))
                Button(action: retry) { Text(verbatim: Bundle.main.hi.localizedString(forKey: "Retry", value: nil, table: nil)).fixedSize() }.buttonStyle(.sh(.outline, size: .sm))
            }
        case .saved where model.touched:
            Button(action: done) { Text(verbatim: Bundle.main.hi.localizedString(forKey: "Done", value: nil, table: nil)) }.buttonStyle(.sh(.outline, size: .sm))
        default: EmptyView()
        }
    }
}

