import ANetNode
import ANetNotify
import Foundation
import HiCore

/// What the Notification Service Extension may read (design 18 section 1.2, T1): a snapshot of who the phone is and who its computers are,
/// and a mirror of `sign.current` and the epoch keys in a keychain access group shared with the extension. Both exist only while the
/// person has asked for notifications with words (alert pushes); otherwise they are removed, so the exposure is as small as the feature.
nonisolated struct NotifyMirror: Sendable {
    var store: SharedKeyStore
    var source: SecretSource
    var snapshotURL: URL?

    static func live() -> NotifyMirror {
        let ks = KeychainKeystore()
        let src = SecretSource(
            get: { try ks.get(KeyName($0)) },
            names: { try ks.names(prefix: $0).map(\.raw) })
        return NotifyMirror(store: SharedKeyStore(accessGroup: NotifyShared.accessGroup()), source: src,
                            snapshotURL: NotifyShared.container()?.appendingPathComponent(NotifyShared.snapshotFile))
    }

    enum Outcome: Equatable, Sendable { case synced(copied: Int, removed: Int), unavailable(String) }

    /// Copies the keys and writes the snapshot. A phone that is locked before first unlock, or a build without the keychain group, is
    /// "unavailable": the extension then shows generic text, and nothing else is affected.
    @discardableResult
    func sync(_ snapshot: NotifySnapshot) -> Outcome {
        do {
            let r = try KeyMirror.sync(from: source, to: store)
            if let snapshotURL { try snapshot.write(to: snapshotURL) }
            return .synced(copied: r.copied, removed: r.removed)
        } catch SharedKeyError.protectedDataUnavailable { return .unavailable("locked") }
        catch SharedKeyError.missingEntitlement { return .unavailable("entitlement") }
        catch { return .unavailable("error") }
    }

    func wipe() {
        try? store.wipe()
        if let snapshotURL { NotifySnapshot.remove(at: snapshotURL) }
    }
}
