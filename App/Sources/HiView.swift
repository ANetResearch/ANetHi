import HiCore
import SwiftUI

/// 首页：薄壳。UX v3 的根是 `HiRootView`；`-HiV3 0`（DEBUG）或 Release（收尾清理前）回到 v2 的便笺主屏。
struct HiView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if HiV3.enabled {
            #if DEBUG
            HiRootView(model: model, session: DebugScenes.session(for: model))
            #else
            HiRootView(model: model)
            #endif
        } else {
            legacy
        }
    }

    @ViewBuilder private var legacy: some View {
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
