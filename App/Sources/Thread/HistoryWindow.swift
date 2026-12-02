import HiCore
import HiDesign
import SwiftUI

/// 历史窗口：顶部哨兵（自动加载更早的，不是下拉刷新）与 `Back to now`（§3.4）。
/// 载入更早的行后，把之前可见的顶行钉回原位，避免内容跳动。
struct HistorySentinel: View {
    let session: NoteSession
    let anchorID: () -> String?
    let proxy: ScrollViewProxy
    @State private var loading = false

    var body: some View {
        Color.clear
            .frame(height: 1)
            .onAppear {
                guard session.hasMoreBefore, !loading else { return }
                loading = true
                let keep = anchorID()
                Task { @MainActor in
                    await session.loadEarlier()
                    try? await Task.sleep(for: .milliseconds(60))
                    if let keep { proxy.scrollTo(keep, anchor: .top) }
                    loading = false
                }
            }
    }
}

/// `Back to now`：滚到离最新很远（> 1.5 屏）时，右下角出现的文字动作。唯一的回程入口。
struct BackToNow: View {
    let action: () -> Void
    var body: some View {
        TextAction(V3.strip("back.now"), action: action)
            .padding(.trailing, 0)
            .transition(.opacity)
    }
}
