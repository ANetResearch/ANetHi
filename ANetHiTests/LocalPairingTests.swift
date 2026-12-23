import ANetLocalClient
import Foundation
import Testing
import HiCore
@testable import ANetHi

// Phase 4.3, one QR code: ANet Local's pairing code may name the computer's ANet Inbox (`ia`, `in`, `ic`; ANet Local 0.3.2). The phone
// pairs with ANet Local as before and adopts the Inbox (no `inbox.pair/1`) only when the confirmation says `member` and the phone sent its
// own AID. The pairing and the adoption are doubles here; ANetLocalClientTests cover the parsing, HiCore's InboxTests the adoption itself.

private let nodeAID = "bafyreidm3c7aqp2tq5x4lwn6hy2gk7m4zr5ub3vj6sefa2wqk6ul7xcnde"
private let inboxAID = "bafyreib" + String(repeating: "b", count: 52)
private let phoneAID = "bafyreip" + String(repeating: "p", count: 52)
private let zhName = "%E6%9E%97%E7%9A%84%20MacBook%20Pro"          // 林的 MacBook Pro
private let oldCode = "anet-local://pair?v=1&k=phone&o=3f9a1c2b&s=q3Jv8Y0mXcR2b7tN5kLwZ1sA9dF4gH6jP0eU3iO8yTc&g=a1b2c3d4"
    + "&n=\(zhName)&h=Lins-MacBook-Pro.local&a=192.168.1.20&p=47300&aid=\(nodeAID)&e=1796543100"
private let newCode = oldCode + "&ia=\(inboxAID)&in=\(zhName)&ic=1.1"

/// What the flow asked of the pairing and the adoption.
private nonisolated final class Spy: @unchecked Sendable {
    private let lock = NSLock()
    private var _sent: [String] = []
    private var _adopted: [(aid: String, name: String)] = []
    var sent: [String] { lock.withLock { _sent } }
    var adopted: [(aid: String, name: String)] { lock.withLock { _adopted } }
    func pairCalled(_ aid: String) { lock.withLock { _sent.append(aid) } }
    func adoptCalled(_ aid: String, _ name: String) { lock.withLock { _adopted.append((aid, name)) } }
}

private func flow(_ spy: Spy, own: String = phoneAID, answer: PairedInbox?, pairError: (any Error)? = nil,
                  adoptError: (any Error)? = nil, canAdopt: Bool = true) -> LocalPairingFlow {
    LocalPairingFlow(
        ownAID: { own },
        pair: { _, aid in
            spy.pairCalled(aid)
            if let pairError { throw pairError }
            return LocalPairingFlow.Paired(computer: "林的 MacBook Pro", inbox: answer)
        },
        adopt: canAdopt ? { @Sendable aid, name in
            spy.adoptCalled(aid, name)
            if let adoptError { throw adoptError }
        } : nil)
}

private func member(_ m: Bool?, aid: String = inboxAID, name: String = "林的 MacBook Pro") -> PairedInbox? {
    var inbox: [String: JSONValue] = ["aid": .string(aid), "name": .string(name), "contract": "1.1"]
    if let m { inbox["member"] = .bool(m) }
    return PairedInbox.confirmed(["ok": true, "inbox": .object(inbox)])
}

@Suite struct LocalPairingTests {
    @Test func theCodeIsReadWithAndWithoutItsInbox() throws {
        #expect(try PairingOffer(uri: oldCode).inbox == nil)
        let o = try PairingOffer(uri: newCode)
        #expect(o.inbox == OfferedInbox(aid: inboxAID, name: "林的 MacBook Pro", contract: "1.1"))
        #expect(LocalPairing.computerName(o) == "林的 MacBook Pro" && LocalPairing.computerPlace(o) == "Lins-MacBook-Pro.local")
    }

    @Test func anOldCodePairsAsBeforeAndAdoptsNothing() async throws {
        let spy = Spy()
        let out = await flow(spy, answer: nil).run(try PairingOffer(uri: oldCode))
        #expect(out == .paired(computer: "林的 MacBook Pro", inbox: .none))
        #expect(spy.sent == [phoneAID] && spy.adopted.isEmpty)
    }

    @Test func aMemberIsAdoptedExactlyOnceUnderTheConfirmationsNames() async throws {
        let spy = Spy()
        let other = "bafyreic" + String(repeating: "c", count: 52)
        let out = await flow(spy, answer: member(true, aid: other, name: "ink-mac")).run(try PairingOffer(uri: newCode))
        #expect(out == .paired(computer: "林的 MacBook Pro", inbox: .adopted(name: "ink-mac")))
        #expect(spy.adopted.count == 1)
        #expect(spy.adopted.first?.aid == other && spy.adopted.first?.name == "ink-mac")     // the answer wins over `ia` and `in`
        #expect(spy.sent == [phoneAID])
    }

    @Test func memberFalseOrMissingPairsTheComputerOnly() async throws {
        for answer in [member(false), member(nil)] {
            let spy = Spy()
            let out = await flow(spy, answer: answer).run(try PairingOffer(uri: newCode))
            #expect(out == .paired(computer: "林的 MacBook Pro", inbox: .notJoined(name: "林的 MacBook Pro", .notMember)))
            #expect(spy.adopted.isEmpty)
        }
    }

    @Test func anOlderCoreAnswerWithoutInboxPairsTheComputerOnly() async throws {
        let spy = Spy()
        let out = await flow(spy, answer: nil).run(try PairingOffer(uri: newCode))      // the code named an Inbox, the answer did not
        #expect(out == .paired(computer: "林的 MacBook Pro", inbox: .notJoined(name: "林的 MacBook Pro", .notMember)))
        #expect(spy.adopted.isEmpty)
    }

    @Test func withoutItsOwnAIDThePhoneSendsNoneAndAdoptsNothing() async throws {
        for own in ["", "b" + String(repeating: "p", count: 58)] {                       // no identity yet; not an AID
            let spy = Spy()
            let out = await flow(spy, own: own, answer: member(true)).run(try PairingOffer(uri: newCode))
            #expect(out == .paired(computer: "林的 MacBook Pro", inbox: .notJoined(name: "林的 MacBook Pro", .noAddress)))
            #expect(spy.sent == [""] && spy.adopted.isEmpty)
        }
    }

    @Test func aRefusedOrUnreachableAdoptionLeavesTheComputerPaired() async throws {
        let refused = Spy()
        let a = await flow(refused, answer: member(true), adoptError: InboxANetClient.PairError.refused(InboxReason.notOwner)).run(try PairingOffer(uri: newCode))
        #expect(a == .paired(computer: "林的 MacBook Pro", inbox: .notJoined(name: "林的 MacBook Pro", .refused)))
        #expect(refused.adopted.count == 1)
        let offline = Spy()
        let b = await flow(offline, answer: member(true), adoptError: InboxANetClient.PairError.unavailable("not_joined")).run(try PairingOffer(uri: newCode))
        #expect(b == .paired(computer: "林的 MacBook Pro", inbox: .notJoined(name: "林的 MacBook Pro", .unreachable)))
        let noClient = Spy()
        let c = await flow(noClient, answer: member(true), canAdopt: false).run(try PairingOffer(uri: newCode))
        #expect(c == .paired(computer: "林的 MacBook Pro", inbox: .notJoined(name: "林的 MacBook Pro", .unreachable)))
        #expect(noClient.adopted.isEmpty)
    }

    @Test func aFailedPairingAdoptsNothing() async throws {
        let cases: [(ANetLocalError, LocalPairingFlow.Failure)] = [(.offerExpired, .expired), (.offerUsed, .used), (.unreachable, .unreachable),
                                                                  (.gatewayNotAuthentic, .authentic), (.offerRejected, .code), (.revoked, .failed)]
        for (error, failure) in cases {
            let spy = Spy()
            let out = await flow(spy, answer: member(true), pairError: error).run(try PairingOffer(uri: newCode))
            #expect(out == .failed(failure))
            #expect(spy.adopted.isEmpty)
        }
    }

    @Test func anInboxOfAnotherContractCountsAsNone() {
        let later = PairedInbox(aid: inboxAID, name: "ink-mac", contract: "2.0", member: true)
        #expect(LocalPairingFlow.inboxStep(offered: nil, confirmed: later, sentAID: true) == .none)
        let current = PairedInbox(aid: inboxAID, name: "", contract: "1.1", member: true)
        let offered = OfferedInbox(aid: inboxAID, name: "林的 MacBook Pro", contract: "1.1")
        #expect(LocalPairingFlow.inboxStep(offered: offered, confirmed: current, sentAID: true) == .adopt(aid: inboxAID, name: "林的 MacBook Pro"))
    }

    /// ia-spec 1.2: an Inbox without a name of its own is shown under the computer's name, never as "ANet Inbox".
    @Test func anUnnamedInboxTakesTheComputersName() {
        let unnamed = PairedInbox(aid: inboxAID, name: "", contract: "1.1", member: true)
        #expect(LocalPairingFlow.inboxStep(offered: nil, confirmed: unnamed, sentAID: true, computer: "ink-mac") == .adopt(aid: inboxAID, name: "ink-mac"))
        #expect(LocalPairingFlow.inboxStep(offered: nil, confirmed: unnamed, sentAID: true) == .adopt(aid: inboxAID, name: "ANet"))
    }
}
