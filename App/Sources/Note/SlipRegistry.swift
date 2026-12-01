import HiCore
import SwiftUI

/// 条内容视图契约（design ux-v2 §13.1）。WP3 的流只依赖这个协议；
/// taskDraft/task/approve/result 由 WP4 提供，setting/permission/setup 由 WP5 提供。
/// 返回 nil = 本 provider 不认识这个条，交给下一个。
@MainActor
protocol SlipContentProvider {
    func content(for slip: SlipModel) -> AnyView?
    /// WP3 扩展（兼容，缺省 false）：默认由 WP3 的 `HiSlip` 外框（标签栏 + 章 + 边框）包住 provider 返回的内容；
    /// provider 若想自绘整张条（自己用 HiSlip），在此返回 true，WP3 则不再套外框。
    func ownsChrome(for slip: SlipModel) -> Bool
}

extension SlipContentProvider {
    func ownsChrome(for slip: SlipModel) -> Bool { false }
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

    /// 同 `content(for:)`，另返回该 provider 是否自绘外框。
    func resolve(_ slip: SlipModel) -> (view: AnyView, ownsChrome: Bool)? {
        for p in providers { if let v = p.content(for: slip) { return (v, p.ownsChrome(for: slip)) } }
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
