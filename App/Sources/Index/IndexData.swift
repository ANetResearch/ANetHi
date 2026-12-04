import Foundation
import HiCore
import HiLLM
import Observation

/// E4 读到的本机状态（只读快照；修改走 `SettingsLedger` → 页内 SETTING 条）。
@MainActor @Observable
final class IndexStats {
    private(set) var memories = 0
    private(set) var bytes: Int64 = 0
    private(set) var sentToday = 0
    private(set) var trash: [MemoryItem] = []

    func load(model: AppModel) {
        memories = (try? model.vault.count()) ?? 0
        trash = (try? model.vault.trashed(limit: 50)) ?? []
        // 今日外发：今天问过、且走了云端模型的问答（本机检索的 `local` 不算）。
        let start = Calendar.current.startOfDay(for: Date())
        sentToday = ((try? model.vault.asks(from: start)) ?? []).filter { !$0.model.isEmpty && $0.state != .local && $0.state != .searching }.count
        // Plus the cards' consider requests sent today (doc 31 3.6): `cards.sent.<yyyy-MM-dd>`.
        sentToday += CardVault(vault: model.vault).sent(on: CardPolicy.dayKey(Date(), calendar: .autoupdatingCurrent))
        if let dir = try? HiPaths.vaultDirectory() {
            Task.detached(priority: .utility) {
                let n = Self.directorySize(dir)
                await MainActor.run { self.bytes = n }
            }
        }
    }

    func restore(_ item: MemoryItem, model: AppModel) {
        try? model.vault.restore(id: item.id)
        model.noteStore.refresh(days: [item.capturedAt])
        model.reload()
        load(model: model)
    }

    func deleteForever(_ item: MemoryItem, model: AppModel) {
        try? model.vault.delete(id: item.id)
        model.noteStore.refresh(days: [item.capturedAt])
        load(model: model)
    }

    nonisolated private static func directorySize(_ url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e {
            let v = try? f.resourceValues(forKeys: Set(keys))
            if v?.isRegularFile == true { total += Int64(v?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }
}

/// 「测试连接」：只给 成功 / 失败 + 原因（不暴露原始 error 字符串，也不回显 key）。
enum ConnectionTest {
    static func run(_ cfg: LLMConfig?) async -> (ok: Bool, text: String) {
        guard let cfg else { return (false, L("Failed · incomplete setup")) }
        do {
            _ = try await ChatClient(config: cfg).ping()
            return (true, L("Connected"))
        } catch let e as LLMError {
            switch e {
            case .notConfigured: return (false, L("Failed · incomplete setup"))
            case .http(let code, _):
                if code == 401 || code == 403 { return (false, LF("Failed · key rejected (HTTP %lld)", code)) }
                if code == 404 { return (false, L("Failed · endpoint not found (HTTP 404)")) }
                return (false, LF("Failed · server said HTTP %lld", code))
            case .decode: return (false, L("Failed · unexpected reply"))
            }
        } catch is URLError {
            return (false, L("Failed · can't reach the server"))
        } catch {
            return (false, L("Failed · didn't work"))
        }
    }
}
