import HiCore
import HiDesign
import SwiftUI

/// 本机 agent 的 run 卡（意图规格 11）：Stage 上一次只有这一件事。
/// 用户的原话 · 一行实时步骤（工具名已说成人话）· 结果（Keep / Copy；运行自己存了笔记时是 Open / Copy）· Stop。审批不在这张卡里：它是 `approval` 占用者，来了就占 Stage，批完回到这里。
struct RunStage: View {
    let session: NoteSession
    let run: StageRun
    let size: StageRole

    @Environment(\.accessibilityReduceMotion) private var reduce

    private var stage: StageState { session.stage }
    /// Read and folded (round 6, owner item 4): one row, title + Open.
    private var folded: Bool { run.phase == .done && stage.isFolded(run.id) }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 16) {
            if folded {
                FoldedResult(icon: run.noteID != nil ? .fileText : .smartphone, title: foldedTitle) { openResult() }
            } else {
                label
                phaseView
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .onChange(of: run.phase) { _, p in
            if p == .done { AccessibilityNotification.Announcement(V4.home("run.a11y.done")).post() }
        }
    }

    @ViewBuilder private var phaseView: some View {
            switch run.phase {
            case .working, .waiting: working
            case .paused: paused
            case .asking(let q): asking(q)
            case .done: finished
            case .failed(let reason): failed(reason)
            case .stopped: HiText(V4.home("run.stopped"), .title, ink: .muted).stageBlock()
            }
    }

    /// The folded row's title: the report's title when the run saved one, else the owner's own words for the task.
    private var foldedTitle: String {
        if let id = run.noteID, let m = (try? session.store.vault.get(id: id)) ?? nil, !m.title.isEmpty { return MarkdownPlain.line(m.title) }
        return run.task
    }

    /// Open: the report through its Peek (the one entry point for a note), else the run's own drawer.
    private func openResult() {
        HiHaptics.selection()
        if let note = run.noteID { session.openRunNote(note) } else { stage.open(.record(id: run.id)) }
    }

    // MARK: 小标签：在哪儿做

    /// Where the run executes right now (doc 17 s2), from `PlaceTracker`: on this phone, in the background (iOS-granted time), or saved until iOS allows.
    private var placeText: String {
        switch PlaceTracker.shared.place {
        case .localBackgroundContinued, .localWakeWindow: V4.home("run.place.background")
        case .suspendedCheckpointed: V4.home("run.place.suspended")
        default: V4.home("run.label")
        }
    }

    private var label: some View {
        HStack(spacing: 8) {
            Icon(.smartphone, size: 16).foregroundStyle(Color.sh.mutedForeground).accessibilityHidden(true)
            HiText(placeText, .caption)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 暂停（Pause / 系统卡片 Cancel 或到期）：停在检查点，Resume 继续

    @ViewBuilder private var paused: some View {
        HiText(run.task, .title, ink: .muted).stageBlock()
        HiText(run.step.map(V4.render) ?? V4.home("presence.step.paused"), .caption)
            .contentTransition(.opacity)
            .accessibilityIdentifier("run.paused.step")
        HStack(spacing: 12) {
            ShButton(V4.home("run.resume"), variant: .default, size: .sm) { session.resumeRun(run.id) }
                .accessibilityIdentifier("run.resume")
            ShButton(V4.home("run.stop"), variant: .outline, size: .sm) { session.stopRun(run.id) }
                .accessibilityIdentifier("run.stop")
        }
    }

    // MARK: 在跑

    @ViewBuilder private var working: some View {
        HiText(run.task, .title).stageBlock()
        VStack(alignment: .leading, spacing: 16) {
            if let s = run.step { StepLine(text: V4.render(s)) }
            // Pause stops at the next safe point and keeps everything done (doc 17 s4); Stop ends the task. Pause first: it is the reversible one.
            HStack(spacing: 12) {
                ShButton(V4.home("run.pause"), variant: .outline, size: .sm) { session.pauseRun(run.id) }
                    .accessibilityIdentifier("run.pause")
                ShButton(V4.home("run.stop"), variant: .ghost, size: .sm) { session.stopRun(run.id) }
                    .accessibilityIdentifier("run.stop")
            }
        }
    }

    // MARK: 在问

    @ViewBuilder private func asking(_ question: String) -> some View {
        HiText(run.task, .title, ink: .muted).stageBlock()
        // "Hi asks" (`caption`) over the question (`title`), the reply hint (`caption`) under it: stack gaps of the scale.
        HiTextStack(.caption, above: .title) {
            HiText(V4.home("run.asks"), .caption)
            HiTextStack(.title, above: .caption) {
                StageMarkdownText(markdown: question, role: .title)
                HiText(V4.home("run.reply.hint"), .caption)
            }
        }
        ShButton(V4.home("run.stop"), variant: .outline, size: .sm) { session.stopRun(run.id) }
    }

    // MARK: 完成

    @ViewBuilder private var finished: some View {
        HiText(run.task, .title, ink: .muted).stageBlock()
        if run.result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            HiText(V4.home("run.empty"), .title, ink: .muted).stageBlock()
        } else {
            // The result is model Markdown, often a list: rendered (lists, tables, media as a document; a short line at its Stage role), line
            // breaks kept, never raw markers (doc 36 "markdown").
            StageResultText(markdown: run.result, role: HiType(size))
        }
        HStack(spacing: 12) {
            Group {
                if run.noteLookupPending {
                    // Still finding out whether the run saved a note (milliseconds): neither Open nor Keep, so Keep cannot save a duplicate.
                    // An invisible stand-in holds the place, so Copy does not move when the real button fades in.
                    ShButton(V4.home("run.keep"), variant: .default, size: .sm) {}
                        .disabled(true).opacity(0).accessibilityHidden(true)
                } else if let note = run.noteID {
                    // The run saved its own note (a research report, round 5): Open reads it; there is nothing left to Keep.
                    ShButton(V4.home("run.open"), variant: .default, size: .sm) {
                        stage.foldSignal(.opened, id: run.id)      // read: folds when the Stage is back in view
                        session.openRunNote(note)
                    }
                        .accessibilityIdentifier("run.open")
                } else if run.kept {
                    ShButton(V4.home("run.kept"), variant: .ghost, size: .sm) {}.disabled(true)
                } else {
                    ShButton(V4.home("run.keep"), variant: .default, size: .sm) { session.keepRun(run.id) }
                }
            }
            .transition(reduce ? .opacity : .blurFade(blur: Motion.td.blur2, dy: 0))
            ShButton(V4.home("run.copy"), variant: .outline, size: .sm) { session.copyRun(run.id) }
            if stage.foldableID == run.id {
                Spacer(minLength: 0)
                FoldButton { withAnimation(reduce ? nil : Motion.td.layout) { stage.foldSignal(.fold, id: run.id) } }
            }
        }
        .motion(Motion.td.easeInOut(Motion.td.quick), value: run.noteLookupPending)
    }

    // MARK: 失败

    @ViewBuilder private func failed(_ reason: String?) -> some View {
        HiText(V4.home("run.failed"), .title).stageBlock()
        HiText(run.task, .title, ink: .muted).stageBlock()
        HiText(V4.home(RunStepNames.failureKey(reason)), .caption)
        ShButton(V4.home("retry"), variant: .outline, size: .sm) {
            session.localAgent.release(run.id)
            session.startTask(run.task, place: .phone)
        }
    }
}

/// 一行实时步骤：与任务行同为 `title`、muted（墨色说明它在经过），用 Shimmer 表示「正在做」；换一步用 Text swap（与思考中的那一行同一做法）。
private struct StepLine: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        HiText(text, .title, ink: .muted).stageBlock()
            .overlay { if !reduce { ShimmerSweep(text: text) } }
            .id(text)
            .transition(reduce ? .opacity : .blurFade(blur: Motion.td.blur2, dy: Motion.td.d8))
            .motion(Motion.td.easeInOut(Motion.td.quick), value: text)
            .accessibilityLabel(text)
    }
}
