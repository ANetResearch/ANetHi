import AppIntents
import HiCore
import HiDesign
import SwiftUI
import UIKit

@main
struct ANetHiApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase
    @UIApplicationDelegateAdaptor(ANetHiAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            root
                .hiLanguage()          // UX v3 §10：环境 locale + LanguageModel；整个 App（含 v2）随 App 内语言实时切换
                .tint(Color.sh.primary)
                .background(Color.sh.background)
                .environment(model)
                .environment(\.hiMarginPlus, model.settings.marginPlus)
                .environment(\.hiEnterSaves, model.settings.enterKeySaves)
                .onChange(of: phase) { _, p in
                    if p == .active { model.onActive(); PushCenter.shared.becameActive() }
                    HarnessLifecycle.shared.scenePhaseChanged(p)        // .inactive does nothing; .background starts the grace period
                }
                .task {
                    HarnessLifecycle.shared.appLaunched()
                    if SelfTest.requested { await SelfTest.run(model: model) }
                    #if DEBUG
                    await HarnessLifecycle.shared.debugRuns()
                    #endif
                }
                .onOpenURL { url in
                    #if DEBUG
                    if DebugNetFault.handle(url) { return }
                    #endif
                    // anethi://note → 键盘聚焦（控制中心「快速写」）；hi://run/<id> → 首页，该运行的卡占 Stage（Live Activity 点按）。
                    if let link = AppDeepLink.parse(url) { model.open(link) }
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
            IconStandardGallery()
        } else if PresenceGallery.requested {           // agent presence: every state in lock / island presentations (-HiFixture gallery-island)
            PresenceGallery()
        } else if SystemSurfacesGallery.requested {     // WP6 系统表面预览
            SystemSurfacesGallery()
        } else {
            HiView().overlay(alignment: .top) { if PresenceMirror.requested { PresenceMirror().padding(.top, 54) } }
        }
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
        PresenceWiring.installController()               // Live Activity 按钮可能在没有 UI 的后台启动里被点
        HarnessHost.shared.registerLaunchHandlers()      // BGAppRefresh / BGProcessing: before launch finishes (spec 4.1a item 7); nothing when harness.enabled is false
    }
}
