#if DEBUG
import HiDesign
import SwiftUI
import UIKit

/// 仅 DEBUG：ICON-STD v1 标准页（规格 10.3.8）。`-HiScene gallery-icons`（或 `-HiRoute icons`）。
/// 第一屏：尺寸 x 描边（含 1x / 2x / 3x 像素取整放大图）、按角色一行（浅 / 深各一栏）；`-HiIconPart morph` = 封闭变形列表的静止帧；
/// `-HiIconPart catalogue` = 全部 Lucide 图标。所有数据来自 HiDesign：`IconStandard` / `MorphPairs`，画廊里不写第二份。
struct IconStandardGallery: View {
    enum Part: String { case roles, morph, catalogue }
    let part: Part

    init(part: Part? = nil) {
        if let part { self.part = part; return }
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-HiIconPart"), i + 1 < a.count, let p = Part(rawValue: a[i + 1]) { self.part = p } else { self.part = .roles }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Icons \u{00B7} ICON-STD v1").font(.sh(.xl, .semibold)).foregroundStyle(Color.sh.foreground)
                switch part {
                case .roles: roles
                case .morph: morph
                case .catalogue: catalogue
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Color.sh.background)
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.shMono(.xs, .medium)).tracking(0.96).textCase(.uppercase).foregroundStyle(Color.sh.mutedForeground)
    }

    // MARK: 尺寸 x 描边 x 像素取整

    private var roles: some View {
        VStack(alignment: .leading, spacing: 18) {
            label("Size, stroke (pt), pixel snap")
            VStack(alignment: .leading, spacing: 8) {
                ForEach(IconStandard.gallerySizes, id: \.self) { size in
                    HStack(spacing: 14) {
                        Text("\(Int(size))").font(.shMono(.sm, .medium)).frame(width: 24, alignment: .trailing)
                        ForEach(IconStandard.galleryScales, id: \.self) { scale in
                            SnapSample(size: size, scale: scale)
                        }
                        Spacer(minLength: 0)
                        Text(String(format: "%.2f \u{2192} %.3f", IconStroke.base(size), IconStroke.forSize(size, displayScale: 3)))
                            .font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground)
                    }
                }
            }
            .foregroundStyle(Color.sh.foreground)
            label("Roles \u{00B7} light | dark")
            HStack(alignment: .top, spacing: 0) {
                rolePanel(.light)
                rolePanel(.dark)
            }
            .clipShape(RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous).strokeBorder(Color.sh.border))
        }
    }

    private func rolePanel(_ scheme: ColorScheme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(IconStandard.roles.enumerated()), id: \.offset) { _, r in
                HStack(spacing: 8) {
                    ZStack {
                        if r.onPrimary { Circle().fill(Color.sh.primary).frame(width: 32, height: 32) }       // lint-ui:allow gallery swatch
                        Icon(r.icon, size: r.size).foregroundStyle(r.tone.color)
                    }
                    .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(r.role).font(.shMono(.xs)).foregroundStyle(Color.sh.foreground).lineLimit(2).minimumScaleFactor(0.7)
                        Text("\(Int(r.size)) \u{00B7} \(r.tone.rawValue)").font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 36)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sh.background)
        .environment(\.colorScheme, scheme)
    }

    // MARK: 变形列表的静止帧

    private var morph: some View {
        VStack(alignment: .leading, spacing: 12) {
            label("Allowed morph pairs \u{00B7} rest frame 0 | 1 \u{00B7} \(MorphPairs.all.count)")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(MorphPairs.all, id: \.id) { p in
                    HStack(spacing: 8) {
                        MorphIconFrame(from: p.from, to: p.to, progress: 0, size: 24)
                        Icon(p.from, size: 24)
                        MorphIconFrame(from: p.from, to: p.to, progress: 1, size: 24)
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(p.id).font(.shMono(.xs)).lineLimit(1).minimumScaleFactor(0.6)
                            Text(p.reversible ? "both ways" : "one way").font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground)
                        }
                    }
                    .foregroundStyle(Color.sh.foreground)
                    .padding(10)
                    .overlay(RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous).strokeBorder(Color.sh.border))
                }
            }
            Text("Anything not listed uses the Icon swap cross-fade. Reduced motion: instant swap or 150 ms fade, no spring, no rotation.")
                .font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground)
        }
    }

    // MARK: 全部图标

    private var catalogue: some View {
        let all = LucideIcon.all.sorted { $0.key < $1.key }.map(\.value)
        return VStack(alignment: .leading, spacing: 12) {
            label("Catalogue \u{00B7} \(all.count) \u{00B7} lucide-static 1.85.0")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 14) {
                ForEach(all, id: \.name) { ic in
                    VStack(spacing: 4) {
                        Icon(ic, size: 24).foregroundStyle(Color.sh.foreground)
                        Text(ic.name).font(.shMono(.xs)).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(Color.sh.mutedForeground)
                    }
                }
            }
        }
    }
}

/// 一个尺寸在某个显示比例下的真实渲染（`ImageRenderer`），放大 4 倍并关闭插值，肉眼看得到像素是否整。
private struct SnapSample: View {
    let size: CGFloat
    let scale: CGFloat
    var body: some View {
        let r = ImageRenderer(content: Icon(.chevronRight, size: size).environment(\.displayScale, scale).foregroundStyle(Color.sh.foreground)
            .frame(width: size, height: size))
        r.scale = scale
        return VStack(spacing: 2) {
            if let ui = r.uiImage {
                Image(uiImage: ui).interpolation(.none).resizable().frame(width: size * 2, height: size * 2)
                    .background(Color.sh.muted)
            }
            Text("\(Int(scale))x").font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground)
        }
    }
}
#endif
