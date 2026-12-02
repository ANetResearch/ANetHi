import SwiftUI

/// `loader-circle` 旋转（1 s 线性）。减弱动效：静止（规格 2.6）。
public struct ShSpinner: View {
    var size: CGFloat
    public init(size: CGFloat = 16) { self.size = size }
    public var body: some View {
        Icon(.loaderCircle, size: size).foregroundStyle(Color.sh.mutedForeground)
            .spinning(true)
            .accessibilityHidden(true)
    }
}
