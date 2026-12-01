import HiCore
import SwiftUI

/// Memory：统一时间线 + Ask your memory。
struct MemoryView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [MemoryItem]?
    @State private var asking: String?

    var body: some View {
        List {
            if let results {
                Section("搜索结果 · \(results.count)") {
                    ForEach(results) { row($0) }
                }
            } else {
                ForEach(grouped, id: \.0) { day, items in
                    Section(day) { ForEach(items) { row($0) } }
                }
                if model.items.isEmpty {
                    ContentUnavailableView("还没有记忆", systemImage: "sparkles",
                                           description: Text("在首页说一句、分享一个链接、或者截个屏，都会出现在这里。"))
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Memory")
        .searchable(text: $query, prompt: "Ask your memory…")
        .onSubmit(of: .search) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { return }
            if q.count > 6 || q.contains("?") || q.contains("？") { asking = q } else { results = (try? model.vault.search(q)) ?? [] }
        }
        .onChange(of: query) { _, q in
            if q.isEmpty { results = nil } else { results = (try? model.vault.search(q)) ?? [] }
        }
        .sheet(item: Binding(get: { asking.map { AskID(q: $0) } }, set: { asking = $0?.q })) { AskSheet(question: $0.q) }
        .refreshable { model.onActive() }
    }

    private func row(_ m: MemoryItem) -> some View {
        NavigationLink { MemoryDetailView(item: m) } label: { MemoryRow(item: m) }
            .swipeActions { Button("删除", role: .destructive) { model.delete(m) } }
    }

    private var grouped: [(String, [MemoryItem])] {
        let cal = Calendar.current
        let f = DateFormatter(); f.dateFormat = "M月d日 EEEE"; f.locale = Locale(identifier: "zh_CN")
        var order: [String] = []
        var map: [String: [MemoryItem]] = [:]
        for m in model.items {
            let key = cal.isDateInToday(m.capturedAt) ? "今天" : cal.isDateInYesterday(m.capturedAt) ? "昨天" : f.string(from: m.capturedAt)
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(m)
        }
        return order.map { ($0, map[$0]!) }
    }
}

private struct AskID: Identifiable { let q: String; var id: String { q } }

struct MemoryRow: View {
    let item: MemoryItem
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.kind.icon)
                .frame(width: 30, height: 30)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.body.weight(.medium)).lineLimit(2)
                HStack(spacing: 6) {
                    Text(item.capturedAt, format: .dateTime.hour().minute())
                    Text("·")
                    Text(item.kind.label)
                    if let h = item.url.flatMap({ URL(string: $0)?.host() }) { Text("· \(h)").lineLimit(1) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

extension MemoryItem.Kind {
    var icon: String {
        switch self {
        case .text: "text.alignleft"
        case .voice: "waveform"
        case .screenshot: "camera.viewfinder"
        case .screenNarration: "rectangle.dashed.badge.record"
        case .photo: "camera"
        case .link: "link"
        case .file: "doc"
        case .agentResult: "bolt.horizontal"
        }
    }

    var label: String {
        switch self {
        case .text: "文字"
        case .voice: "语音"
        case .screenshot: "截屏"
        case .screenNarration: "Show & Tell"
        case .photo: "照片"
        case .link: "网页"
        case .file: "文件"
        case .agentResult: "Agent 结果"
        }
    }
}

/// Ask Memory：检索 + 流式回答 + 原始引用。
struct AskSheet: View {
    @Environment(AppModel.self) private var model
    let question: String
    @State private var answer = ""
    @State private var citations: [MemoryItem] = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section { Text(question).font(.headline) }
                Section("回答") {
                    if answer.isEmpty && error == nil { ProgressView() }
                    if !answer.isEmpty { Text(answer).textSelection(.enabled) }
                    if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                }
                if !citations.isEmpty {
                    Section("引用") {
                        ForEach(Array(citations.enumerated()), id: \.element.id) { i, m in
                            NavigationLink { MemoryDetailView(item: m) } label: {
                                HStack { Text("[\(i + 1)]").font(.caption.monospaced()); MemoryRow(item: m) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Ask Memory")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task { await run() }
    }

    private func run() async {
        guard let brain = model.brain else {
            citations = (try? model.vault.search(question)) ?? []
            error = "回答模型未配置，只显示检索结果。"
            return
        }
        do {
            citations = try brain.retrieve(question, vault: model.vault, limit: 8)
            for try await partial in try await brain.ask(question, vault: model.vault) { answer = partial }
        } catch { self.error = "\(error)" }
    }
}
