import AVKit
import HiCore
import HiDesign
import SwiftUI

/// 记忆详情：系统理解 + 原始内容 + Continue with this context。
struct MemoryDetailView: View {
    @Environment(AppModel.self) private var model
    let item: MemoryItem
    @State private var player: AVAudioPlayer?
    @State private var playing = false

    var body: some View {
        ShScreen(item.kind.label, trailing: { ShBadge(item.privacy.shortLabel, icon: .lock, variant: .outline).padding(.trailing, 12) }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).font(.sh(.xl2, .semibold)).foregroundStyle(Color.sh.foreground).tracking(-0.4)
                        Text("\(item.capturedAt.formatted(date: .abbreviated, time: .shortened)) · \(item.kind.label)")
                            .font(.sh(.xs)).foregroundStyle(Color.sh.mutedForeground)
                    }
                    if let u = item.userText, !u.isEmpty { block("你说的") { Text(u).textSelection(.enabled) } }
                    if let c = item.contentText, !c.isEmpty, c != item.title || item.userText != nil {
                        block(item.kind == .voice ? "转写" : "内容") { Text(c).textSelection(.enabled) }
                    }
                    if let u = item.url, let url = URL(string: u) {
                        block("链接") { Link(destination: url) { HStack(spacing: 6) { Icon(.link, size: 14); Text(u).lineLimit(2) }.underline() } }
                    }
                    if !item.assets.isEmpty {
                        block("原始文件") {
                            VStack(alignment: .leading, spacing: 12) { ForEach(item.assets, id: \.path) { asset($0) } }
                        }
                    }
                    ShCard(padding: 4) {
                        VStack(spacing: 0) {
                            ShSectionLabel("Continue with this context").padding(.horizontal, 12).padding(.top, 10)
                            ShRow(icon: .zap, title: "让 Agent 基于它做点什么", subtitle: "网络配对后可用", lines: 1).padding(.horizontal, 12).opacity(0.6)
                            ShSeparator().padding(.horizontal, 12)
                            ShRow(icon: .network, title: "查找相关记忆", subtitle: "网络配对后可用", lines: 1).padding(.horizontal, 12).opacity(0.6)
                        }
                    }
                    ShCard(padding: 4) {
                        VStack(spacing: 0) {
                            ShSectionLabel("数据权限").padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
                            kv("隐私等级", item.privacy.label)
                            ShSeparator().padding(.horizontal, 12)
                            kv("存放位置", "仅此手机")
                            ShSeparator().padding(.horizontal, 12)
                            kv("来源", item.entry.rawValue)
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private func block<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ShSectionLabel(title)
            content().font(.sh(.sm)).foregroundStyle(Color.sh.foreground).lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .shCard()
        }
    }

    private func kv(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground)
            Spacer()
            Text(v).font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground)
        }
        .padding(.horizontal, 12).frame(minHeight: 44)
    }

    @ViewBuilder
    private func asset(_ a: MemoryItem.Asset) -> some View {
        let url = model.vault.url(for: a)
        if a.mime.hasPrefix("image/"), let img = UIImage(contentsOfFile: url.path) {
            Image(uiImage: img).resizable().scaledToFit().clipShape(.rect(cornerRadius: ShRadius.md))
        } else if a.mime.hasPrefix("audio/") {
            Button {
                if player?.isPlaying == true { player?.stop(); playing = false } else {
                    player = try? AVAudioPlayer(contentsOf: url); player?.play(); playing = true
                }
            } label: {
                HStack(spacing: 8) {
                    MorphIcon(playing ? .pause : .play, size: 16)
                    Text("播放录音 · \(ByteCountFormatter.string(fromByteCount: a.bytes, countStyle: .file))")
                }
            }
            .buttonStyle(.sh(.outline, size: .sm))
        } else {
            // ShareLink 是系统控件（分享面板入口），内部只放 Lucide 图标。
            ShareLink(item: url) { HStack(spacing: 8) { Icon(.share, size: 14); Text((a.path as NSString).lastPathComponent) } }
                .buttonStyle(.sh(.outline, size: .sm))
        }
    }
}

extension PrivacyLevel {
    var label: String {
        switch self {
        case .local: "L0 · 仅本机"
        case .redacted: "L1 · 脱敏后可用"
        case .trusted: "L2 · 可信 Agent"
        case .shareable: "L3 · 可分享"
        }
    }
    var shortLabel: String { String(label.prefix(2)) }
}
