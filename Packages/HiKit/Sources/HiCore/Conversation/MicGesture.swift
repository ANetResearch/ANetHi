import Foundation

/// UX v3 §5.3：mic 手势状态机（纯值、时间由调用方注入，可单测）。Round 7 (docs/design/ux-v4/36-round7.md, voice): a tap says one
/// thing and Hi notices when you are done; a hold is yours to end.
///
/// | 输入 | 结果 |
/// |---|---|
/// | 轻点（按下后 < 0.28 s 抬起） | 开始录音（`locked`，mic 变 `square`）。说一件事：说完自动结束（`UtteranceEndpointer`：静音 + 实时转写是否稳定 + 意图模型对部分转写的判断），无需再点 |
/// | 轻点后点 `Keep listening` / `一直听` | 本次不再自动结束，和以前的锁定录音一样，点 `square` / `Done` 才停 |
/// | 自动结束（`.heard`） | 录音外观立即退场（mic 回到 `mic`，轻触感），显示「正在理解」；麦克风再开 1.2 s 只为听你是否接着说 |
/// | `heard` 内再开口（`.resumed`）或点 mic | 取消这次理解，同一段录音继续、文字接着长 |
/// | 按住 >= 0.28 s | 按住说话：到点开始录音；从不自动结束；松手 = 保存（给 5 s Undo）并理解 |
/// | 锁定后点 `square` / `Done` | 停止并保存 |
/// | `Discard`（仅锁定态） | 停止并丢弃音频，不产生条 |
/// | 来电 / 路由丢失 | 保存已录部分（引擎负责批注「Interrupted at …」） |
/// mic 上没有任何横向 / 纵向拖动语义。录音期间（含按下阶段与 `heard`）`disablesPager` 为 true。
public struct MicGesture: Equatable, Sendable {
    /// 按住判定阈值（秒）。
    public static let holdThreshold: TimeInterval = 0.28

    public enum State: Equatable, Sendable {
        case idle
        /// 手指按下、还没定是轻点还是按住。此时已进入「聆听」视觉（thread 变暗）并应预热识别器，但还没开录。
        case pressing(since: TimeInterval)
        /// 按住说话中（已在录，手指仍按着）。
        case holding
        /// 已锁定（轻点开始）。`armed` = 锁定后又有一次按下落在 mic / stop 上，抬起时才算「停止」。
        case locked(armed: Bool)
        /// Round 7: a tapped recording ended by itself (the owner seems done). The recording look is gone and Hi is understanding;
        /// the engine still runs for the resume window, so talking on (`.resumed`) or a tap on the mic continues the same recording.
        case heard
    }

    public enum Input: Equatable, Sendable {
        case touchDown(at: TimeInterval)
        case touchUp(at: TimeInterval)
        /// 系统取消了触摸（滚动抢走、来电弹层）。按住中视同松手（保存）；按下阶段视同没发生。
        case touchCancelled
        /// 定时器：按下后 `holdThreshold` 秒触发。
        case holdTimer(at: TimeInterval)
        case donePressed
        case discardPressed
        /// 引擎侧结束（来电、路由丢失、60 分钟分段上限之外的意外停止）。
        case interrupted
        /// 引擎启动失败（权限被拒 / 空间不足 / 启动失败）。
        case startFailed
        /// 引擎正常结束（外部调用了 stop，比如 Live Activity 的停止）。
        case externalStop
        /// The engine was started from outside the mic (Action Button / "Ask Hi", a Control, a deep link): Home adopts it as a
        /// locked recording, so Stop / Done / Discard work as usual. No effect: the engine is already running.
        case externalStart
        /// Round 7: the end of the utterance was detected (`UtteranceEndpointer` said `.heard`). Only a tapped (locked) recording.
        case heard
        /// Round 7: the owner spoke again inside the resume window: back to the tapped recording.
        case resumed
    }

    public enum Effect: Equatable, Sendable {
        /// 触摸一落下就发：预热识别器（`LiveSpeech.prepare`），先于 280 ms 判定。
        case warmUp
        /// 开始录音。`locked` = 轻点锁定。
        case startRecording(locked: Bool)
        /// 停止并保存。`offerUndo` = 按住松手（给 5 s Undo）。
        case stopAndSave(offerUndo: Bool)
        case discardRecording
        /// 取消预热（按下后没有变成录音）。
        case cancelWarmUp
        /// Round 7: a tap on the mic while `heard`: cancel the understanding and continue the same recording.
        case resumeListening
        case haptic(Haptic)
    }

    public enum Haptic: Equatable, Sendable { case soft, light, rigid, success, error }

    public private(set) var state: State = .idle
    public init() {}

    /// 页面是否必须禁用横向翻页（从 touch-down 到录音结束）。
    public var disablesPager: Bool { state != .idle }
    /// 聆听模式（touch-down 起）。`heard` 不算：录音外观已经退场。
    public var isListening: Bool { state != .idle && state != .heard }
    /// 引擎在录音（按住、锁定，或 `heard` 的续说窗口）。按下阶段不算。
    public var isRecording: Bool {
        switch state { case .holding, .locked, .heard: true; default: false }
    }
    /// Round 7: ended by itself and being understood, the engine still listening for more for a moment.
    public var isHeard: Bool { state == .heard }
    public var isLocked: Bool { if case .locked = state { true } else { false } }
    /// mic 是否显示为 `square`（停止）。
    public var showsStop: Bool { isLocked }
    /// 锁定态才出现 `Discard` / `Done`；按住中手指在 mic 上，不显示。
    public var showsDiscardDone: Bool { isLocked }

    /// 喂一个输入，返回要执行的副作用。非法输入（如 idle 时 `donePressed`）忽略并返回空。
    @discardableResult
    public mutating func handle(_ input: Input) -> [Effect] {
        switch (state, input) {
        // 按下
        case (.idle, .touchDown(let t)):
            state = .pressing(since: t)
            return [.warmUp]
        case (.locked, .touchDown):
            state = .locked(armed: true)
            return []
        // Round 7: a tap while heard = "I was not done": the same recording continues (the lift that follows is ignored).
        case (.heard, .touchDown):
            state = .locked(armed: false)
            return [.resumeListening, .haptic(.soft)]

        // 按下阶段
        case (.pressing(let since), .holdTimer(let t)):
            guard t - since >= Self.holdThreshold - 0.000_1 else { return [] }
            state = .holding
            return [.startRecording(locked: false), .haptic(.soft)]
        case (.pressing(let since), .touchUp(let t)):
            if t - since >= Self.holdThreshold {
                // 定时器没来得及触发就抬手：当作一次很短的按住（开录后立刻保存）。
                state = .idle
                return [.startRecording(locked: false), .stopAndSave(offerUndo: true)]
            }
            state = .locked(armed: false)
            return [.startRecording(locked: true), .haptic(.light)]
        case (.pressing, .touchCancelled):
            state = .idle
            return [.cancelWarmUp]

        // 按住说话
        case (.holding, .touchUp), (.holding, .touchCancelled):
            state = .idle
            return [.stopAndSave(offerUndo: true), .haptic(.success)]

        // 锁定
        case (.locked(let armed), .touchUp):
            guard armed else { return [] }
            state = .idle
            return [.stopAndSave(offerUndo: false), .haptic(.success)]
        case (.locked, .touchCancelled):
            state = .locked(armed: false)
            return []
        case (.locked, .donePressed):
            state = .idle
            return [.stopAndSave(offerUndo: false), .haptic(.success)]
        case (.locked, .discardPressed):
            state = .idle
            return [.discardRecording, .haptic(.light)]

        // Round 7: auto-end and talking on. The light haptic of "heard" is the engine side's (it also runs with no Home).
        case (.locked, .heard):
            state = .heard
            return []
        case (.heard, .resumed):
            state = .locked(armed: false)
            return []

        // 引擎侧
        case (.idle, .externalStart), (.pressing, .externalStart):
            state = .locked(armed: false)
            return []
        case (.pressing, .interrupted), (.pressing, .startFailed), (.pressing, .externalStop):
            state = .idle
            return input == .startFailed ? [.cancelWarmUp, .haptic(.error)] : [.cancelWarmUp]
        case (.holding, .interrupted), (.locked, .interrupted), (.heard, .interrupted):
            // 引擎已自行保存已录部分（含批注），这里只复位。
            state = .idle
            return []
        case (.holding, .startFailed), (.locked, .startFailed), (.heard, .startFailed):
            state = .idle
            return [.haptic(.error)]
        case (.holding, .externalStop), (.locked, .externalStop), (.heard, .externalStop):
            state = .idle
            return []

        default:
            return []
        }
    }
}
