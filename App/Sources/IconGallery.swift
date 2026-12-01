#if DEBUG
import HiDesign
import SwiftUI

/// 仅 DEBUG：`-HiRoute icons`。全部 Lucide 图标 + 典型变形对在 0 / .25 / .5 / .75 / 1 的定格帧 + 一对实时循环。
struct IconGalleryView: View {
    @State private var flip = false
    private let pairs: [(LucideIcon, LucideIcon)] = [
        (.mic, .stop), (.screenShare, .stop), (.arrowUp, .loaderCircle), (.arrowUp, .check),
        (.plus, .x), (.chevronDown, .chevronUp), (.copy, .check), (.hi, .sparkles),
    ]
    private var all: [LucideIcon] { LucideIcon.all.sorted { $0.key < $1.key }.map(\.value) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !ProcessInfo.processInfo.arguments.contains("-HiGalleryAll") {
                Text("Morph pairs · progress 0 / .25 / .5 / .75 / 1").font(.sh(.sm, .medium))
                ForEach(Array(pairs.enumerated()), id: \.offset) { _, p in
                    HStack(spacing: 14) {
                        ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { t in
                            MorphIconFrame(from: p.0, to: p.1, progress: t, size: 32)
                        }
                        Spacer()
                        Text("\(p.0.name)>\(p.1.name)").font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground)
                    }
                }
                HStack(spacing: 16) {
                    MorphIcon(flip ? .x : .plus, size: 32)
                    MorphIcon(flip ? .stop : .mic, size: 32)
                    Button("toggle") { flip.toggle() }.buttonStyle(.sh(.outline, size: .sm))
                }
                }
                Text("All icons · \(all.count)").font(.sh(.sm, .medium)).padding(.top, 8)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 14) {
                    ForEach(all, id: \.name) { ic in
                        VStack(spacing: 4) {
                            Icon(ic, size: 24)
                            Text(ic.name).font(.shMono(.xs)).lineLimit(1).minimumScaleFactor(0.5)
                                .foregroundStyle(Color.sh.mutedForeground)
                        }
                    }
                }
            }
            .padding(16)
        }
        .foregroundStyle(Color.sh.foreground)
        .background(Color.sh.background)
        .task { if ProcessInfo.processInfo.arguments.contains("-HiGalleryFlip") { try? await Task.sleep(for: .seconds(1)); flip = true } }
    }
}
#endif
