import AppIntents
import HiCore
import HiDesign
import SwiftUI

@main
struct ANetHiApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            root
                .hiLanguage()          // UX v3 §10：环境 locale + LanguageModel；整个 App（含 v2）随 App 内语言实时切换
                .tint(Color.sh.primary)
                .background(Color.sh.background)
                .environment(model)
                .environment(\.hiMarginPlus, model.settings.marginPlus)
                .environment(\.hiEnterSaves, model.settings.enterKeySaves)
                .onChange(of: phase) { _, p in if p == .active { model.onActive() } }
                .task { if SelfTest.requested { await SelfTest.run(model: model) } }
                .onOpenURL { url in
                    // anethi://note → 键盘聚焦（控制中心「快速写」）；其余入口都回到便笺页。
                    switch url.host() {
                    case "note": model.focusInputToken += 1
                    default: break
                    }
                }
        }
    }

    @ViewBuilder private var root: some View {
        #if DEBUG
        let route: String? = {
            let a = ProcessInfo.processInfo.arguments
            guard let i = a.firstIndex(of: "-HiRoute"), i + 1 < a.count else { return nil }
            return a[i + 1]
        }()
        if route == "icons" {
            IconGalleryView()
        } else if route == "note-gallery" {
            NoteGalleryView()
        } else if SystemSurfacesGallery.requested {     // WP6 系统表面预览
            SystemSurfacesGallery()
        } else if CommandGalleryRoute.requested {      // WP4 画廊
            CommandGalleryView()
        } else if let v = OnboardingDebug.route() { v }   // WP5 预览宿主
        else { HiView() }
        #else
        HiView()
        #endif
    }

    init() {
        #if DEBUG
        DebugScenes.bootstrap()      // -HiLang 等：先于第一次渲染
        #endif
        HiDesign.bootstrap()
        SpeechLanguage.bootstrapIfNeeded()     // 首次启动、引导之前：由系统/键盘语言推断一次语音语言并持久化（§10.5）
        HiShortcuts.updateAppShortcutParameters()
        LanguageSurfaces.start()      // 切换界面语言后重载小组件 / 控件 / 实时活动（§10.4）
    }
}
