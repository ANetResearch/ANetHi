import SwiftUI
import UIKit

/// 窗口尺寸与安全区（叠层定位用，UIKit 读取）。
@MainActor
public enum ShWindow {
    private static var window: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow ?? scenes.first?.keyWindow ?? scenes.first?.windows.first
    }
    public static var bounds: CGRect { window?.bounds ?? CGRect(x: 0, y: 0, width: 428, height: 926) }
    /// 窗口原点在屏幕坐标里的位置（全屏 App = 0,0）；键盘通知给的是屏幕坐标。
    public static var screenOrigin: CGPoint { window?.frame.origin ?? .zero }
    public static var insets: EdgeInsets {
        let i = window?.safeAreaInsets ?? UIEdgeInsets(top: 47, left: 0, bottom: 34, right: 0)
        return EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
    }
}

/// 把子视图铺在**窗口坐标系**里（不管宿主视图多小）：叠层（下拉、悬浮卡、对话框）用它定位。
struct ShWindowSpace<Content: View>: View {
    @ViewBuilder let content: (_ window: CGSize, _ insets: EdgeInsets) -> Content
    var body: some View {
        GeometryReader { g in
            let o = g.frame(in: .global).origin
            let b = ShWindow.bounds
            content(b.size, ShWindow.insets)
                .frame(width: b.width, height: b.height, alignment: .topLeading)
                .offset(x: -o.x, y: -o.y)
        }
    }
}

struct ShFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { let n = nextValue(); if n != .zero { value = n } }   // 没有该键的兄弟视图给默认值，不能覆盖
}
struct ShSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { let n = nextValue(); if n != .zero { value = n } }
}

extension View {
    /// 读取本视图在全局（窗口）坐标里的 frame。
    func shReadFrame(_ onChange: @escaping (CGRect) -> Void) -> some View {
        background { GeometryReader { g in Color.clear.preference(key: ShFrameKey.self, value: g.frame(in: .global)) } }
            .onPreferenceChange(ShFrameKey.self, perform: onChange)
    }
    func shReadSize(_ onChange: @escaping (CGSize) -> Void) -> some View {
        background { GeometryReader { g in Color.clear.preference(key: ShSizeKey.self, value: g.size) } }
            .onPreferenceChange(ShSizeKey.self, perform: onChange)
    }
}
