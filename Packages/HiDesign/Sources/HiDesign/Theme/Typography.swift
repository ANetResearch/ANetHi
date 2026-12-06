import CoreText
import SwiftUI

public enum HiDesign {
    /// Typography v2 uses two weights only (doc 35): Geist 400 / 500 and Geist Mono 400 / 500. PingFang SC is a system face.
    static let fontNames = ["Geist-Regular", "Geist-Medium", "GeistMono-Regular", "GeistMono-Medium"]

    private static let registered: Void = {
        for n in fontNames {
            if let url = Bundle.module.url(forResource: n, withExtension: "ttf", subdirectory: "Fonts") ?? Bundle.module.url(forResource: n, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }()

    /// App / 扩展启动时调用一次，注册捆绑的 Geist 字体。
    public static func bootstrap() { _ = registered }
}

// MARK: - Retired type APIs (doc 35 section 4.1)
//
// Kept only so branches written against the old names still compile after a merge; each maps onto the six roles and is flagged by
// scripts/lint-type.sh, so nothing in the tree may use them. Delete this section once the round 7 streams have merged.

@available(*, deprecated, message: "Use HiType (doc 35)")
public enum ShSize {
    case xs, sm13, sm, base, lg, xl, xl2, xl3, xl4, display
    var role: HiType {
        switch self {
        case .xs, .sm13: .caption
        case .sm: .callout
        case .base, .lg: .body
        case .xl: .title
        case .xl2, .xl3, .xl4, .display: .display
        }
    }
}

@available(*, deprecated, message: "Use HiType strong: (doc 35)")
public enum ShWeight {
    case regular, medium, semibold, bold
    var strong: Bool { self != .regular }
}

@available(*, deprecated, message: "Use .hiType(_:) or HiText (doc 35)")
public extension Font {
    static func sh(_ size: ShSize, _ weight: ShWeight = .regular) -> Font {
        .custom(size.role.face(strong: weight.strong), size: size.role.size, relativeTo: size.role.textStyle)
    }
    static func shMono(_ size: ShSize, _ weight: ShWeight = .regular) -> Font {
        .custom(HiType.meta.face(strong: weight.strong), size: HiType.meta.size, relativeTo: HiType.meta.textStyle)
    }
}
