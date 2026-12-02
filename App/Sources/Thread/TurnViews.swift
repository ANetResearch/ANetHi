import HiCore
import HiDesign
import SwiftUI

// 话轮视图：`YouTurn`（更小、更淡、缩进 40 pt）、`HiTurn`（大字；Ask / 审批 / 问候是它的变体）。
// 没有卡片、没有边框、没有标签栏：只有字号、墨色、间距与发丝线（容器白名单 §1.4）。

struct ThreadRow: View {
    @Environment(NoteSession.self) private var session
    @Environment(\.dynamicTypeSize) private var dts
    let item: ThreadItem

    var body: some View {
        Group {
            switch item.content {
            case .day(let d): DayRow(date: d)
            case .digest(let w, let open): DigestRow(digest: w, expanded: open)
            case .you(let y): YouTurn(item: item, you: y)
            case .hi(let h): HiTurn(item: item, hi: h)
            }
        }
        .padding(.horizontal, ConversationTokens.sideMargin(dts))
        .padding(.top, item.gapBefore)
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(item.id)
    }
}

// MARK: - 你

struct YouTurn: View {
    @Environment(NoteSession.self) private var session
    @Environment(\.threadActions) private var actions
    @Environment(\.dynamicTypeSize) private var dts
    let item: ThreadItem
    let you: YouBody

    private var role: ConversationRole { item.tier.sizeTier == .youOld ? .youOld : .you }
    private var old: Bool { item.tier.sizeTier == .youOld }
    private var state: ThreadState { session.thread }
    private var expanded: Bool { state.expandedText.contains(item.id) }

    private var previewLines: Int {
        if case .voice = you.media { return 4 }
        return you.lineCount > 3 && you.text.map({ $0.count >= 600 }) == true ? 3 : 6
    }
    private var needsMore: Bool {
        guard let t = you.text else { return false }
        return you.truncated || you.lineCount > previewLines + 2 || t.count > previewLines * 34
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ConversationTokens.captionGap) {
            if let t = you.text, !t.isEmpty {
                textBlock(expanded && you.truncated ? (session.fullText(item.entryID ?? item.id) ?? t) : t)
            }
            if let host = you.host {
                Text(verbatim: host).conversationText(.mono)
            }
            media
            ForEach(Array(you.caption.enumerated()), id: \.offset) { _, c in captionView(c) }
            if state.tapRevealID == item.id { TapRevealLine(item: item) }
        }
        .padding(.leading, ConversationTokens.youIndent)
        .landing(state.landing.contains(item.id), item.landing)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(ConversationMotion.animation(.fade, reduceMotion: ConversationMotion.forceReduceMotion)) { state.toggleTapReveal(item.id) } }
        .contextMenu { actions?.menu(for: item, text: you.text) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: V3.format("a11y.you", .thread, you.text ?? V3.thread("kept.text"))))
    }

    @ViewBuilder private func textBlock(_ t: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: t)
                .conversationText(role)
                .lineLimit(needsMore && !expanded ? previewLines : nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if needsMore {
                TextAction(V3.thread(expanded ? "collapse" : "more"), secondary: true, underlined: false) {
                    withAnimation(Motion.smoothOut(0.25)) { if expanded { state.expandedText.remove(item.id) } else { state.expandedText.insert(item.id) } }
                }
            }
        }
    }

    @ViewBuilder private var media: some View {
        switch you.media {
        case .none: EmptyView()
        case .thumb(let ref):
            ThreadThumb(ref: ref, width: old ? ConversationTokens.thumbOld : ConversationTokens.thumbMax, height: old ? 80 : 120)
                .onTapGesture { state.viewer = .init(id: ref.entryID, path: ref.path, title: "") }
                .padding(.top, 4)
        case .grid(let refs):
            ThumbGrid(count: refs.count) { i in
                ThreadThumb(ref: refs[i], width: 84, height: 84)
                    .onTapGesture { state.viewer = .init(id: refs[i].entryID, path: refs[i].path, title: "") }
            }
        case .frames(let refs):
            HStack(spacing: 12) {
                ForEach(refs) { r in
                    ThreadThumb(ref: r, width: 96, height: 72)
                        .onTapGesture { state.viewer = .init(id: r.entryID, path: r.path, title: "") }
                }
            }
        case .voice(let v):
            VoiceRow(item: item, info: v, drawIn: state.landing.contains(item.id))
        }
    }

    @ViewBuilder private func captionView(_ c: ThreadCaption) -> some View {
        let s = ThreadFormat.caption(c, now: session.now, calendar: session.calendar)
        if case .mono = c { Text(verbatim: s).conversationText(.mono) }
        else { Text(verbatim: s).conversationText(.caption).fixedSize(horizontal: false, vertical: true) }
    }
}

// MARK: - Hi

struct HiTurn: View {
    @Environment(NoteSession.self) private var session
    @Environment(\.threadActions) private var actions
    @Environment(\.threadModel) private var model
    @Environment(\.threadViewportHeight) private var viewportHeight
    let item: ThreadItem
    let hi: HiBody

    private var state: ThreadState { session.thread }
    private var isLatestTurn: Bool { model?.lastTurnID == item.id }

    private var role: ConversationRole {
        if hi.settled { return .hiOld }
        switch item.tier.sizeTier {
        case .hero:
            if case .ask = hi.kind { return .heroM }
            if case .approval(let a) = hi.kind, a.isHigh { return .heroM }
            return ConversationRole.forHero(HeroStep.of(ThreadFormat.hiText(hi), LanguageModel.shared.current))
        case .hiOld: return .hiOld
        default: return .hi
        }
    }
    private var inkLevel: CGFloat? { item.tier.fullInk ? ConversationTokens.Ink.full : (hi.settled ? ConversationTokens.Ink.hiOld : nil) }
    private var reveal: Bool { state.revealPending.contains(item.id) }
    private var isHero: Bool { item.tier.sizeTier == .hero }

    var body: some View {
        Group {
            switch hi.kind {
            case .greeting(let g): GreetingTurn(item: item, hi: hi, g: g)
            case .ask(let a) where hi.lines.isEmpty: AskTurn(item: item, hi: hi, ask: a, role: role, reveal: reveal)
            case .approval(let a): ApprovalTurn(item: item, a: a, role: role)
            default: lineTurn
            }
        }
        .frame(minHeight: isHero && isLatestTurn && item.substantive ? viewportHeight * ConversationTokens.heroMinHeightFraction : nil, alignment: .bottomLeading)
        .landing(state.landing.contains(item.id), item.landing)
        .onAppear { if item.unread, let id = item.entryID { session.markSeen(id) } }
    }

    // 一般的 Hi 句子（确认语、状态、错误）。
    @ViewBuilder private var lineTurn: some View {
        let text = ThreadFormat.hiText(hi)
        VStack(alignment: .leading, spacing: ConversationTokens.captionGap) {
            if !text.isEmpty {
                HiTurnText(text, role: role, ink: inkLevel, reveal: reveal, skip: state.revealSkip, onRevealDone: { state.revealPending.remove(item.id) })
                    .contentShape(Rectangle())
                    .onTapGesture { state.revealSkip += 1; if item.entryID != nil { withAnimation(ConversationMotion.animation(.fade, reduceMotion: ConversationMotion.forceReduceMotion)) { state.toggleTapReveal(item.id) } } }
                    .contextMenu { actions?.menu(for: item, text: text) }
            }
            ForEach(Array(hi.captions.enumerated()), id: \.offset) { _, c in
                Text(verbatim: ThreadFormat.caption(c, now: session.now, calendar: session.calendar))
                    .conversationText(.caption).fixedSize(horizontal: false, vertical: true)
            }
            if let t = hi.transcript { TranscriptBlock(id: item.id, text: t, labelKey: hi.transcriptKey) }
            ActionRow(actions: hi.actions) { actions?.perform($0) }
            if state.tapRevealID == item.id { TapRevealLine(item: item) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: V3.format("a11y.hi", .thread, text)))
    }
}

struct TranscriptBlock: View {
    @Environment(NoteSession.self) private var session
    let id: String
    let text: String
    let labelKey: String

    var body: some View {
        let open = session.thread.expandedTranscripts.contains(id)
        VStack(alignment: .leading, spacing: 8) {
            TextAction(V3.thread(labelKey), secondary: true, underlined: false) {
                withAnimation(Motion.smoothOut(0.25)) { if open { session.thread.expandedTranscripts.remove(id) } else { session.thread.expandedTranscripts.insert(id) } }
            }
            if open {
                Text(verbatim: text).conversationText(.hiOld).fixedSize(horizontal: false, vertical: true).transition(.opacity)
            }
        }
    }
}

// MARK: - 问候

struct GreetingTurn: View {
    @Environment(NoteSession.self) private var session
    @Environment(\.threadActions) private var actions
    @Environment(\.conversationReduceMotion) private var reduce
    let item: ThreadItem
    let hi: HiBody
    let g: GreetingBody
    @State private var stage = 0

    private var text: String { ThreadFormat.hiText(hi) }
    private var role: ConversationRole {
        g.isDisplay ? .display : ConversationRole.forHero(HeroStep.of(text, LanguageModel.shared.current))
    }
    private var isStaged: Bool { g.isFirstRun }

    var body: some View {
        VStack(alignment: .leading, spacing: ConversationTokens.captionGap) {
            HiTurnText(text, role: role, reveal: session.thread.revealPending.contains(item.id), skip: session.thread.revealSkip,
                       onRevealDone: { session.thread.revealPending.remove(item.id) })
                .padding(.bottom, g.isDisplay ? 4 : 0)
            ForEach(Array(hi.captions.enumerated()), id: \.offset) { _, c in
                Text(verbatim: ThreadFormat.caption(c, now: session.now, calendar: session.calendar)).conversationText(.caption)
                    .opacity(!isStaged || stage >= 1 ? 1 : 0)
            }
            ActionRow(actions: hi.actions) { actions?.perform($0) }
                .opacity(!isStaged || stage >= 2 ? 1 : 0)
        }
        .task {
            guard isStaged else { return }
            #if DEBUG
            if DebugScenes.launch.scene != nil { stage = 2; return }
            #endif
            if reduce { stage = 2; return }
            try? await Task.sleep(for: .milliseconds(1400))
            withAnimation(Motion.smoothOut(Motion.base)) { stage = 1 }
            try? await Task.sleep(for: .milliseconds(400))
            withAnimation(Motion.smoothOut(Motion.base)) { stage = 2 }
        }
        .onTapGesture { session.thread.revealSkip += 1 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: V3.format("a11y.hi", .thread, text)))
    }
}

// MARK: - Ask

struct AskTurn: View {
    @Environment(NoteSession.self) private var session
    @Environment(\.threadActions) private var actions
    let item: ThreadItem
    let hi: HiBody
    let ask: AskBody
    let role: ConversationRole
    let reveal: Bool

    private var state: ThreadState { session.thread }
    private var expanded: Bool { state.expandedText.contains(item.id) }
    private var longAnswer: Bool { ask.answer.count > 430 || ask.answer.split(separator: "\n").count > 10 }
    private var isCloud: Bool { !ask.model.isEmpty && ask.state == .done }

    var body: some View {
        VStack(alignment: .leading, spacing: ConversationTokens.captionGap) {
            if let from = ask.from, let to = ask.to {
                Text(verbatim: V3.format("ask.scope", .thread, ThreadFormat.shortDate(from), ThreadFormat.shortDate(to)))
                    .conversationText(.caption)
                    .contentShape(Rectangle())
                    .onTapGesture { actions?.perform(.openMemory) }
            }
            if ask.state == .searching {
                HStack(spacing: 10) {
                    PulseDotAdapter()
                    Text(verbatim: V3.thread("ask.searching")).conversationText(.hi)
                }
            } else {
                answer
            }
            if ask.state == .done || (ask.state == .streaming && !ask.answer.isEmpty) { privacy }
            if state.tapRevealID == item.id { TapRevealLine(item: item) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: V3.format("a11y.hi", .thread, ask.answer)))
    }

    @ViewBuilder private var answer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HiTurnText(ask.answer, role: role, ink: item.tier.fullInk ? 1 : nil, reveal: reveal || ask.state == .streaming, skip: state.revealSkip,
                       onRevealDone: { if !(session.thread.revealPending.contains(item.id) && ask.state != .done) { state.revealPending.remove(item.id) } },
                       onCite: { n in openCite(n) })
                .lineLimit(longAnswer && !expanded ? 10 : nil)
                .contentShape(Rectangle())
                .onTapGesture { state.revealSkip += 1; withAnimation(ConversationMotion.animation(.fade, reduceMotion: ConversationMotion.forceReduceMotion)) { state.toggleTapReveal(item.id) } }
                .contextMenu { actions?.menu(for: item, text: ask.answer) }
            if longAnswer {
                TextAction(V3.thread(expanded ? "collapse" : "more"), secondary: true, underlined: false) {
                    withAnimation(Motion.smoothOut(0.25)) { if expanded { state.expandedText.remove(item.id) } else { state.expandedText.insert(item.id) } }
                }
            }
        }
    }

    @ViewBuilder private var privacy: some View {
        let used = V3.format(ask.used == 1 ? "ask.priv.used.one" : "ask.priv.used", .thread, ask.used)
        let line: String = {
            guard isCloud else { return used + " " + V3.thread("ask.priv.local") }
            var t = used + " " + V3.thread("ask.priv.sent")
            if ask.redacted > 0 { t += " " + V3.format(ask.redacted == 1 ? "ask.priv.hidden.one" : "ask.priv.hidden", .thread, ask.redacted) }
            return t
        }()
        let hidden: String? = isCloud && ask.redacted > 0 ? V3.format("ask.hidden", .thread, V3.format("ask.hidden.n", .thread, ask.redacted)) : nil
        if !ask.cites.isEmpty {
            HStack(spacing: 0) {
                ForEach(Array(ask.cites.enumerated()), id: \.offset) { i, _ in
                    Button { openCite(i + 1) } label: {
                        Text(verbatim: "[\(i + 1)]").conversationText(.caption)
                            .frame(minWidth: ConversationTokens.minHit, minHeight: ConversationTokens.minHit, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, -8)
        }
        PrivacyLineView(line, hidden: hidden, startsOpen: DebugOpen.privacy)
        if ask.state == .done, ask.used > 0, item.tier.age == 0 || state.tapRevealID == item.id {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { sentWords }
                VStack(alignment: .leading, spacing: 0) { sentWords }
            }
            if let sent = session.sentVersion[ask.id] {
                Text(verbatim: sent).conversationText(.hiOld).fixedSize(horizontal: false, vertical: true).transition(.opacity)
            }
        }
    }

    @ViewBuilder private var sentWords: some View {
        if isCloud { captionLink(V3.thread("ask.sent")) { actions?.perform(.toggleSent(ask.id)) } }
        captionLink(V3.thread("ask.more")) { actions?.perform(.moreFromMemories(ask.id)) }
    }

    private func captionLink(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).conversationText(.caption, ink: ConversationTokens.Ink.secondaryAction).lineLimit(1)
                .frame(minHeight: ConversationTokens.minHit, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func openCite(_ n: Int) {
        guard n >= 1, n <= ask.cites.count else { return }
        let c = ask.cites[n - 1]
        let m = ((try? session.store.vault.get(id: c.id)) ?? nil)
        state.citation = .init(id: c.id, title: c.title, text: m.map { $0.userText ?? $0.contentText ?? $0.title } ?? "", deleted: c.deleted)
    }
}

enum DebugOpen {
    static var privacy: Bool {
        #if DEBUG
        DebugScenes.launch.scene == "ask-privacy-expanded"
        #else
        false
        #endif
    }
}

// MARK: - 审批

enum ApprovalPresenter {
    static func statement(_ a: ApprovalBody) -> String {
        var s = a.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        while let l = s.last, ".。!！".contains(l) { s.removeLast() }
        return V3.format("appr.low", .thread, a.agent, ThreadMapper.lowercaseFirst(s))
    }

    static func facts(_ a: ApprovalBody) -> [String] {
        guard a.isHigh else { return [] }
        var f: [String] = []
        if let d = a.detail, !d.isEmpty { f.append(V3.format("appr.what", .thread, d)) }
        if let r = a.reason, !r.isEmpty { f.append(V3.format("appr.why", .thread, r)) }
        f.append(V3.format("appr.undo", .thread, V3.thread("appr.undo.no")))
        return f
    }

    static func content(_ a: ApprovalBody, role: ConversationRole) -> ApprovalBlock.Content {
        ApprovalBlock.Content(statement: statement(a), isHigh: a.isHigh, emphasis: a.isHigh ? V3.thread("appr.irrev") : nil, facts: facts(a), role: role)
    }

    static func labels() -> ApprovalBlock.Labels {
        ApprovalBlock.Labels(allow: V3.thread("appr.allow"), deny: V3.thread("appr.deny"), hold: V3.thread("appr.hold"))
    }
}

struct ApprovalTurn: View {
    @Environment(NoteSession.self) private var session
    @Environment(\.threadActions) private var actions
    let item: ThreadItem
    let a: ApprovalBody
    let role: ConversationRole

    var body: some View {
        let busy = session.thread.busyApprovals.contains(a.id)
        let isHigh = a.isHigh
        let blockRole: ConversationRole = isHigh ? .heroM : (item.tier.sizeTier == .hero ? role : .hi)
        let labels = a.isHigh
            ? ApprovalBlock.Labels(allow: V3.thread("appr.allow"), deny: V3.thread("appr.deny.high"), hold: V3.thread("appr.hold"))
            : ApprovalPresenter.labels()
        ApprovalBlock(content: ApprovalPresenter.content(a, role: blockRole), labels: labels, busy: busy,
                      onAllow: { actions?.decide(a.id, allow: true, scope: .once) },
                      onDeny: { actions?.decide(a.id, allow: false, scope: .once) },
                      onAssistiveAllow: { session.thread.confirmAlert = a })
            .contentShape(Rectangle())
            .contextMenu { actions?.menu(for: item, text: ApprovalPresenter.statement(a)) }
            .accessibilityElement(children: .contain)
    }
}
