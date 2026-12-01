import HiCore
import SwiftUI

/// 首页：薄壳，转到便笺主屏（design ux-v2）。旧的 Hi 输入页 + Memory/Activity 导航已退役：
/// `MemoryView / MemoryDetailView / ActivityView` 仍可编译但无入口，切换提交时删除。
struct HiView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        #if DEBUG
        if let cfg = NoteDebug.cached {
            NoteScreen(model: model, debug: cfg)
        } else {
            NoteScreen(model: model, store: model.noteStore)
        }
        #else
        NoteScreen(model: model, store: model.noteStore)
        #endif
    }
}

#if DEBUG
extension NoteDebug {
    @MainActor static let cached: Config? = make()
}
#endif
