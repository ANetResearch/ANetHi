import HiCore
import HiIntent
import HiDesign
import SwiftUI
import UIKit

/// Trace / Memory 行的 Peek 抽屉内容（规格 4.4；**WP2 拥有**；`init(session:entryID:)` 签名冻结）。
/// Trace 点按只有这一种行为：打开「恰好这一条」的完整内容（含引用与动作），页脚 `Show in Memory`。
/// WP3 的 Memory 行 / 搜索结果把它当 `ShDrawer` 的内容用。
struct EntryPeekDrawer: View {
    let session: NoteSession
    let entryID: String
    init(session: NoteSession, entryID: String) { self.session = session; self.entryID = entryID }
    @Environment(\.dynamicTypeSize) private var dts

    private var stage: StageState { session.stage }

    var body: some View {
        let _ = LanguageModel.shared.current
        let p = PeekModel.read(entryID, session: session)
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                ShBadge(p.kindLabel, icon: p.icon, variant: .outline)
                if let at = p.at { HiText(at.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(.hi)), .caption) }
                Spacer(minLength: 0)
            }
            body(for: p)
            ShSeparator()
            footer(p)
        }
        .padding(.horizontal, 16).padding(.bottom, 16)
        .previewCard(session: session)
    }

    // MARK: 按种类

    @ViewBuilder private func body(for p: PeekModel) -> some View {
        switch p.content {
        case .text(let t):
            HiText(t, StageMeasure.peekRole(t, size: dts)).stageBlock()
                .textSelection(.enabled)
        case .voice(let transcript, let duration, let url, let state):
            VStack(alignment: .leading, spacing: 12) {
                if let url { PeekVoiceRow(session: session, id: entryID, url: url, duration: duration) }
                switch state {
                case .transcribing: HiText(V4.home("transcribing"), .caption)
                case .failed: HiText(V4.home("transcribe.fail"), .caption)
                default: if let transcript { HiText(transcript, StageMeasure.peekRole(transcript, size: dts)).stageBlock().textSelection(.enabled) }
                }
            }
        case .media(let ocr, let image):
            VStack(alignment: .leading, spacing: 12) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity).clipShape(.rect(cornerRadius: ShRadius.md))
                }
                if let ocr, !ocr.isEmpty { HiText(ocr, .callout, ink: .muted).lineLimit(6).textSelection(.enabled) }
            }
        case .link(let title, let host, let summary):
            let role = StageMeasure.peekRole(title, size: dts)
            HiTextStack(role, above: .caption) {
                HiText(title, role).stageBlock()
                HiTextStack(.caption, above: .caption) {
                    HiText(host, .caption)
                    if let summary, !summary.isEmpty { HiText(MarkdownPlain.text(summary), .caption) }
                }
            }
        case .ask(let askID):
            if let snap = AskSnapshot.read(askID, session: session) {
                // The question (`caption`) over the answer or the notice set at a Stage role: caption's gap over a larger role.
                HiTextStack(.caption, above: .title) {
                    HiText(snap.question, .caption)
                    switch snap.occupant(session: session, stopped: false) {
                    case .answer(let a): AnswerStage(session: session, answer: a, size: StageMeasure.peekStageRole(a.text, size: dts))
                    case .notice(let n):
                        HiTextStack(.title, above: .caption) {
                            HiText(V4.render(n.title), .title, ink: .muted).stageBlock()
                            if let d = n.detail { HiText(V4.render(d), .caption) }
                        }
                    default: EmptyView()
                    }
                }
            }
        case .task(let state, let steps, let done):
            VStack(alignment: .leading, spacing: 12) {
                ShBadge(state, variant: .secondary)
                if !steps.isEmpty {
                    HiTickGauge(value: Double(done) / Double(max(steps.count, 1)), ticks: 10)
                    ShCollapsible(isOpen: .constant(true), chevron: false) {
                        HiText(V4.pages("task.steps"), .caption)
                    } content: {
                        ShItemGroup(spacing: 4) {
                            ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                                ShItem(size: .xs) {
                                    ShItemMedia(.icon(Self.stepIcon(s.state)))
                                    ShItemContent { ShItemTitle(s.title) }
                                }
                            }
                        }
                    }
                }
            }
        case .approval(let state):
            ShBadge(state, variant: .secondary)
        case .removed:
            ShEmpty(icon: .fileText, title: V4.home("cite.removed"), message: "").frame(maxWidth: .infinity)
        case .document(let d):
            // A note with a Markdown / HTML document (doc ux-v4/34): title, first lines, Open full screen, Markdown readable here.
            DocumentPeek(memoryID: d.memoryID, title: d.title, format: d.format, vault: session.store.vault)
        }
    }

    static func stepIcon(_ s: TaskStep.State) -> LucideIcon {
        switch s { case .pending: .circleDashed; case .running: .loaderCircle; case .waiting: .hourglass; case .done: .circleCheck; case .failed: .circleAlert }
    }

    // MARK: 页脚

    @ViewBuilder private func footer(_ p: PeekModel) -> some View {
        HStack(spacing: 8) {
            ShButton(V4.home("peek.show"), variant: .outline) {
                closePeek()
                session.navigate(.go(.memory))
            }
            Spacer(minLength: 0)
            switch p.content {
            case .ask(let id):
                ShButton(V4.home("peek.askAgain"), variant: .ghost) {
                    closePeek(goHome: true)
                    Task { @MainActor in
                        if session.menu.destination != .home { try? await Task.sleep(for: .milliseconds(500)) }
                        session.redoAsk(id)
                    }
                }
                if let q = AskSnapshot.read(id, session: session)?.question {
                    ShButton(V4.home("peek.keepNote"), variant: .ghost) {
                        closePeek()
                        Task { _ = await session.store.submitText(q); session.refreshToday() }
                    }
                }
            case .text(let t) where looksLikeQuestion(t):
                ShButton(V4.home("peek.askThis"), variant: .ghost) { closePeek(goHome: true); session.navigate(.ask(t)) }
            default: EmptyView()
            }
        }
    }

    /// Peek 可能由 HomeStage 或菜单抽屉托管：两处都关；Ask 类动作先回首页。
    private func closePeek(goHome: Bool = false) {
        stage.closeAllDrawers()
        session.menu.drawer = nil
        if goHome, session.menu.destination != .home { session.menu.openNow(.home) }
    }

    private func looksLikeQuestion(_ t: String) -> Bool {
        // 一句向 Hi 问的话（记忆里的 / 一般的问题）：用意图规则判别，与输入框的模式词同一个来源。
        let top = RulesDecider().decideSync(DecisionContext(text: t)).mode.top
        return top == .recall || top == .chat
    }
}

// MARK: - 数据

struct PeekModel {
    enum Content {
        case text(String)
        case voice(transcript: String?, duration: TimeInterval?, url: URL?, state: VoiceState)
        case media(ocr: String?, image: UIImage?)
        case link(title: String, host: String, summary: String?)
        case ask(String)
        case task(state: String, steps: [TaskStep], done: Int)
        case approval(state: String)
        case removed
        case document(NoteDocument)
    }
    var content: Content
    var kindLabel: String
    var icon: LucideIcon
    var at: Date?
    var title: String = ""

    @MainActor static func read(_ id: String, session: NoteSession) -> PeekModel {
        let vault = session.store.vault
        func image(_ path: String?) -> UIImage? { path.flatMap { UIImage(contentsOfFile: vault.filesDirectory.appendingPathComponent($0).path) } }
        func fileURL(_ path: String?) -> URL? { path.map { vault.filesDirectory.appendingPathComponent($0) } }
        // A note that carries a document shows the document, whatever row or slip opened it.
        if let m = (try? vault.get(id: id)) ?? nil, m.deletedAt == nil, let d = m.document {
            return PeekModel(content: .document(d), kindLabel: V4.docs("kind"), icon: .fileText, at: m.capturedAt, title: m.title)
        }
        if let e = session.entry(id) {
            switch e {
            case .line(let l):
                return PeekModel(content: .text(session.fullText(id) ?? l.text), kindLabel: V4.home("kind.note"), icon: .penLine, at: l.at)
            case .slip(let s):
                let full = session.fullText(id)
                switch s.payload {
                case .voice(let p):
                    return PeekModel(content: .voice(transcript: full ?? s.body, duration: p.duration, url: fileURL(p.assetPath), state: p.state), kindLabel: V4.home("kind.voice"), icon: .audioLines, at: s.at)
                case .media(let p):
                    let isPhoto = s.kind == .photo
                    return PeekModel(content: .media(ocr: full ?? s.body, image: image(p.assetPath)), kindLabel: V4.home(isPhoto ? "kind.photo" : "kind.screenshot"), icon: isPhoto ? .camera : .scanText, at: s.at)
                case .link(let p):
                    return PeekModel(content: .link(title: s.title ?? p.host, host: p.host, summary: full ?? s.body), kindLabel: V4.home("kind.link"), icon: .link, at: s.at)
                case .showAndTell(let p):
                    return PeekModel(content: .voice(transcript: full ?? s.body, duration: p.duration, url: nil, state: .ready), kindLabel: V4.home("kind.tell"), icon: .screenShare, at: s.at)
                case .ask: return PeekModel(content: .ask(id), kindLabel: V4.home("kind.ask"), icon: .quote, at: s.at)
                case .task(let p):
                    return PeekModel(content: .task(state: V4.pages("task." + (p.state == .running || p.state == .sent ? "running" : (p.state == .done ? "done" : (p.state == .failed ? "failed" : "queued")))),
                                                    steps: p.steps, done: p.steps.filter { $0.state == .done }.count), kindLabel: V4.home("kind.task"), icon: .circleDashed, at: s.at, title: s.title ?? "")
                case .approve(let p):
                    let st = session.stage.localDecisions[id].map { $0 ? ApprovalRecord.State.allowed : .denied } ?? p.state
                    let key = st == .allowed ? "trace.approved" : (st == .denied ? "trace.denied" : (st == .expired ? "trace.expired" : "trace.ready"))
                    return PeekModel(content: .approval(state: V4.home(key, s.title ?? "")), kindLabel: V4.home("kind.approval"), icon: .shieldCheck, at: s.at, title: s.title ?? "")
                case .result:
                    return PeekModel(content: .text(full ?? s.body ?? s.title ?? ""), kindLabel: V4.home("kind.result"), icon: .bot, at: s.at)
                case .file:
                    return PeekModel(content: .text(full ?? s.body ?? s.title ?? ""), kindLabel: V4.home("kind.file"), icon: .fileText, at: s.at)
                default: break
                }
            default: break
            }
        }
        if id.contains("ask_"), ((try? vault.ask(id: id)) ?? nil) != nil {
            return PeekModel(content: .ask(id), kindLabel: V4.home("kind.ask"), icon: .quote, at: nil)
        }
        if let m = (try? vault.get(id: id)) ?? nil {
            let text = [m.userText, m.contentText, m.title].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            return PeekModel(content: .text(text), kindLabel: CitationInfo.kindLabel(for: m.kind), icon: CitationInfo.icon(for: m.kind), at: m.capturedAt)
        }
        return PeekModel(content: .removed, kindLabel: V4.home("kind.note"), icon: .fileText, at: nil)
    }
}

/// 语音：`play <-> pause` + 20 刻度进度（Tick Gauge）+ 时长。
private struct PeekVoiceRow: View {
    let session: NoteSession
    let id: String
    let url: URL
    let duration: TimeInterval?
    var body: some View {
        let playing = session.player.playingID == id
        HStack(spacing: 12) {
            ShButton(variant: .outline, size: .iconSm, action: { session.player.toggle(id: id, url: url) }) { MorphIcon(playing ? .pause : .play, size: 16) }
                .accessibilityLabel(playing ? V4.home("a11y.pause") : V4.home("a11y.play"))
            HiTickGauge(value: playing ? session.player.progress : 0, ticks: 20)
            Text(verbatim: HomeFormat.clock(duration ?? 0)).hiType(.meta).foregroundStyle(Color.sh.mutedForeground).monospacedDigit()
        }
    }
}
