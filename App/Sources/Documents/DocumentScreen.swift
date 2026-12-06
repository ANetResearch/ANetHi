import HiCore
import HiDesign
import SwiftUI

/// The full-screen document viewer (doc ux-v4/34 section 3). One thin bar: Close, the title, Share, More (Print or save as PDF; for a
/// web page, Allow / Block remote content). The bar hides while reading down and comes back on the way up or at the top; it sits in
/// the safe area. Close: the X, a pull down past the top of the document, a drag down on the bar, or the VoiceOver escape gesture.
struct DocumentScreen: View {
    let ref: DocumentRef
    let vault: Vault?

    @State private var chromeHidden = false
    @State private var allowRemote: Bool
    @State private var markdown: RenderedMarkdown?
    @State private var failed = false
    @State private var handle = WebHandle()
    @State private var drag: CGFloat = 0
    @State private var safeTop: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    private let barHeight: CGFloat = 52

    init(ref: DocumentRef, vault: Vault?) {
        self.ref = ref
        self.vault = vault
        _allowRemote = State(initialValue: vault.map { DocumentStore.allowsRemoteContent(memoryID: ref.id, in: $0) } ?? false)
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        ZStack(alignment: .top) {
            Color.sh.background.ignoresSafeArea()
            content
            chrome
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { safeTop = $0 }
        .offset(y: drag)
        .accessibilityAction(.escape) { close() }
        .task(id: ref.id) {
            guard ref.format == .markdown, markdown == nil else { return }
            markdown = await RenderedMarkdown.make(ref.content)
        }
    }

    // MARK: content

    @ViewBuilder private var content: some View {
        if failed {
            ShEmpty(icon: .fileText, title: V4.docs("failed"), message: "")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch ref.format {
            case .markdown:
                if let markdown {
                    ScrollView {
                        MarkdownBlocksView(doc: markdown.doc, inline: markdown.inline, bleed: 20)
                            .environment(\.markdownMedia, MarkdownMediaContext(origin: ref.origin, filesRoot: vault?.filesDirectory))
                            .padding(.horizontal, 20)
                            .padding(.bottom, 48)
                            .frame(maxWidth: 680, alignment: .leading)
                            .frame(maxWidth: .infinity)
                    }
                    .contentMargins(.top, barHeight + 12, for: .scrollContent)
                    .contentMargins(.top, barHeight, for: .scrollIndicators)
                    .onScrollGeometryChange(for: CGFloat.self) { g in g.contentOffset.y + g.contentInsets.top } action: { old, new in scrolled(new, new - old) }
                    .onScrollPhaseChange { old, _, ctx in
                        if old == .interacting, ctx.geometry.contentOffset.y + ctx.geometry.contentInsets.top < -84 { close() }
                    }
                    .accessibilityIdentifier("doc.markdown")
                } else {
                    ShSpinner(size: 20).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel(V4.docs("loading"))
                }
            case .html:
                HTMLDocumentView(html: ref.content, allowRemote: allowRemote, topInset: barHeight, handle: handle,
                                 onScroll: { y, dy in scrolled(y, dy) }, onPullDown: { close() }, onFailure: { failed = true })
                    .ignoresSafeArea(edges: [.bottom, .horizontal])
            }
        }
    }

    // MARK: chrome

    private var chrome: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ShButton(icon: .x, variant: .ghost, size: .icon) { close() }
                    .accessibilityLabel(V4.docs("close"))
                    .accessibilityIdentifier("doc.close")
                Text(verbatim: ref.title)
                    .hiType(.callout, strong: true, script: .of(ref.title))
                    .foregroundStyle(Color.sh.foreground)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                ShButton(icon: .share, variant: .ghost, size: .icon) { DocumentActions.share(ref) }
                    .accessibilityLabel(V4.docs("share"))
                    .accessibilityIdentifier("doc.share")
                ShDropdownMenu(anchor: .trigger) {
                    Icon(.ellipsis, size: 20)
                        .foregroundStyle(Color.sh.foreground)
                        .frame(width: 36, height: 36)
                        .padding(4)
                        .contentShape(.rect)
                        .accessibilityLabel(V4.docs("more"))
                        .accessibilityIdentifier("doc.more")
                } content: {
                    ShDropdownMenuItem(icon: .fileText, title: V4.docs("print")) {
                        DocumentActions.print(ref, formatter: ref.format == .html ? handle.web?.viewPrintFormatter() : nil)
                    }
                    if ref.format == .html {
                        ShDropdownMenuItem(icon: allowRemote ? .lock : .lockOpen, title: V4.docs(allowRemote ? "remote.block" : "remote.allow")) { toggleRemote() }
                    }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: barHeight)
            ShSeparator()
        }
        .background(Color.sh.background.ignoresSafeArea(edges: .top))
        .offset(y: chromeHidden && !reduce ? -(barHeight + safeTop + 2) : 0)
        .opacity(chromeHidden ? 0 : 1)
        .allowsHitTesting(!chromeHidden)
        .animation(Motion.td.smoothOut(Motion.td.fast), value: chromeHidden)
        .gesture(DragGesture(minimumDistance: 8).onChanged { v in drag = max(0, v.translation.height) }.onEnded { v in
            if v.translation.height > 120 || v.predictedEndTranslation.height > 260 { close() }
            else { withAnimation(Motion.td.smoothOut(Motion.td.fast)) { drag = 0 } }
        })
    }

    // MARK: actions

    private func scrolled(_ y: CGFloat, _ dy: CGFloat) {
        guard !voiceOver else { return }
        if y < 24 { if chromeHidden { chromeHidden = false }; return }
        if dy > 4, !chromeHidden { chromeHidden = true } else if dy < -8, chromeHidden { chromeHidden = false }
    }

    private func toggleRemote() {
        allowRemote.toggle()
        if let vault { DocumentStore.setAllowsRemoteContent(allowRemote, memoryID: ref.id, in: vault) }
    }

    private func close() { DocumentViewer.shared.close() }
}
