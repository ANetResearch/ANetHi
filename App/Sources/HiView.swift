import HiCore
import SwiftUI

/// 首页：薄壳。根是 `HiRootView`（UX v3）。
struct HiView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        #if DEBUG
        HiRootView(model: model, session: DebugScenes.session(for: model))
        #else
        HiRootView(model: model)
        #endif
    }
}
