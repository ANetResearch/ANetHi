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
