import Foundation
import HiCore

// Onboarding 字符串表（App/Resources/Onboarding.xcstrings，en + zh-Hans）。源码写英文，译文在表里。
// E4（Index）也用这张表（key 前缀 perm.* / setting.* / onboard.* / recent.* / lock 归 WP5）。

/// 取 Onboarding 表内文案。
func L(_ key: String.LocalizationValue, comment: StaticString = "") -> String {
    String(localized: key, table: "Onboarding", bundle: .main.hi, locale: .hi, comment: comment)
}

/// 带格式参数的文案（`%lld` / `%@`）：key 是不含插值的格式串。
func LF(_ format: String, _ args: CVarArg...) -> String {
    String(format: String(localized: String.LocalizationValue(format), table: "Onboarding", bundle: .main.hi, locale: .hi), locale: .hi, arguments: args)
}
