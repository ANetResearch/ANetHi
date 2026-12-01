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
                    if let u = item.userText, !u.isEmpty { block(String(localized: "What you said", comment: "Memory detail section label")) { Text(u).textSelection(.enabled) } }
                    if let c = item.contentText, !c.isEmpty, c != item.title || item.userText != nil {
                        block(item.kind == .voice ? String(localized: "Transcript", comment: "Memory detail section label for voice") : String(localized: "Content", comment: "Memory detail section label")) { Text(c).textSelection(.enabled) }
                    }
                    if let u = item.url, let url = URL(string: u) {
                        block(String(localized: "Link", comment: "Memory detail section label")) { Link(destination: url) { HStack(spacing: 6) { Icon(.link, size: 14); Text(u).lineLimit(2) }.underline() } }
                    }
                    if !item.assets.isEmpty {
                        block(String(localized: "Original files", comment: "Memory detail section label")) {
                            VStack(alignment: .leading, spacing: 12) { ForEach(item.assets, id: \.path) { asset($0) } }
                        }
                    }
                    ShCard(padding: 4) {
                        VStack(spacing: 0) {
                            ShSectionLabel(String(localized: "Continue with this context", comment: "Memory detail section label")).padding(.horizontal, 12).padding(.top, 10)
                            ShRow(icon: .zap, title: String(localized: "Have an Agent act on this", comment: "Memory detail action row"), subtitle: String(localized: "Available once your network is paired", comment: "Memory detail action row subtitle"), lines: 1).padding(.horizontal, 12).opacity(0.6)
                            ShSeparator().padding(.horizontal, 12)
                            ShRow(icon: .network, title: String(localized: "Find related memories", comment: "Memory detail action row"), subtitle: String(localized: "Available once your network is paired", comment: "Memory detail action row subtitle"), lines: 1).padding(.horizontal, 12).opacity(0.6)
                        }
                    }
                    ShCard(padding: 4) {
                        VStack(spacing: 0) {
                            ShSectionLabel(String(localized: "Data permissions", comment: "Memory detail card label")).padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
                            kv(String(localized: "Privacy level", comment: "Memory detail key"), item.privacy.label)
                            ShSeparator().padding(.horizontal, 12)
                            kv(String(localized: "Stored on", comment: "Memory detail key"), String(localized: "This phone only", comment: "Memory detail value"))
                            ShSeparator().padding(.horizontal, 12)
                            kv(String(localized: "Source", comment: "Memory detail key"), item.entry.label)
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
                    Text("Play recording · \(ByteCountFormatter.string(fromByteCount: a.bytes, countStyle: .file))")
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
        case .local: String(localized: "L0 · This device only", comment: "Privacy level; keep the L0 prefix")
        case .redacted: String(localized: "L1 · Usable after redaction", comment: "Privacy level; keep the L1 prefix")
        case .trusted: String(localized: "L2 · Trusted Agents", comment: "Privacy level; keep the L2 prefix")
        case .shareable: String(localized: "L3 · Shareable", comment: "Privacy level; keep the L3 prefix")
        }
    }
    var shortLabel: String { String(label.prefix(2)) }
}

extension MemoryItem.Entry {
    /// 展示用的来源名称（rawValue 仅用于存储）。
    var label: String {
        switch self {
        case .hiInput: String(localized: "Hi input", comment: "Memory source")
        case .shareExtension: String(localized: "Share sheet", comment: "Memory source")
        case .control: String(localized: "Control Center", comment: "Memory source")
        case .actionButton: String(localized: "Action Button", comment: "Memory source")
        case .shortcut: String(localized: "Shortcut", comment: "Memory source")
        case .screenshotAutomation: String(localized: "Screenshot automation", comment: "Memory source")
        case .photoLibrary: String(localized: "Photo library", comment: "Memory source")
        case .screenCapture: String(localized: "Screen capture", comment: "Memory source")
        case .camera: String(localized: "Camera", comment: "Memory source")
        case .agent: String(localized: "Agent", comment: "Memory source")
        }
    }
}
