import HiCore
import SwiftUI

/// 条内容视图契约（design ux-v2 §13.1）。WP3 的流只依赖这个协议；
/// taskDraft/task/approve/result 由 WP4 提供，setting/permission/setup 由 WP5 提供。
/// 返回 nil = 本 provider 不认识这个条，交给下一个。
@MainActor
protocol SlipContentProvider {
    func content(for slip: SlipModel) -> AnyView?
}

/// 注册表。流里渲染条正文时调用 `SlipRegistry.shared.content(for:)`；没有 provider 认领则返回 nil（WP3 显示占位）。
@MainActor
final class SlipRegistry {
    static let shared = SlipRegistry()
    private(set) var providers: [any SlipContentProvider] = []
    private var bootstrapped = false

    func register(_ p: any SlipContentProvider) { providers.append(p) }

    func content(for slip: SlipModel) -> AnyView? {
        for p in providers { if let v = p.content(for: slip) { return v } }
        return nil
    }

    /// App 启动时调用一次（AppModel.init）。新的 provider 只在各自的 *Slips.swift 里的 register 函数中加，不要改这里。
    func bootstrap(model: AppModel) {
        guard !bootstrapped else { return }
        bootstrapped = true
        CommandSlips.register(into: self, model: model)       // WP4
        OnboardingSlips.register(into: self, model: model)    // WP5
    }
}
