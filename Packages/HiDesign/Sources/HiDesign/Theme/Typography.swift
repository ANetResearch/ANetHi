import CoreText
import SwiftUI

/// Tailwind v4 文本刻度（pt），随 Dynamic Type 缩放。字体 Geist（SIL OFL），中文回退 PingFang SC。
public enum ShSize {
    case xs, sm13, sm, base, lg, xl, xl2, xl3, xl4, display
    var points: CGFloat {
        switch self { case .xs: 12; case .sm13: 13; case .sm: 14; case .base: 16; case .lg: 18; case .xl: 20; case .xl2: 24; case .xl3: 30; case .xl4: 52; case .display: 64 }
    }
    var style: Font.TextStyle {
        switch self {
        case .xs: .caption; case .sm13: .footnote; case .sm: .subheadline; case .base: .body; case .lg: .title3
        case .xl: .title2; case .xl2: .title; case .xl3: .largeTitle; case .xl4: .largeTitle; case .display: .largeTitle
        }
    }
}

public enum ShWeight {
    case regular, medium, semibold, bold
    var face: String {
        switch self { case .regular: "Geist-Regular"; case .medium: "Geist-Medium"; case .semibold: "Geist-SemiBold"; case .bold: "Geist-Bold" }
    }
    var monoFace: String { self == .regular ? "GeistMono-Regular" : "GeistMono-Medium" }
}

public extension Font {
    static func sh(_ size: ShSize, _ weight: ShWeight = .regular) -> Font {
        .custom(weight.face, size: size.points, relativeTo: size.style)
    }
    static func shMono(_ size: ShSize, _ weight: ShWeight = .regular) -> Font {
        .custom(weight.monoFace, size: size.points, relativeTo: size.style)
    }
}

public extension View {
    func shFont(_ size: ShSize, _ weight: ShWeight = .regular) -> some View { font(.sh(size, weight)) }
}

public enum HiDesign {
    private static let registered: Void = {
        let names = ["Geist-Regular", "Geist-Medium", "Geist-SemiBold", "Geist-Bold", "GeistMono-Regular", "GeistMono-Medium"]
        for n in names {
            if let url = Bundle.module.url(forResource: n, withExtension: "ttf", subdirectory: "Fonts") ?? Bundle.module.url(forResource: n, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }()

    /// App / 扩展启动时调用一次，注册捆绑的 Geist 字体。
    public static func bootstrap() { _ = registered }
}
