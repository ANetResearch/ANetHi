import HiCore
import HiDesign
import SwiftUI

/// UX v4 根：v4 是唯一的根。`-HiScene gallery-*`（DEBUG）整屏换成 HiDesign 画廊页。
struct HiRootView: View {
    let model: AppModel
    @State private var session: NoteSession

    init(model: AppModel, session: NoteSession? = nil) {
        self.model = model
        _session = State(initialValue: session ?? NoteSession(model: model))
    }

    var body: some View {
        #if DEBUG
        if let g = DebugScenes.gallery(for: session) {
            g.background(Color.sh.background).hiLanguage().v3DebugHooks(session: session)
        } else {
            V4Root(model: model, session: session).setupGuide(session: session)      // first launch (ia-spec 3.10)
        }
        #else
        V4Root(model: model, session: session).setupGuide(session: session)
        #endif
    }
}
