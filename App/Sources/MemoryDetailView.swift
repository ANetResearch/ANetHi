import AVKit
import HiCore
import SwiftUI

/// 记忆详情：系统理解 + 原始内容 + Continue with this context。
struct MemoryDetailView: View {
    @Environment(AppModel.self) private var model
    let item: MemoryItem
    @State private var player: AVAudioPlayer?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).font(.title3.weight(.semibold))
                    Text("\(item.capturedAt.formatted(date: .abbreviated, time: .shortened)) · \(item.kind.label)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let u = item.userText, !u.isEmpty {
                Section("你说的") { Text(u).textSelection(.enabled) }
            }
            if let c = item.contentText, !c.isEmpty {
                Section(item.kind == .voice ? "转写" : "内容") { Text(c).textSelection(.enabled).font(.callout) }
            }
            if let u = item.url, let url = URL(string: u) {
                Section("链接") { Link(u, destination: url).lineLimit(2) }
            }
            if !item.assets.isEmpty {
                Section("原始文件") {
                    ForEach(item.assets, id: \.path) { a in asset(a) }
                }
            }
            Section("Continue with this context") {
                Label("让 Agent 基于它做点什么", systemImage: "bolt").foregroundStyle(.secondary)
                Label("查找相关记忆", systemImage: "point.3.connected.trianglepath.dotted").foregroundStyle(.secondary)
            }
            Section("数据权限") {
                LabeledContent("隐私等级", value: item.privacy.label)
                LabeledContent("存放位置", value: "仅此手机")
                LabeledContent("来源", value: item.entry.rawValue)
            }
        }
        .navigationTitle(item.kind.label)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func asset(_ a: MemoryItem.Asset) -> some View {
        let url = model.vault.url(for: a)
        if a.mime.hasPrefix("image/"), let img = UIImage(contentsOfFile: url.path) {
            Image(uiImage: img).resizable().scaledToFit().clipShape(.rect(cornerRadius: 10))
        } else if a.mime.hasPrefix("audio/") {
            Button {
                if player?.isPlaying == true { player?.stop() } else {
                    player = try? AVAudioPlayer(contentsOf: url); player?.play()
                }
            } label: { Label("播放录音 · \(ByteCountFormatter.string(fromByteCount: a.bytes, countStyle: .file))", systemImage: "play.circle") }
        } else {
            ShareLink(item: url) { Label((a.path as NSString).lastPathComponent, systemImage: "doc") }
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
}
