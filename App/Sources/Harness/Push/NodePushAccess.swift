import ANetHiBridge
import Foundation

/// `PushNodeAccess` over the real node: signing with the identity's current key state through `NodeController`.
nonisolated struct NodePushAccess: PushNodeAccess {
    let control: NodeController

    func sign(action: String, service: String, method: String, target: String, body: [UInt8]) async throws -> PushSignature {
        guard await control.identityTip() != nil else { throw PushSignError.noIdentity }
        do {
            let s = try await control.signPush(action: action, service: service, method: method, target: target, body: body)
            return PushSignature(aid: s.aid, ts: s.ts, seq: s.seq, sig: s.sig)
        } catch { throw PushSignError.unavailable }          // locked keychain, missing keys: not now
    }

    func raiseClock(service: String, floor: UInt64) async { await control.pushClockRaise(service: service, floor: floor) }
    func identityTip() async -> (aid: String, keyStateSeq: UInt64)? { await control.identityTip() }
}
