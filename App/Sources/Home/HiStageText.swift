import HiCore
import HiDesign
import SwiftUI
import UIKit

/// Stage 上的字（规格 2.3）：只是排版，没有容器、没有下划线、没有颜色（A6）。
/// Geist 没有 CJK 字形，缺字时系统回退 PingFang SC（同字号同字重）。字号随 Dynamic Type 缩放，上限 AX1。
struct HiStageText: View {
    let text: String
    var size: StageSize = .stage
    var muted = false

    init(_ text: String, size: StageSize = .stage, muted: Bool = false) { self.text = text; self.size = size; self.muted = muted }

    var body: some View {
        Text(text)
            .font(HiStageFont.font(size))
            .tracking(size.points * size.trackingEm)
            .lineSpacing(size.leading - size.points * 1.2)
            .foregroundStyle(muted ? Color.sh.mutedForeground : Color.sh.foreground)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

enum HiStageFont {
    static func font(_ size: StageSize) -> Font {
        .custom(size.weightFace, size: size.points, relativeTo: size.textStyle)
    }

    /// UIKit 版（布局里量空格与基线用；不随 Dynamic Type）。
    static func ui(_ size: StageSize) -> UIFont {
        UIFont(name: size.weightFace, size: size.points) ?? .systemFont(ofSize: size.points, weight: size <= .m ? .medium : .regular)
    }
}

/// Meta 行（13/18 muted）。
struct HiMetaText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground)
            .fixedSize(horizontal: false, vertical: true)
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}

/// Mono 小标签（Geist Mono 11，大写，+0.08em）：日期、来源行。
struct HiMonoCaption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.custom("GeistMono-Medium", size: 11, relativeTo: .caption2)).tracking(0.88)
            .foregroundStyle(Color.sh.mutedForeground)
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}
