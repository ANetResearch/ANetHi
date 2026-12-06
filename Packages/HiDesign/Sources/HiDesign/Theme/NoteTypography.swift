import SwiftUI

// The note roles (`HiTextRole`: note / answer / margin / stamp / time) and the "margin +1" preference are retired (doc 35 section 5):
// notes are `HiType.body`, Hi's margin voice is `caption` muted (sans), stamps `caption` strong, times `meta`; Dynamic Type replaces +1.

private struct HiEnterSavesKey: EnvironmentKey { static let defaultValue = true }

public extension EnvironmentValues {
    /// 回车 = 保存（默认）；false = 换行（用 ↑ 保存）。
    var hiEnterSaves: Bool {
        get { self[HiEnterSavesKey.self] }
        set { self[HiEnterSavesKey.self] = newValue }
    }
}
