import AppIntents
import SwiftUI

@main
struct ANetHiApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            HiView()
                .environment(model)
                .onChange(of: phase) { _, p in if p == .active { model.onActive() } }
                .task { if SelfTest.requested { await SelfTest.run(model: model) } }
                .onOpenURL { url in
                    // anethi://note → 聚焦输入；anethi://memory、anethi://activity
                    switch url.host() {
                    case "note": model.focusInputToken += 1
                    case "memory": model.showMemory = true
                    case "activity": model.showActivity = true
                    default: break
                    }
                }
        }
    }

    init() {
        HiShortcuts.updateAppShortcutParameters()
    }
}
