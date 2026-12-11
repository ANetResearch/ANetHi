import HiCore
import HiDesign
import SwiftUI
import UIKit

// MARK: - 角标预览卡内容（规格 6.2）

/// `ShHoverCard` 里的内容：一个 `ShItem` + 底部 `Open`。卡片本身（288 宽、popover、border、shadow-md）由 `ShHoverCard` 画。
struct MarkerPreviewContent: View {
    let info: CitationInfo
    let onOpen: () -> Void

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 8) {
            ShItem(size: .xs) {
                ShItemMedia(.icon(info.icon))
                ShItemContent {
                    ShItemTitle(info.deleted ? V4.home("cite.removed") : info.title)
                    if !info.deleted, !info.excerpt.isEmpty { ShItemDescription(info.excerpt) }
                }
                ShItemActions { HiText(info.shortDate, .caption) }
            }
            .padding(.horizontal, -12).padding(.vertical, -8)
            if !info.deleted {
                HStack {
                    Spacer(minLength: 0)
                    ShButton(V4.home("cite.open"), icon: .externalLink, variant: .ghost, size: .sm, action: onOpen)
                }
            }
        }
    }
}

// MARK: - 来源行（规格 6.3）

/// 折叠态一行 + 展开后的来源列表。A5：3 个来源只多这一行（24 pt 视觉，44 命中）。
struct SourcesBlock: View {
    let session: NoteSession
    let snapshot: AskSnapshot
    let sources: AnswerSources
    let isLocal: Bool

    private var stage: StageState { session.stage }

    private var privacyAlert: Bool { snapshot.blocked > 0 }

    private var lineText: String {
        let n = sources.all.count
        if privacyAlert { return n == 1 ? V4.home("sources.private.one", snapshot.blocked) : V4.home("sources.private", n, snapshot.blocked) }
        return n == 1 ? V4.home("sources.one") : V4.home("sources", n)
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        ShCollapsible(isOpen: Bindable(stage).sourcesOpen) {
            HiText(lineText, .caption).lineLimit(1)
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                ShItemGroup(spacing: 8) {
                    ForEach(Array(sources.all.enumerated()), id: \.offset) { i, info in
                        row(info, index: i)
                    }
                }
                if !isLocal { privacyRow }
            }
            .padding(.bottom, 4)
        }
        .padding(.top, 8)
    }

    private func row(_ info: CitationInfo, index: Int) -> some View {
        let display = (sources.markup.sources.firstIndex(of: index)).map { $0 + 1 }
        return ShItem(variant: .outline, size: .sm, action: { stage.open(.source(askID: snapshot.id, index: index)) }) {
            if let img = info.thumbnail, !info.deleted { ShItemMedia(.thumbnail(Image(uiImage: img))) } else { ShItemMedia(.icon(info.icon)) }
            ShItemContent {
                HStack(spacing: 6) {
                    if let display { ShBadge("\(display)", variant: .outline, size: .marker) }
                    ShItemTitle(info.deleted ? V4.home("cite.removed") : info.title)
                }
                if !info.deleted, !info.excerpt.isEmpty { ShItemDescription(info.excerpt, lines: 1) }
            }
            ShItemActions { HiText(info.shortDate, .caption) }
        }
        .opacity(info.deleted ? 0.6 : 1)
    }

    /// 一个控件：ghost `sm` 按钮，文字 `mutedForeground`，计数角标在按钮里面（角标本身不是控件）。
    @ViewBuilder private var privacyRow: some View {
        HStack(spacing: 8) {
            ShButton(variant: .ghost, size: .sm, action: { stage.open(.sent(askID: snapshot.id)) }) {
                HStack(spacing: 8) {
                    Text(V4.home("sent.title")).foregroundStyle(Color.sh.mutedForeground)
                    if snapshot.redacted + snapshot.blocked > 0 {
                        ShBadge(V4.home("sent.badge", snapshot.redacted, snapshot.blocked), icon: privacyAlert ? .shieldAlert : .shieldCheck, variant: .secondary)
                    }
                }
            }
            .padding(.leading, -12)      // 幽灵按钮自带 12 pt 内边距：文字与上面的来源行共用左边
            .accessibilityLabel(V4.home("sent.title"))
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 来源抽屉（规格 6.4）

struct SourceDrawerContent: View {
    let session: NoteSession
    let askID: String
    let index: Int
    @State private var confirmForget = false
    @Environment(\.dynamicTypeSize) private var dts

    private var stage: StageState { session.stage }

    var body: some View {
        let _ = LanguageModel.shared.current
        if let snap = AskSnapshot.read(askID, session: session), index < snap.citations.count {
            let info = AnswerSources.make(snapshot: snap, text: snap.answer, session: session).all[index]
            content(info)
        } else {
            ShEmpty(icon: .fileText, title: V4.home("cite.removed"), message: "")
        }
    }

    @ViewBuilder private func content(_ info: CitationInfo) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                ShBadge(info.kindLabel, variant: .outline)
                HiText(info.longDate, .caption)
                if let app = info.sourceApp { HiText(app, .caption) }
                Spacer(minLength: 0)
            }
            if info.deleted {
                ShEmpty(icon: .fileText, title: V4.home("cite.removed"), message: "").frame(maxWidth: .infinity)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    Color.sh.border.frame(width: 2)
                    Text(Self.styled(info.fullText, matched: info.matched, size: dts))
                        .hiType(.body, script: .of(info.fullText))
                        .foregroundStyle(Color.sh.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let img = info.thumbnail {
                    Image(uiImage: img).resizable().scaledToFit()
                        .clipShape(.rect(cornerRadius: ShRadius.md))
                }
            }
            ShSeparator()
            if !info.deleted {
                HStack {
                    ShButton(V4.home("cite.original"), icon: .externalLink, variant: .outline) { stage.open(.peek(entryID: info.id)) }
                    Spacer(minLength: 0)
                    ShButton(V4.home("cite.forget"), icon: .trash, variant: .ghost) { confirmForget = true }
                }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 16)
        .shAlertDialog(isPresented: $confirmForget, title: V4.home("cite.forget.q"), description: V4.home("cite.forget.d"), cancel: V4.home("action.cancel"),
                       action: ShAlertAction(V4.home("action.forget"), role: .destructive) {
            session.delete(info.id)
            stage.closeDrawer()
            session.model.toaster.show(V4.home("toast.forgot"), action: (V4.home("toast.undo"), { [weak session] in session?.undoDelete(info.id) }))
        })
    }

    /// 命中的片段 `body` strong（500；不加高亮色：A6）。
    static func styled(_ text: String, matched: String?, size: DynamicTypeSize = .large) -> AttributedString {
        var a = AttributedString(text)
        if let m = matched, !m.isEmpty, let r = a.range(of: m, options: .caseInsensitive) { a[r].font = HiFont.font(.body, strong: true, size: min(size, HiType.body.cap), script: .of(text)) }
        return a
    }
}

// MARK: - What was sent（规格 6.5）

struct SentDrawerContent: View {
    let session: NoteSession
    let askID: String
    @State private var rows: [(field: String, placeholder: String, status: String)] = []
    @State private var counts: [(label: String, value: Int)] = []
    @State private var loaded = false

    var body: some View {
        let _ = LanguageModel.shared.current
        if let snap = AskSnapshot.read(askID, session: session) {
            let local = snap.state == .local || snap.model.isEmpty
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HiText(V4.home("sent.title"), .title, strong: true).accessibilityAddTraits(.isHeader)
                    HiText(local ? V4.home("sent.local") : V4.home("sent.sub", snap.citations.count), .caption)
                }
                if local {
                    ShEmpty(icon: .shieldCheck, title: V4.home("sent.local"), message: "").frame(maxWidth: .infinity)
                } else {
                    if counts.count >= 2 { HiRungBars(rows: counts.map { ($0.label, $0.value) }, unit: 1) }
                    ShTable(caption: V4.home("sent.caption", snap.redacted, snap.blocked, snap.at.formatted(.dateTime.hour().minute().locale(.hi))),
                            columns: [ShTableColumn(title: V4.home("sent.field")), ShTableColumn(title: V4.home("sent.as"), mono: true), ShTableColumn(title: V4.home("sent.status"))]) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, r in ShTableRow([r.field, r.placeholder, r.status]) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
            .task(id: askID) { await load(snap) }
        }
    }

    /// 对每个来源重做一次脱敏渲染（占位符映射表只在内存里，永不入库；这里只展示类别与占位符，**绝不显示原值**）。
    private func load(_ snap: AskSnapshot) async {
        guard !loaded else { return }
        loaded = true
        let detectors = session.model.privacy.detectors()
        let red = RedactionSession(detectors: detectors)
        var seen = Set<String>()
        var out: [(String, String, String)] = []
        var tally: [String: Int] = [:]
        for c in snap.citations where !c.deleted {
            guard let item = (try? session.store.vault.get(id: c.id)) ?? nil else { continue }
            let text = item.userText ?? item.contentText ?? item.title ?? ""
            guard let r = try? await red.redact(text) else { continue }
            for f in r.findings where seen.insert(f.placeholder).inserted {
                let label = Self.label(f.kind)
                out.append((label, f.placeholder, V4.home("sent.replaced")))
                tally[label, default: 0] += 1
            }
        }
        for _ in 0..<snap.blocked { out.append((V4.home("cat.blocked"), V4.home("sent.none"), V4.home("sent.blocked"))) }
        if snap.blocked > 0 { tally[V4.home("cat.blocked"), default: 0] += snap.blocked }
        rows = out
        counts = tally.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    static func label(_ k: PrivacyKind) -> String {
        switch k {
        case .name: V4.home("cat.name")
        case .phone: V4.home("cat.phone")
        case .email: V4.home("cat.email")
        case .idCard, .passport: V4.home("cat.id")
        case .bankCard, .account: V4.home("cat.account")
        case .address: V4.home("cat.address")
        case .money, .finText: V4.home("cat.amount")
        case .apiKey, .secret: V4.home("cat.key")
        case .ipv4: V4.home("cat.ip")
        }
    }
}
