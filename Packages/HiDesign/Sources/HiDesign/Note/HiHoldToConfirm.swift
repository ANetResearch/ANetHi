import SwiftUI

/// 按住确认的纯逻辑（可单测，时间由调用方注入）：
/// 松手 <duration 取消；满 duration 触发**恰好一次**（按住期间 `tick` 或松手时补发，二者不重复）。
struct HiHoldModel: Equatable {
    var duration: Double
    private(set) var startedAt: Double?
    private(set) var fired = false

    init(duration: Double = HiNote.hold) { self.duration = duration }

    var isHolding: Bool { startedAt != nil }

    mutating func begin(at t: Double) {
        guard startedAt == nil else { return }
        startedAt = t
        fired = false
    }

    /// 0…1。
    func progress(at t: Double) -> Double {
        guard let s = startedAt else { return 0 }
        // 1e-9 容差：浮点减法 (5.6 - 5) / 0.6 可能得 0.99999…
        return min(1, max(0, (t - s) / duration + 1e-9))
    }

    /// 按住期间周期调用；首次满时长返回 true。
    mutating func tick(at t: Double) -> Bool {
        guard startedAt != nil, !fired, progress(at: t) >= 1 else { return false }
        fired = true
        return true
    }

    /// 松手。返回 true 表示此刻（补发）触发确认；已在 `tick` 触发过或未满则 false。
    mutating func release(at t: Double) -> Bool {
        let confirm = startedAt != nil && !fired && progress(at: t) >= 1
        if confirm { fired = true }
        startedAt = nil
        return confirm
    }

    mutating func cancel() { startedAt = nil }
}

/// 高风险批准按钮（§5.15）：按住 0.6s，按钮内环形填充，期间 `selection` 触感渐密，完成 `success`。
/// 不弹二次对话框，不做滑动批准。VoiceOver / Switch Control / Voice Control：改为两步确认
/// （第一次激活 → 标签变 `再点一次确认(5 秒内)`，第二次才执行）。
public struct HiHoldToConfirm: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let title: String
    let duration: Double
    let onConfirm: () -> Void

    @State private var model: HiHoldModel
    @State private var progress: Double = 0
    @State private var ticker: Task<Void, Never>?
    @State private var armed = false
    @State private var disarm: Task<Void, Never>?

    public init(_ title: String, duration: Double = HiNote.hold, onConfirm: @escaping () -> Void) {
        self.title = title; self.duration = duration; self.onConfirm = onConfirm
        _model = State(initialValue: HiHoldModel(duration: duration))
    }

    public var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.sh.primaryForeground.opacity(0.3), lineWidth: 2)
                Circle().trim(from: 0, to: progress)
                    .stroke(Color.sh.primaryForeground, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 16, height: 16)
            Text(armed ? hiL("Tap again to confirm (within 5 s)") : title)
                .hiType(.body).lineLimit(2).multilineTextAlignment(.leading)
        }
        .foregroundStyle(Color.sh.primaryForeground)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(minHeight: HiNote.minHit)
        .background {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: ShRadius.md).fill(Color.sh.primary)
                    Rectangle().fill(Color.sh.primaryForeground.opacity(0.18)).frame(width: g.size.width * progress)
                }
                .clipShape(RoundedRectangle(cornerRadius: ShRadius.md))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: ShRadius.md))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in begin() }
                .onEnded { _ in end() }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(armed ? hiL("Tap again to confirm (within 5 s)") : title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { activateAssistive() }
    }

    // MARK: 按住

    private func now() -> Double { ProcessInfo.processInfo.systemUptime }

    private func begin() {
        guard !model.isHolding else { return }
        model.begin(at: now())
        ticker?.cancel()
        ticker = Task { @MainActor in
            var lastTick = 0.0
            while !Task.isCancelled {
                let t = now()
                let p = model.progress(at: t)
                progress = p
                // 触感渐密：间隔 0.14s → 0.04s。
                let gap = 0.14 - 0.10 * p
                if t - lastTick >= gap { HiHaptics.selection(); lastTick = t }
                if model.tick(at: t) {
                    HiHaptics.success()
                    onConfirm()
                    break
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func end() {
        ticker?.cancel(); ticker = nil
        if model.release(at: now()) {
            HiHaptics.success()
            onConfirm()
        }
        withAnimation(reduce ? Motion.td.smoothOut(Motion.td.micro) : Motion.td.smoothOut(Motion.td.quick)) { progress = 0 }
    }

    // MARK: 辅助技术两步确认

    private func activateAssistive() {
        if armed {
            disarm?.cancel(); armed = false
            HiHaptics.success()
            onConfirm()
        } else {
            armed = true
            AccessibilityNotification.Announcement(hiL("Tap again to confirm (within 5 s)")).post()
            disarm?.cancel()
            disarm = Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { armed = false }
            }
        }
    }
}
