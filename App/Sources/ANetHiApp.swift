import AppIntents
import HiDesign
import SwiftUI

@main
struct ANetHiApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            root
                .tint(Color.sh.primary)
                .background(Color.sh.background)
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

    @ViewBuilder private var root: some View {
        #if DEBUG
        if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-HiRoute"),
           i + 1 < ProcessInfo.processInfo.arguments.count, ProcessInfo.processInfo.arguments[i + 1] == "icons" {
            IconGalleryView()
        } else if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-HiRoute"),
                  i + 1 < ProcessInfo.processInfo.arguments.count, ProcessInfo.processInfo.arguments[i + 1] == "note-gallery" {
            NoteGalleryView()
        } else if CommandGalleryRoute.requested {      // WP4 画廊（App/Sources/Command/CommandGallery.swift）
            CommandGalleryView()
        } else { HiView() }
        #else
        HiView()
        #endif
    }

    init() {
        HiDesign.bootstrap()
        HiShortcuts.updateAppShortcutParameters()
    }
}
