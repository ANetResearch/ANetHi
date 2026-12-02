import Foundation
import HiCore

/// 便笺流的假数据（供 WP3–5 的画廊/预览/截图用，不依赖真实记忆库）。
/// 真实的 `NoteStore` 跑在一个临时 Vault 上，所以 fixtures 与线上走同一套投影/折叠/簇规则。
enum StreamFixtures {
    /// 固定的“现在”：2026-12-02 15:00（与规格线框同一天）。
    static let referenceNow: Date = {
        let c = Calendar.current
        return c.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 15)) ?? Date()
    }()

    /// 覆盖 §5 全部状态的一屏（见 `StreamFixtureData.populateEveryState`）；时钟固定在 `referenceNow`。
    static func everyState(now: Date = referenceNow) -> NoteStore {
        let vault = makeVault("every-state")
        _ = try? StreamFixtureData.populateEveryState(vault, now: now, calendar: .current)
        return NoteStore(vault: vault, calendar: .current, clock: { now })
    }

    /// 5000 条混合长流（≈120 天；用于滚动/跳转/搜索性能验收）。
    static func large(count: Int = 5000, now: Date = Date()) -> NoteStore {
        let vault = makeVault("large-\(count)")
        _ = try? StreamFixtureData.populate(vault, count: count, days: 120, now: now, calendar: .current)
        return NoteStore(vault: vault, calendar: .current, clock: { now })
    }

    /// 空库（空页 / 引导）。
    static func empty() -> NoteStore {
        NoteStore(vault: makeVault("empty"), calendar: .current)
    }

    #if DEBUG
    /// `-HiFixture` 的名字 -> 夹具库（UX v3 §13.8）。WP1 在此补全 `dense-day` / `six-months`（含周摘要）等。
    @MainActor static func named(_ name: String) -> NoteStore {
        // UX v4（WP0）：v4 根下先问 v4 夹具（`HomeFixtures` = WP2、`PageFixtures` = WP3）；`-HiV4 0` 时 v3 夹具不受影响。
        if V4Flag.isOn, let s = V4Fixtures.named(name) { return s }
        if ThreadFixtures.names.contains(name) { return ThreadFixtures.store(name) }
        return switch name {
        case "every-state": everyState()
        case "first-run": NoteDebug.firstRun()
        case "large", "five-thousand": large(now: referenceNow)
        case "empty": empty()
        default: NoteDebug.typicalDay()      // typical-day
        }
    }
    #endif

    /// 每种条一份的静态列表（`window` 的结果，按流顺序）。
    static func everyStateEntries() async -> [StreamEntry] {
        await everyState().window(around: referenceNow, filter: .all).entries
    }

    private static func makeVault(_ name: String) -> Vault {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("anethi-fixtures-\(name)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        guard let v = try? Vault(directory: dir) else { fatalError("fixture vault") }
        return v
    }
}
