import HiCore
import HiDesign
import SwiftUI

/// Memory：统一时间线 + Ask your memory。
struct MemoryView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [MemoryItem]?
    @State private var asking: String?
    @State private var detail: MemoryItem?
    @FocusState private var searchFocus: Bool

    var body: some View {
        ShScreen(String(localized: "Memory", comment: "Memory tab title"), trailing: { ShCountBadge(model.items.count).padding(.trailing, 12) }) {
            VStack(spacing: 0) {
                searchField.padding(.horizontal, 16).padding(.vertical, 12)
                list
            }
        }
        .navigationDestination(item: $detail) { MemoryDetailView(item: $0) }
        .sheet(item: Binding(get: { asking.map { AskID(q: $0) } }, set: { asking = $0?.q })) { AskSheet(question: $0.q).shSheet() }
        .onAppear {
            #if DEBUG
            if model.debugOpenFirst { model.debugOpenFirst = false; detail = model.items.first }
            #endif
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Icon(.search, size: 16).foregroundStyle(Color.sh.mutedForeground)
            TextField("", text: $query, prompt: Text("Ask your memory…").foregroundStyle(Color.sh.mutedForeground))
                .focused($searchFocus)
                .submitLabel(.search)
                .onSubmit {
                    let q = query.trimmingCharacters(in: .whitespaces)
                    guard !q.isEmpty else { return }
                    if q.count > 6 || q.contains("?") || q.contains("？") { asking = q } else { results = (try? model.vault.search(q)) ?? [] }
                }
                .onChange(of: query) { _, q in
                    if q.isEmpty { results = nil } else { results = (try? model.vault.search(q)) ?? [] }
                }
            if !query.isEmpty {
                Button { query = "" } label: { Icon(.x, size: 14) }
                    .buttonStyle(.sh(.ghost, size: .iconSm)).accessibilityLabel(String(localized: "Clear", comment: "Accessibility label for the clear-search button"))
                    .transition(.opacity)
            }
        }
        .shField(focused: searchFocus)
        .motion(Motion.smoothOut(Motion.fast), value: query.isEmpty)
    }

    private var list: some View {
        List {
            if let results {
                Section { ForEach(results) { row($0) } } header: { ShSectionLabel(String(localized: "Search results · \(results.count)", comment: "Section header above search results; the number is the result count")) }
            } else {
                ForEach(grouped, id: \.0) { day, items in
                    Section { ForEach(items) { row($0) } } header: { ShSectionLabel(day) }
                }
            }
        }
        .shList()
        .overlay {
            if results == nil && model.items.isEmpty {
                ShEmpty(icon: .sparkles, title: String(localized: "No memories yet", comment: "Empty state title in Memory"), message: String(localized: "Say something to Hi, share a link, or take a screenshot. It will show up here.", comment: "Empty state message in Memory"))
            }
        }
        .motion(Motion.smoothOut(Motion.base), value: model.items.map(\.id))
        .refreshable { model.onActive() }
    }

    private func row(_ m: MemoryItem) -> some View {
        Button { detail = m } label: { MemoryRow(item: m) }
            .buttonStyle(RowPressStyle())
            .shListRow()
            .transition(.blurFade(blur: Motion.blurSm, dy: 8))
            .swipeActions { Button(String(localized: "Delete", comment: "Swipe action to delete a memory"), role: .destructive) { model.delete(m) } }
    }

    private var grouped: [(String, [MemoryItem])] {
        let cal = Calendar.current
        let dayStyle = Date.FormatStyle().month(.wide).day().weekday(.wide)
        var order: [String] = []
        var map: [String: [MemoryItem]] = [:]
        for m in model.items {
            let key = cal.isDateInToday(m.capturedAt) ? String(localized: "Today", comment: "Timeline day header")
                : cal.isDateInYesterday(m.capturedAt) ? String(localized: "Yesterday", comment: "Timeline day header")
                : m.capturedAt.formatted(dayStyle)
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(m)
        }
        return order.map { ($0, map[$0]!) }
    }
}

private struct AskID: Identifiable { let q: String; var id: String { q } }

struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.sh.accent : .clear, in: RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous))
            .motion(Motion.smoothOut(Motion.fast), value: configuration.isPressed)
    }
}

struct MemoryRow: View {
    let item: MemoryItem
    var body: some View {
        ShRow(icon: item.kind.glyph, title: item.title, subtitle: subtitle) {
            Icon(.chevronRight, size: 14).foregroundStyle(Color.sh.mutedForeground)
        }
    }
    private var subtitle: String {
        var parts = [item.capturedAt.formatted(.dateTime.hour().minute()), item.kind.label]
        if let h = item.url.flatMap({ URL(string: $0)?.host() }) { parts.append(h) }
        return parts.joined(separator: " · ")
    }
}

extension MemoryItem.Kind {
    var glyph: LucideIcon {
        switch self {
        case .text: .fileText
        case .voice: .audioLines
        case .screenshot: .scanText
        case .screenNarration: .screenShare
        case .photo: .camera
        case .link: .link
        case .file: .upload
        case .agentResult: .zap
        }
    }

    var label: String {
        switch self {
        case .text: String(localized: "Text", comment: "Memory kind")
        case .voice: String(localized: "Voice", comment: "Memory kind")
        case .screenshot: String(localized: "Screenshot", comment: "Memory kind")
        case .screenNarration: String(localized: "Show & Tell", comment: "Memory kind; product term, do not translate")
        case .photo: String(localized: "Photo", comment: "Memory kind")
        case .link: String(localized: "Web page", comment: "Memory kind for a saved link")
        case .file: String(localized: "File", comment: "Memory kind")
        case .agentResult: String(localized: "Agent result", comment: "Memory kind")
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
    @State private var detail: MemoryItem?

    var body: some View {
        NavigationStack {
            ShScreen(String(localized: "Ask Memory", comment: "Title of the question-answering sheet"), showsBack: false) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(question).font(.sh(.lg, .semibold)).foregroundStyle(Color.sh.foreground)
                        VStack(alignment: .leading, spacing: 8) {
                            ShSectionLabel(String(localized: "Answer", comment: "Section label above the generated answer"))
                            if answer.isEmpty && error == nil {
                                VStack(alignment: .leading, spacing: 8) {
                                    ShSkeleton(height: 14); ShSkeleton(height: 14); ShSkeleton(width: 180, height: 14)
                                }
                                .transition(.opacity)
                            }
                            if !answer.isEmpty { Text((try? AttributedString(markdown: answer, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(answer)).font(.sh(.sm)).lineSpacing(4).textSelection(.enabled).foregroundStyle(Color.sh.foreground) }
                            if let error { ShAlert(String(localized: "Search note", comment: "Alert title in Ask Memory"), message: error, icon: .circleAlert, destructive: false) }
                        }
                        if !citations.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ShSectionLabel(String(localized: "Sources", comment: "Section label above cited memories"))
                                ForEach(Array(citations.enumerated()), id: \.element.id) { i, m in
                                    Button { detail = m } label: {
                                        HStack(spacing: 8) {
                                            ShKbd("\(i + 1)")
                                            MemoryRow(item: m)
                                        }
                                    }
                                    .buttonStyle(RowPressStyle())
                                    .transition(.blurFade(dy: 8))
                                    if i < citations.count - 1 { ShSeparator() }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
                .motion(value: answer.isEmpty)
                .motion(Motion.smoothOut(Motion.medium), value: citations.count)
            }
            .navigationDestination(item: $detail) { MemoryDetailView(item: $0) }
        }
        .task { await run() }
    }

    private func run() async {
        guard let brain = model.brain else {
            citations = (try? model.vault.search(question)) ?? []
            error = String(localized: "The answer model isn’t set up, so only search results are shown.", comment: "Shown in Ask Memory when no model is configured")
            return
        }
        do {
            citations = try brain.retrieve(question, vault: model.vault, limit: 8)
            for try await partial in try await brain.ask(question, vault: model.vault) { answer = partial }
        } catch { self.error = "\(error)" }
    }
}
