import SwiftUI

/// 容器白名单 #1（§1.4）：截图 / 照片 / 关键帧缩略图。1 pt `Color.sh.border` 描边，圆角 12，**仅此一处**允许裁切与描边。
/// 内容由调用方给（已降采样的图，或缺素材时的中性占位）。
public struct FramedThumb<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    let content: Content

    public init(width: CGFloat, height: CGFloat, @ViewBuilder content: () -> Content) {
        self.width = width; self.height = height; self.content = content()
    }

    public var body: some View {
        content
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: ConversationTokens.thumbRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: ConversationTokens.thumbRadius, style: .continuous)
                    .strokeBorder(Color.sh.border, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: ConversationTokens.thumbRadius, style: .continuous))
    }
}

/// 缺素材 / 加载中的缩略图占位：muted 底 + 一个 Lucide `image` 图标。
public struct ThumbPlaceholderFill: View {
    public init() {}
    public var body: some View {
        ZStack {
            Color.sh.muted
            Icon(.image, size: 22).foregroundStyle(Color.sh.mutedForeground)
        }
    }
}
