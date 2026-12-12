import HiCore
import HiDesign
import SwiftUI
import UIKit

// Home history (round 6, owner item 5) and folded results (item 4): the rows above the present, the sticky day chips, the folded
// result row, and the drawer for rows the stream has no entry for. Light, on paper: no bubbles. The owner's words are small and grey,
// Hi's are normal text; a row is one tap target that opens the thing (the Peek).

/// The days of history as `LazyVStack` sections (pinned headers = the sticky date chips). Oldest first.
struct HistorySections: View {
    let session: NoteSession
    let history: HomeHistory

    var body: some View {
        let _ = LanguageModel.shared.current
        ForEach(history.days) { day in
            Section {
                ForEach(day.items) { item in
                    HistoryRow(session: session, item: item)
                }
            } header: {
                HistoryDayChip(date: day.date, now: session.now, calendar: session.calendar)
                    .accessibilityIdentifier("history.day." + day.id)
            }
        }
    }
}

/// The sticky date chip: Today / Yesterday / Mon 30 Nov (with the year when it is not this year).
struct HistoryDayChip: View {
    let date: Date
    let now: Date
    let calendar: Calendar

    static func label(_ date: Date, now: Date, calendar: Calendar) -> String {
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: date)
        if day == today { return V4.home("history.today") }
        if let y = calendar.date(byAdding: .day, value: -1, to: today), day == y { return V4.home("history.yesterday") }
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: today)
        return sameYear ? day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(.hi))
                        : day.formatted(.dateTime.day().month(.abbreviated).year().locale(.hi))
    }

    var body: some View {
        // Pinned, the chip sits on a band of paper: rows pass under it instead of showing through beside it.
        ShBadge(Self.label(date, now: now, calendar: calendar), variant: .secondary)
            .padding(.leading, HomeMetrics.contentInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.sh.background)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One row of history. The owner's words (`callout`, muted), Hi's (`body`, foreground), a `caption` line for things without words.
struct HistoryRow: View {
    let session: NoteSession
    let item: HistoryItem

    var body: some View {
        ShButton(variant: .ghost, size: .sm, action: open) {
            // The owner's words (`callout`) over Hi's (`body`), the meta line (`caption`) under the last of them: stack gaps of the scale.
            HiTextStack(item.hi == nil ? .callout : .body, above: .caption) {
                if item.said != nil || item.hi != nil {
                    HiTextStack(.callout, above: .body) {
                        if let said = item.said {
                            Text(said).hiType(.callout, script: .of(said)).foregroundStyle(Color.sh.mutedForeground)
                                .lineLimit(3).multilineTextAlignment(.leading)
                        }
                        if let hi = item.hi {      // Hi's words are model Markdown: inline density (doc 36 "markdown")
                            MarkdownLineText(hi, style: MarkdownStyle.inline(.body), lineLimit: item.kind == .document ? 2 : 4)
                        }
                    }
                }
                if let meta { metaLine(meta) }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, HomeMetrics.contentInset - 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(a11y)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("history.row." + item.id)
    }

    private func metaLine(_ m: (LucideIcon?, String)) -> some View {
        HStack(spacing: 6) {
            if let icon = m.0 { Icon(icon, size: 12).foregroundStyle(Color.sh.mutedForeground).accessibilityHidden(true) }
            Text(m.1).hiType(.caption, script: .of(m.1)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
        }
    }

    /// A short line under (or instead of) the words: what kind of thing it is, or how it ended.
    private var meta: (LucideIcon?, String)? {
        if let tag = item.tag { return (.bell, tag) }
        switch item.kind {
        case .voice: return item.said == nil ? (.audioLines, V4.home("history.kind.voice")) : nil
        case .photo: return (.camera, item.label ?? V4.home("history.kind.photo"))
        case .screenshot: return (.scanText, item.label ?? V4.home("history.kind.screenshot"))
        case .link: return (.link, item.label ?? V4.home("history.kind.link"))
        case .file: return (.fileText, item.label ?? V4.home("history.kind.file"))
        case .tell: return (.monitorPlay, item.label ?? V4.home("history.kind.tell"))
        case .document: return (.fileText, V4.home("history.kind.document"))
        case .ask: return item.outcome == .failed || (item.hi == nil && item.outcome == .done) ? (nil, V4.home("history.ask.none")) : nil
        case .task:
            switch item.outcome {
            case .done: return (.circleCheck, V4.home("history.task.done"))
            case .failed, .stopped: return (.circleAlert, V4.home("history.task.failed"))
            default: return (nil, V4.home("history.task.working"))
            }
        case .run:
            switch item.outcome {
            case .failed: return (.circleAlert, V4.home("history.run.failed"))
            case .stopped: return (nil, V4.home("history.run.stopped"))
            case .working: return (.smartphone, V4.home("history.run.working"))
            default: return item.noteID != nil ? (.fileText, V4.home("history.run.report")) : nil
            }
        case .chat: return item.outcome == .failed ? (nil, V4.home("history.ask.none")) : nil
        case .note, .result: return nil
        }
    }

    private var a11y: String {
        var parts: [String] = []
        if let s = item.said { parts.append(V4.home("history.a11y.said", s)) }
        if let h = item.hi { parts.append(V4.home("history.a11y.hi", MarkdownPlain.line(h))) }
        if let m = meta { parts.append(m.1) }
        return parts.joined(separator: ". ")
    }

    private func open() {
        HiHaptics.selection()
        HistoryOpen.open(item, session: session)
    }
}

/// Opening a history row or a folded result: what the stream knows opens in its Peek (a document note too: the Peek is the one entry
/// point, the docs stream decides how a report renders there); a run or a chat turn opens its own drawer.
@MainActor enum HistoryOpen {
    static func open(_ item: HistoryItem, session: NoteSession) {
        switch item.kind {
        case .run, .chat: session.stage.open(.record(id: item.id))
        default:
            if let id = item.entryID { session.stage.open(.peek(entryID: id)) } else { session.stage.open(.record(id: item.id)) }
        }
    }
}

// MARK: - Folded result (item 4)

/// A finished result after it has been read: one line, its title and Open. It lives in the history once it leaves the Stage.
struct FoldedResult: View {
    let icon: LucideIcon
    let title: String
    let open: () -> Void

    var body: some View {
        let _ = LanguageModel.shared.current
        HStack(spacing: 12) {
            Icon(icon, size: 16).foregroundStyle(Color.sh.mutedForeground).accessibilityHidden(true)
            Text(title).hiType(.body, script: .of(title)).foregroundStyle(Color.sh.foreground).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            ShButton(V4.home("run.open"), variant: .outline, size: .sm, action: open)
                .accessibilityIdentifier("result.open")
                .accessibilityLabel(V4.home("fold.open.a11y", title))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("result.folded")
    }
}

/// The control that folds a large result now. The swipe down on the Stage does the same (`StageZone`).
struct FoldButton: View {
    let action: () -> Void
    var body: some View {
        let _ = LanguageModel.shared.current
        ShButton(V4.home("fold"), icon: .chevronDown, variant: .ghost, size: .sm) { HiHaptics.selection(); action() }
        .accessibilityIdentifier("result.fold")
        .accessibilityHint(V4.home("fold.hint"))
    }
}

// MARK: - Record drawer (a run or a chat turn)

/// What a run or a chat turn said, in full where it is still in memory (this launch), else as the history row has it.
struct RecordPeek: View {
    let session: NoteSession
    let id: String
    let history: HomeHistory

    private struct Model { var said: String?; var hi: String?; var at: Date?; var noteID: String?; var isRun: Bool; var outcome: HistoryItem.Outcome }

    private var model: Model? {
        if let r = session.localAgent.run(id) {
            let o: HistoryItem.Outcome = switch r.phase { case .done: .done; case .failed: .failed; case .stopped: .stopped; default: .working }
            return Model(said: r.text, hi: r.result.isEmpty ? nil : r.result, at: r.startedAt, noteID: r.noteID, isRun: true, outcome: o)
        }
        if let t = session.chat.turn(id) {
            return Model(said: t.question, hi: t.answer.isEmpty ? nil : t.answer, at: t.at, noteID: nil, isRun: false, outcome: .done)
        }
        if let i = history.item(id) {
            return Model(said: i.said, hi: i.hi, at: i.at, noteID: i.noteID, isRun: i.kind == .run, outcome: i.outcome)
        }
        return nil
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 16) {
            if let m = model {
                HStack(spacing: 8) {
                    ShBadge(V4.home(m.isRun ? "run.label" : "history.kind.chat"), icon: m.isRun ? .smartphone : .quote, variant: .outline)
                    if let at = m.at { HiText(at.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(.hi)), .caption) }
                    Spacer(minLength: 0)
                }
                if let s = m.said { HiText(s, .caption).textSelection(.enabled) }
                if let h = m.hi {
                    MarkdownTextBlocks(text: h)      // a run's result or a chat answer: rendered, not raw (doc 36 "markdown")
                        .environment(\.markdownMedia, MarkdownMediaContext(origin: .agent, filesRoot: session.store.vault.filesDirectory))
                } else if m.outcome == .failed {
                    HiText(V4.home("history.run.failed"), .caption)
                }
                ShSeparator()
                HStack(spacing: 8) {
                    if let note = m.noteID {
                        ShButton(V4.home("run.open"), variant: .default, size: .sm) { session.stage.open(.peek(entryID: note)) }
                            .accessibilityIdentifier("record.open")
                    }
                    if let h = m.hi {
                        ShButton(V4.home("run.copy"), variant: .outline, size: .sm) {
                            UIPasteboard.general.string = MarkdownPlain.text(h)
                            HiHaptics.light()
                            session.model.toaster.show(V4.home("toast.copied"))
                        }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                ShEmpty(icon: .fileText, title: V4.home("cite.removed"), message: "").frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 16)
    }
}
