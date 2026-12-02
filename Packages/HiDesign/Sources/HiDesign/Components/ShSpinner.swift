import SwiftUI

/// `loader-circle` 旋转（1 s 线性）。减弱动效：静止（规格 2.6）。
public struct ShSpinner: View {
    var size: CGFloat
    var inherits: Bool
    /// `inherits`：沿用外层前景色（放进按钮里时）；缺省 `mutedForeground`。
    public init(size: CGFloat = 16, inherits: Bool = false) { self.size = size; self.inherits = inherits }
    public var body: some View {
        Icon(.loaderCircle, size: size).foregroundStyle(inherits ? AnyShapeStyle(.foreground) : AnyShapeStyle(Color.sh.mutedForeground))
            .spinning(true)
            .accessibilityHidden(true)
    }
}
