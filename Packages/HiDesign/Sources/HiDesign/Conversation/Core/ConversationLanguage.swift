import HiCore
import SwiftUI

/// 把「界面语言」接进 SwiftUI：环境 `\.locale`（`Text("字面量")` 跟随）+ 注入 `LanguageModel`。
/// 用在 App 根、Widget 根、Share 根。**不要**用 `.id(language)` 重建（会丢录音 UI 与滚动位置）。
/// 修饰器的 body 读 `LanguageModel.current`，所以切换语言时只重算依赖它的视图。
public extension View {
    func hiLanguage() -> some View { modifier(HiLanguageEnvironment()) }
}

struct HiLanguageEnvironment: ViewModifier {
    func body(content: Content) -> some View {
        let lang = LanguageModel.shared.current
        content
            .environment(\.locale, lang.locale)
            .environment(LanguageModel.shared)
    }
}
