import Foundation
import HiCore
import Observation
import UIKit

/// 引导状态机（design ux-v2 §5.18）。引导是便笺上的几条 SETUP 条（`stream_marks(kind: setup)`），不是弹窗：
///   welcome（Hi 的两行批注）→ step1 试一句 → step2 云端提问 → step3 更快的入口。
/// 目标：首启 0 个系统弹窗；首条真实记忆 ≤60 秒（step1 只让用户写/说一句，打字不需要任何权限）；
/// step3 在第 3 条记忆后或 3 天后才出现，3 次打开 App 都没理它就不再出现。
/// 条状态：`now`（待办）/ `done`（完成，折叠留档）。跳过 = 删除该条并记住不再创建。
@MainActor
final class SetupGuide {
    static let shared = SetupGuide()
    weak var model: AppModel?

    enum Step: String, CaseIterable { case welcome, step1, step2, step3
        var number: Int { switch self { case .step1: 1; case .step2: 2; case .step3: 3; case .welcome: 0 } }
    }

    private let d = UserDefaults.standard
    private var observing = false
    /// step3 出现的最少记忆数 / 天数。
    static let step3Memories = 3
    static let step3Days = 3
    static let ignoresBeforeRetire = 3

    // MARK: 启动

    /// App 启动后调用一次（OnboardingSlips.register 里异步触发）。只在**全新安装且库为空**时开始引导；老用户不打扰。
    func start() {
        guard let model else { return }
        if !d.bool(forKey: "setup.started") {
            d.set(true, forKey: "setup.started")
            let fresh = ((try? model.vault.count()) ?? 0) == 0 && ((try? model.vault.marks(.setup)) ?? []).isEmpty
            guard fresh else { d.set(true, forKey: "setup.retired"); return }
            let now = Date()
            create(.welcome, state: "done", at: now)
            create(.step1, state: "now", at: now.addingTimeInterval(1))
        }
        guard !d.bool(forKey: "setup.retired") else { return }
        observe()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didBecomeActive() }
        }
        evaluate()
    }

    private func observe() {
        guard let model, !observing else { return }
        observing = true
        track(model)
    }

    private func track(_ model: AppModel) {
        withObservationTracking {
            _ = model.noteStore.entries.count
        } onChange: { [weak self, weak model] in
            Task { @MainActor in
                guard let self, let model else { return }
                self.evaluate()
                self.track(model)
            }
        }
    }

    // MARK: 推进

    func evaluate() {
        guard let model, !d.bool(forKey: "setup.retired") else { return }
        let count = (try? model.vault.count()) ?? 0
        let marks = Dictionary(uniqueKeysWithValues: ((try? model.vault.marks(.setup)) ?? []).map { ($0.key, $0) })

        // step1：写下/说出第一条真实记忆 → 完成，Hi 批注「已存」。
        if let m1 = marks[Step.step1.rawValue], m1.state == "now", count >= 1 { setState(.step1, "done") }

        // step2：step1 完成或被跳过后出现一次。
        if step1Resolved(marks), !created(.step2) { create(.step2, state: "now", at: Date()) }

        // step3：第 3 条记忆后或使用 3 天后（且 step2 已出现）。
        if created(.step2), !created(.step3), !d.bool(forKey: "setup.skipped.step3") {
            let age = marks[Step.welcome.rawValue].map { Date().timeIntervalSince($0.createdAt) } ?? 0
            if count >= Self.step3Memories || age >= Double(Self.step3Days) * 86_400 { create(.step3, state: "now", at: Date()) }
        }
    }

    private func step1Resolved(_ marks: [String: StreamMark]) -> Bool {
        if let m = marks[Step.step1.rawValue] { return m.state == "done" }
        return created(.step1)    // 被跳过（条已删除）
    }

    /// 选云端提问来源（step2）：写 SETTING 条并把 step2 标记完成。
    func chooseCloud(_ value: String) {
        SettingsLedger.shared.change(.cloudAsk, to: value)
        setState(.step2, "done", payload: value)
    }

    func skip(_ step: Step) {
        d.set(true, forKey: "setup.skipped.\(step.rawValue)")
        remove(step)
        evaluate()
    }

    /// 用户在 step3 上有过互动（点了添加/已设置）：这次打开不算「不理」。
    func engagedStep3() {
        d.set(0, forKey: "setup.step3.ignores")
        d.set(true, forKey: "setup.step3.engaged")
    }

    /// 回到前台：step3 还在且上次打开到现在没理它 → 不理 +1；满 3 次收起并不再出现。
    private func didBecomeActive() {
        guard let model else { return }
        if let m = (try? model.vault.mark(.setup, key: Step.step3.rawValue)) ?? nil, m.state == "now" {
            if d.bool(forKey: "setup.step3.engaged") { d.set(false, forKey: "setup.step3.engaged") }
            else if d.bool(forKey: "setup.step3.shown") {
                let n = d.integer(forKey: "setup.step3.ignores") + 1
                d.set(n, forKey: "setup.step3.ignores")
                if n >= Self.ignoresBeforeRetire { d.set(true, forKey: "setup.skipped.step3"); remove(.step3) }
            }
            d.set(true, forKey: "setup.step3.shown")
        }
        evaluate()
    }

    // MARK: marks

    private func created(_ s: Step) -> Bool { d.bool(forKey: "setup.created.\(s.rawValue)") }

    private func create(_ s: Step, state: String, at: Date) {
        guard let model else { return }
        d.set(true, forKey: "setup.created.\(s.rawValue)")
        try? model.vault.upsert(StreamMark(kind: .setup, key: s.rawValue, state: state, createdAt: at))
        model.noteStore.refresh(days: [at])
    }

    private func setState(_ s: Step, _ state: String, payload: String = "") {
        guard let model, var m = (try? model.vault.mark(.setup, key: s.rawValue)) ?? nil else { return }
        m.state = state
        if !payload.isEmpty { m.payload = payload }
        try? model.vault.upsert(m)
        model.noteStore.refresh(days: [m.createdAt])
    }

    private func remove(_ s: Step) {
        guard let model else { return }
        let day = ((try? model.vault.mark(.setup, key: s.rawValue)) ?? nil)?.createdAt
        try? model.vault.deleteMark(.setup, key: s.rawValue)
        if let day { model.noteStore.refresh(days: [day]) }
    }
}
