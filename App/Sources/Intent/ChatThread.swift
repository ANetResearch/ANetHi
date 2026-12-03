import Foundation
import HiCore
import HiIntent
import HiLLM
import Observation

/// 对话回答的状态（意图规格 8.3 chat）：问题、回答、阶段。**不入库**：只是内存里最近几轮，供下一轮当上下文；用户点「Keep」才记下回答。
/// 来源是 `BrainBox.chat`（与 Ask 同一个模型客户端和脱敏，不检索记忆）；Stage 上的显示由 `StageDriver.syncChat` 读这里。
@MainActor @Observable
final class ChatThread {
    enum Phase: Equatable {
        case thinking
        case streaming
        case done
        case failed(AskFailure)
        /// 用户点了 stop：保留已出现的字。
        case stopped
    }

    struct Turn: Identifiable, Equatable {
        /// `chat_…`：`StageMapper.chatPrefix`。
        var id: String
        var question: String
        var answer = ""
        var phase: Phase = .thinking
        var redacted = 0
        /// 「Keep」之后的记忆 id。
        var keptID: String?
        var at: Date
    }

    private(set) var turns: [Turn] = []
    /// 最近一轮（Stage 上显示的那个）。
    var current: Turn? { turns.last }
    /// 只保留这么多轮在内存里。
    static let keepTurns = 12
    /// 超过这个年龄的轮次不再当上下文。
    static let contextAge: TimeInterval = 2 * 3600

    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let box: BrainBox
    @ObservationIgnored private let clock: () -> Date

    init(box: BrainBox, clock: @escaping () -> Date = { Date() }) {
        self.box = box
        self.clock = clock
    }

    func turn(_ id: String) -> Turn? { turns.first { $0.id == id } }

    /// 开始一轮。返回 chat id。最近几轮（已完成、年龄内）作为上下文。
    @discardableResult
    func start(_ question: String, context: String?) -> String {
        let now = clock()
        let history = turns.filter { $0.phase == .done && !$0.answer.isEmpty && now.timeIntervalSince($0.at) < Self.contextAge }
            .map { HiBrain.ChatTurn(user: $0.question, assistant: $0.answer) }
        let id = StageMapper.chatPrefix + String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(12))
        turns.append(Turn(id: id, question: question, at: now))
        if turns.count > Self.keepTurns { turns.removeFirst(turns.count - Self.keepTurns) }
        run(id, history: history, question: question, context: context)
        return id
    }

    private func run(_ id: String, history: [HiBrain.ChatTurn], question: String, context: String?) {
        guard let stream = box.chat(turns: history, message: question, context: context) else {
            update(id) { $0.phase = .failed(.noModel) }
            return
        }
        tasks[id] = Task { [weak self] in
            for await ev in stream {
                guard let self, !Task.isCancelled else { return }
                self.apply(ev, to: id)
            }
            guard let self else { return }
            self.update(id) { t in
                switch t.phase {
                case .thinking, .streaming: t.phase = t.answer.isEmpty ? .failed(.other) : .done
                default: break
                }
            }
            self.tasks[id] = nil
        }
    }

    private func apply(_ ev: AskEvent, to id: String) {
        update(id) { t in
            switch ev {
            case .text(let c):
                guard t.phase != .stopped else { return }
                t.answer += c; t.phase = .streaming
            case .privacy(_, let r, _, _): t.redacted = r
            case .failed(let f):
                if t.answer.isEmpty { t.phase = .failed(f) } else { t.phase = .done }
            case .citations: break
            }
        }
    }

    private func update(_ id: String, _ f: (inout Turn) -> Void) {
        guard let i = turns.firstIndex(where: { $0.id == id }) else { return }
        var t = turns[i]
        f(&t)
        if t != turns[i] { turns[i] = t }
    }

    /// 停止显示后续的字（用户点了 stop）。已有的回答保留。
    func stop(_ id: String) {
        tasks[id]?.cancel(); tasks[id] = nil
        update(id) { t in if t.phase == .thinking || t.phase == .streaming { t.phase = .stopped } }
    }

    /// 撤销：取消流并把这一轮丢掉（`Change` 用）。
    func cancel(_ id: String) {
        tasks[id]?.cancel(); tasks[id] = nil
        turns.removeAll { $0.id == id }
    }

    /// 失败后重试最近一轮（同一个问题）。
    func retryLast() {
        guard let t = current else { return }
        if case .failed = t.phase {} else { return }
        let q = t.question
        cancel(t.id)
        start(q, context: nil)
    }

    func markKept(_ id: String, memoryID: String) { update(id) { $0.keptID = memoryID } }
}
