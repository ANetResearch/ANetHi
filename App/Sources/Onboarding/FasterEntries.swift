import Foundation
import HiCore
import Observation
import WidgetKit

/// 「更快的入口」清单（design ux-v2 §5.18 Step 3、§10.1）：引导 Step 3 与 E4 共用。
/// 控制中心/锁屏、截屏自动入库可自检；背面轻点系统不提供 API，只能用户手动勾选「我已设置」，**永不自动显示已就绪**。
enum FasterEntry: String, CaseIterable, Identifiable {
    case controls, screenshots, backTap
    var id: String { rawValue }

    var title: String {
        switch self {
        case .controls: L("Control Center or Lock Screen")
        case .screenshots: L("Screenshots saved automatically")
        case .backTap: L("Back Tap")
        }
    }
    /// 点「添加」后展开的一行做法。
    var hint: String {
        switch self {
        case .controls: L("Control Center, then Add a Control, then ANet Hi")
        case .screenshots: L("Photos access, read-only")
        case .backTap: L("In Shortcuts, add Ask Hi. Then Settings > Accessibility > Touch > Back Tap > Double Tap > Ask Hi")
        }
    }
    var checkable: Bool { self != .backTap }
}

@MainActor @Observable
final class FasterEntries {
    static let shared = FasterEntries()
    private(set) var ready: Set<FasterEntry> = []
    private(set) var checked = false

    func refresh(model: AppModel?) async {
        var r: Set<FasterEntry> = []
        if await Self.controlsInstalled() { r.insert(.controls) }
        let st = await PermissionCoordinator.shared.state(.photos)
        if st == .granted { r.insert(.screenshots) }
        if model?.settings.fasterManual.contains(FasterEntry.backTap.rawValue) == true { r.insert(.backTap) }
        ready = r
        checked = true
    }

    /// 手动项勾选 / 取消。
    func toggleManual(_ e: FasterEntry, model: AppModel?) {
        guard let s = model?.settings else { return }
        if s.fasterManual.contains(e.rawValue) { s.fasterManual.remove(e.rawValue); ready.remove(e) }
        else { s.fasterManual.insert(e.rawValue); ready.insert(e) }
    }

    /// 截屏自动入库：先预热相册权限，授权后立即补扫一次。
    func enableScreenshots(model: AppModel?) {
        // Off: say so with Open Settings instead of a switch that silently does nothing (round 5 review).
        PermissionCoordinator.shared.gate(.photos, onDenied: { [weak model] in
            model?.toaster.show(HiPermission.photos.offLine, action: (V4.home("openSettings"), { PermissionCoordinator.shared.openSettings() }))
        }) { [weak model] in
            guard let model else { return }
            Task {
                _ = try? await model.screenshots.ingestNew(prompt: false)
                model.noteStore.refreshTail()
                await FasterEntries.shared.refresh(model: model)
            }
        }
    }

    private static func controlsInstalled() async -> Bool {
        guard let infos = try? await ControlCenter.shared.currentControls() else { return false }
        return infos.contains { $0.kind.hasPrefix("chat.anet.hi.control") }
    }
}
