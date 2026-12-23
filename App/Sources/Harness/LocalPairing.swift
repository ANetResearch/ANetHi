import ANetLocalClient
import Foundation
import HiCore

/// Pairing with ANet Local on the owner's computer (`ANetLocalClient`), and the ANet Inbox that joins with the same QR code (phase 4.3;
/// ANet Local 0.3.2, local-core-api "同一配对码加入 ANet Inbox"). The flow is pure apart from three effects (this phone's AID, the
/// pairing, the adoption), so the tests drive it with doubles.
///
/// 1. The QR code may name an Inbox (`ia`, `in`, `ic`; `PairingOffer.inbox`). An old code names none and pairs exactly as before.
/// 2. The pairing sends this phone's own node AID (`card_aid`) when it has a valid one: without it no Inbox can add the phone.
/// 3. The Inbox is adopted (`hello` and the first fetch, never `inbox.pair/1`) only when the confirmation says `member` and the AID was
///    sent. The confirmation's AID and name win over the QR code's.
/// 4. Otherwise the computer is paired and the Inbox is shown as not joined, with its own pairing text as the way to add it.
nonisolated struct LocalPairingFlow: Sendable {
    /// What the confirmed pairing said: the computer's name and its Inbox (nil from an older ANet Local, or without an Inbox).
    struct Paired: Sendable, Equatable {
        var computer: String
        var inbox: PairedInbox?
    }

    /// Why the Inbox of the QR code did not join this phone.
    enum NotJoined: Sendable, Equatable {
        /// `member` false or missing: the Inbox refused or could not be written; ANet Local tries again at its next sync.
        case notMember
        /// This phone sent no AID (its node has no identity yet).
        case noAddress
        /// The Inbox refused `hello` (`not_owner`): the adoption was given up.
        case refused
        /// The phone could not call the Inbox (its node is not on a hub yet, or the computer is offline).
        case unreachable
    }

    enum InboxOutcome: Sendable, Equatable {
        /// No Inbox in the QR code or the confirmation: the pairing of ANet Local 0.3.1.
        case none
        case adopted(name: String)
        case notJoined(name: String, NotJoined)
    }

    enum Failure: String, Sendable, Equatable {
        case unreachable = "local.err.unreachable"
        case expired = "local.err.expired"
        case used = "local.err.used"
        case code = "local.err.code"
        case authentic = "local.err.authentic"
        case failed = "local.err.failed"

        init(_ error: any Error) {
            switch error as? ANetLocalError {
            case .unreachable?, .timedOut?, .connection?: self = .unreachable
            case .offerExpired?: self = .expired
            case .offerUsed?: self = .used
            case .offerNotFound?, .offerRejected?, .invalidOffer?: self = .code
            case .gatewayNotAuthentic?: self = .authentic
            default: self = .failed
            }
        }
    }

    enum Outcome: Sendable, Equatable {
        case paired(computer: String, inbox: InboxOutcome)
        case failed(Failure)
    }

    /// What to do about the Inbox once the computer is paired (pure).
    enum Step: Sendable, Equatable {
        case none
        case adopt(aid: String, name: String)
        case notJoined(name: String, NotJoined)
    }

    var ownAID: @Sendable () async -> String
    var pair: @Sendable (_ offer: PairingOffer, _ deviceAID: String) async throws -> Paired
    /// nil while the phone has no Inbox client (the node is off): an Inbox cannot be adopted then.
    var adopt: (@Sendable (_ aid: String, _ name: String) async throws -> Void)?

    /// `computer`: the paired computer's name, the shown name of an Inbox that names itself nowhere (everyday copy never says
    /// "ANet Inbox"; ia-spec 1.2). Without a name either, the Inbox is called ANet.
    static func inboxStep(offered: OfferedInbox?, confirmed: PairedInbox?, sentAID: Bool, computer: String = "") -> Step {
        // An Inbox whose contract this phone does not speak counts as none, as it does in the QR code.
        let usable = confirmed.flatMap { c in c.contract.isEmpty || OfferedInbox.supports(c.contract) ? c : nil }
        let fallback = InboxMapping.nonEmptyText(computer) ?? "ANet"
        let name = usable.flatMap { InboxMapping.nonEmptyText($0.name) } ?? offered.flatMap { InboxMapping.nonEmptyText($0.name) } ?? fallback
        if let c = usable, c.member {
            return sentAID ? .adopt(aid: c.aid, name: name) : .notJoined(name: name, .noAddress)
        }
        guard usable != nil || offered != nil else { return .none }
        return .notJoined(name: name, sentAID ? .notMember : .noAddress)
    }

    func run(_ offer: PairingOffer) async -> Outcome {
        let mine = await ownAID()
        let aid = PairingOffer.isValidAID(mine) ? mine : ""
        let paired: Paired
        do { paired = try await pair(offer, aid) } catch { return .failed(Failure(error)) }
        switch Self.inboxStep(offered: offer.inbox, confirmed: paired.inbox, sentAID: !aid.isEmpty, computer: paired.computer) {
        case .none:
            return .paired(computer: paired.computer, inbox: .none)
        case .notJoined(let name, let why):
            return .paired(computer: paired.computer, inbox: .notJoined(name: name, why))
        case .adopt(let inboxAID, let name):
            guard let adopt else { return .paired(computer: paired.computer, inbox: .notJoined(name: name, .unreachable)) }
            do {
                try await adopt(inboxAID, name)
                return .paired(computer: paired.computer, inbox: .adopted(name: name))
            } catch InboxANetClient.PairError.refused {
                return .paired(computer: paired.computer, inbox: .notJoined(name: name, .refused))
            } catch {
                return .paired(computer: paired.computer, inbox: .notJoined(name: name, .unreachable))
            }
        }
    }
}

/// The app's pairing with ANet Local: one client (its pairing lives in the Keychain, this device only) and the flow over the real node
/// and the Inbox client.
@MainActor
enum LocalPairing {
    static let client = ANetLocalClient()

    static func flow() -> LocalPairingFlow {
        let client = Self.client
        let adopt: (@Sendable (String, String) async throws -> Void)? = InboxWiring.center.map { c in
            { @Sendable aid, name in _ = try await c.adopt(aid: aid, name: name) }
        }
        return LocalPairingFlow(
            ownAID: { await HarnessHost.shared.parts?.node.status().aid ?? "" },
            pair: { offer, aid in
                let c = try await client.pair(offer: offer, deviceName: RealAssembly.deviceName, deviceAID: aid)
                return LocalPairingFlow.Paired(computer: c.computerName, inbox: c.inbox)
            },
            adopt: adopt)
    }

    /// The computer's name for the confirm step: its Bonjour name, else its host, else its first address.
    static func computerName(_ o: PairingOffer) -> String {
        [o.serviceName, o.host, o.addresses.first ?? ""].first { !$0.isEmpty } ?? ""
    }

    /// Where the computer is, under its name: the host name, else the addresses.
    static func computerPlace(_ o: PairingOffer) -> String {
        !o.host.isEmpty && o.host != o.serviceName ? o.host : o.addresses.joined(separator: ", ")
    }
}

/// The computers this phone is paired with through ANet Local, as Settings lists them (phase 4.4): name, host, paired date and the ANet
/// Inbox the phone adopted with the same code. The client keeps one pairing per phone, so the list has at most one row today.
/// Removing a computer forgets the pairing on the phone (and tells the computer when it can be reached); it removes the adopted Inbox
/// only when the owner chooses that in the same confirmation.
@MainActor @Observable
final class LocalComputers {
    nonisolated struct Row: Identifiable, Equatable, Sendable {
        var id: String
        var name: String
        var host: String
        var pairedAt: Date
        /// The Inbox the computer named when the pairing was confirmed (`PairedComputer.inbox`), if any.
        var inboxAID: String?

        init(id: String, name: String, host: String, pairedAt: Date, inboxAID: String? = nil) {
            self.id = id; self.name = name; self.host = host; self.pairedAt = pairedAt; self.inboxAID = inboxAID
        }

        init(_ c: PairedComputer) {
            let name = [c.computerName, c.serviceName, c.host, c.addresses.first ?? ""].first { !$0.isEmpty } ?? ""
            let host = !c.host.isEmpty && c.host != name ? c.host : c.addresses.joined(separator: ", ")
            self.init(id: c.gatewayID, name: name, host: host, pairedAt: c.pairedAt, inboxAID: c.inbox?.aid)
        }
    }

    /// Where the rows come from and how one is removed.
    nonisolated struct Source: Sendable {
        var load: @Sendable () async -> [Row]
        var unpair: @Sendable (_ id: String) async throws -> Void
    }

    private(set) var rows: [Row] = []
    /// The row whose removal failed last (its pairing is kept).
    private(set) var failed: String?
    let source: Source
    /// The Inboxes this phone has: AID -> name (`InboxCenter.peers`).
    let inboxes: @MainActor () -> [String: String]
    let removeInbox: @MainActor (String) async -> Void

    init(source: Source, inboxes: @escaping @MainActor () -> [String: String], removeInbox: @escaping @MainActor (String) async -> Void) {
        self.source = source; self.inboxes = inboxes; self.removeInbox = removeInbox
    }

    func reload() async { rows = await source.load() }

    /// The Inbox adopted with this computer: the one it named, while this phone still has it.
    func inbox(of r: Row) -> (aid: String, name: String)? {
        guard let aid = r.inboxAID, let name = inboxes()[aid] else { return nil }
        return (aid, name)
    }

    /// Removes the computer, and its adopted Inbox only when `alsoInbox`. False when the pairing could not be removed (nothing changed).
    @discardableResult
    func remove(_ r: Row, alsoInbox: Bool) async -> Bool {
        let adopted = alsoInbox ? inbox(of: r) : nil
        do { try await source.unpair(r.id) } catch { failed = r.id; return false }
        failed = nil
        rows.removeAll { $0.id == r.id }
        if let adopted { await removeInbox(adopted.aid) }
        return true
    }

    /// The pairing the client keeps, as rows.
    nonisolated static func rows(_ client: ANetLocalClient) async -> [Row] {
        guard let c = try? await client.pairedComputer() else { return [] }
        return [Row(c)]
    }

    /// The app's list: the Keychain pairing of `LocalPairing.client` and the Inboxes of `InboxWiring.center`. Debug scenes replace it.
    static var shared: LocalComputers = live()

    static func live() -> LocalComputers {
        let client = LocalPairing.client
        let load: @Sendable () async -> [Row] = { await rows(client) }
        let unpair: @Sendable (String) async throws -> Void = { _ in try await client.unpair(notifyComputer: true) }
        return LocalComputers(source: Source(load: load, unpair: unpair),
                              inboxes: { Dictionary((InboxWiring.center?.peers ?? []).map { ($0.aid, $0.name) }, uniquingKeysWith: { a, _ in a }) },
                              removeInbox: { aid in await InboxWiring.center?.remove(aid) })
    }
}
