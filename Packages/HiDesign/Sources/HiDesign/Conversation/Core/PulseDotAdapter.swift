import SwiftUI

/// 录音 / 聆听的红点（brand 红，6 pt）。复用现有 `PulseDot`（减弱动效下静止）。
public struct PulseDotAdapter: View {
    var size: CGFloat
    public init(size: CGFloat = 6) { self.size = size }
    public var body: some View { PulseDot(color: Color.sh.brand, size: size) }
}
