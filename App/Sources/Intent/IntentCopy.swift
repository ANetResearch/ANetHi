import Foundation
import HiCore
import HiDesign
import HiIntent

/// 意图路由的文案与图标（意图规格 8.4、9）。文字全在 V4Home 表里（英文在前，zh-Hans 同表），这里只选 key。
enum IntentCopy {
    // MARK: 模式词（规格 9）

    static func label(_ mode: IntentMode, place: TaskPlace? = nil) -> String {
        switch mode {
        case .note: V4.home("mode.note")
        case .remind: V4.home("mode.remind")
        case .recall: V4.home("mode.recall")
        case .chat: V4.home("mode.chat")
        case .task: V4.home(place == .computer ? "mode.task.computer" : "mode.task.phone")
        case .reply: V4.home("mode.reply")
        case .app: V4.home("mode.app")
        }
    }

    static func label(_ c: ModeChoice) -> String { label(c.mode, place: c.place) }

    /// 菜单里每行的 lucide 图标（ICON-STD v1：16 pt，`mutedForeground`）。
    static func icon(_ mode: IntentMode, place: TaskPlace? = nil) -> LucideIcon {
        switch mode {
        case .note: .penLine
        case .remind: .bell
        case .recall: .memory
        case .chat: .hi
        case .task: place == .computer ? .laptop : .smartphone
        case .reply: .arrowLeft
        case .app: .sliders
        }
    }

    static func icon(_ c: ModeChoice) -> LucideIcon { icon(c.mode, place: c.place) }

    // MARK: 发送之后的一行（规格 8.4）

    static func time(_ d: Date) -> String {
        d.formatted(.dateTime.weekday(.abbreviated).month(.defaultDigits).day().hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(.hi))
    }

    /// Trace / Stage 上说「发生了什么」的一句话。失败没有这一句（失败有自己的提示）。
    static func line(for o: IntentOutcome) -> V4Sentence? {
        switch o.kind {
        case .kept: return .home("intent.out.kept")
        case .todo(.scheduled(let d)): return .home("intent.out.remind.at", .text(time(d)))
        case .todo(.notificationsOff(let d)): return .home("intent.out.remind.off", .text(time(d)))
        case .todo(.failed(let d)): return .home("intent.out.remind.fail", .text(time(d)))
        case .todo(.noTime): return .home("intent.out.todo")
        case .asking: return .home("intent.out.asking")
        case .answering: return .home("intent.out.chat")
        case .task(let r):
            switch r {
            case .phone: return .home("intent.out.task.phone")
            case .computer: return .home("intent.out.task.computer")
            case .queuedForPairing: return .home("intent.out.task.queued")
            case .unavailable: return nil
            }
        case .approval: return .home("intent.out.approval")
        case .answered: return .home("intent.out.answered")
        case .redirected: return .home("intent.out.redirected")
        case .followUp: return .home("intent.out.followup")
        case .amended: return .home("intent.out.amended")
        case .command(let c):
            if case .deleteLastKept = c { return .home("intent.out.deleted") }
            return .home("intent.out.done")
        case .notCommand: return .home("intent.out.notcommand")
        case .undone: return .home("intent.out.undone")
        case .nothingToUndo: return .home("intent.out.nothing")
        case .failed: return nil
        }
    }

    static func glyph(for o: IntentOutcome) -> TraceGlyph {
        switch o.kind {
        case .kept, .amended: .note
        case .todo: .remind
        case .asking: .ask
        case .answering, .followUp, .answered, .notCommand: .chat
        case .redirected: .taskRunning
        case .task(let r): r == .phone ? .taskRunning : .taskQueued
        case .approval: .approval
        case .command, .undone, .nothingToUndo: .command
        case .failed: .note
        }
    }

    /// 这一行作为 Trace 的样子（点按：有记下的那条就打开它）。
    static func trace(for o: IntentOutcome) -> TraceItem? {
        guard let sentence = line(for: o) else { return nil }
        return TraceItem(id: "intent:" + o.id.uuidString, entryID: o.noteID, glyph: glyph(for: o), text: sentence, at: o.at)
    }
}
