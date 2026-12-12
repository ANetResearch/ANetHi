import Foundation
import Testing
import ANetLocalClient
@testable import ANetHi

// Phase 4.4 in the app: the push-wake switch is on unless the owner turned it off, and Settings lists the computers paired through
// ANet Local with the Inbox each one brought.

@Suite struct PushWakeDefaultTests {
    static func settings(_ stored: [String: Any] = [:]) -> HarnessSettings {
        let d = UserDefaults(suiteName: "harness.push.\(UUID().uuidString)")!
        for (k, v) in stored { d.set(v, forKey: k) }
        return HarnessSettings(defaults: d)
    }

    @Test func aNewInstallationWakes() {
        let s = Self.settings()
        #expect(s.pushWake)
        #expect(s.defaults.object(forKey: HarnessSettings.Key.pushWake) == nil)  // the default is never written for the owner
    }

    @Test func anInstallationWhoseOwnerNeverChoseWakes() {
        // An installation from before the default changed: other switches were set, this one never was.
        let s = Self.settings([HarnessSettings.Key.enabled: true, HarnessSettings.Key.remind: true])
        #expect(s.pushWake)
    }

    @Test func anEarlierExplicitChoiceIsKept() {
        #expect(!Self.settings([HarnessSettings.Key.pushWake: false]).pushWake)
        #expect(Self.settings([HarnessSettings.Key.pushWake: true]).pushWake)
        let s = Self.settings()
        s.pushWake = false
        #expect(!s.pushWake && HarnessSettings(defaults: s.defaults).pushWake == false)
    }
}

/// Records what the computer list asked for.
private nonisolated final class ComputerSpy: @unchecked Sendable {
    private let lock = NSLock()
    private var _unpaired: [String] = [], _removedInboxes: [String] = []
    var rows: [LocalComputers.Row]
    var fail = false
    init(_ rows: [LocalComputers.Row]) { self.rows = rows }
    var unpaired: [String] { lock.withLock { _unpaired } }
    var removedInboxes: [String] { lock.withLock { _removedInboxes } }
    func unpair(_ id: String) throws {
        try lock.withLock {
            if fail { throw ANetLocalError.notPaired }
            _unpaired.append(id); rows.removeAll { $0.id == id }
        }
    }
    func removeInbox(_ aid: String) { lock.withLock { _removedInboxes.append(aid) } }
    func load() -> [LocalComputers.Row] { lock.withLock { rows } }
}

private nonisolated let adoptedAID = "bafyreidm3c7aqp2tq5x4lwn6hy2gk7m4zr5ub3vj6sefa2wqk6ul7xcnde"

@MainActor
private func list(_ spy: ComputerSpy, inboxes: [String: String] = [adoptedAID: "Lin's MacBook Pro"]) -> LocalComputers {
    LocalComputers(source: .init(load: { spy.load() }, unpair: { try spy.unpair($0) }),
                   inboxes: { inboxes }, removeInbox: { spy.removeInbox($0) })
}

private func row(inbox: String? = adoptedAID) -> LocalComputers.Row {
    LocalComputers.Row(id: "a1b2c3d4", name: "Lin's MacBook Pro", host: "Lins-MacBook-Pro.local", pairedAt: Date(timeIntervalSince1970: 1_796_000_000),
                       inboxAID: inbox)
}

@Suite @MainActor struct PairedComputersTests {
    @Test func aRowShowsTheComputerAsItWasPaired() throws {
        // The client's stored pairing (ANet Local 0.3.2, with the Inbox the confirmation named).
        let json = """
        {"deviceID":"d-1","kind":"phone","gatewayID":"a1b2c3d4","computerName":"Lin's MacBook Pro","nodeAID":"","serviceName":"Lin's MacBook Pro",
         "host":"Lins-MacBook-Pro.local","addresses":["192.168.1.20"],"port":47300,"pairedAt":800000000,
         "inbox":{"aid":"\(adoptedAID)","name":"Lin's MacBook Pro","contract":"1.1","member":true}}
        """
        let c = try JSONDecoder().decode(PairedComputer.self, from: Data(json.utf8))
        let r = LocalComputers.Row(c)
        #expect(r.id == "a1b2c3d4" && r.name == "Lin's MacBook Pro" && r.host == "Lins-MacBook-Pro.local")
        #expect(r.pairedAt == Date(timeIntervalSinceReferenceDate: 800_000_000) && r.inboxAID == adoptedAID)
        // Without a host the addresses say where it is; without an Inbox there is none to show.
        let bare = try JSONDecoder().decode(PairedComputer.self, from: Data("""
        {"deviceID":"d-1","kind":"phone","gatewayID":"g","computerName":"","nodeAID":"","serviceName":"","host":"","addresses":["10.0.0.5"],
         "port":47300,"pairedAt":0}
        """.utf8))
        #expect(LocalComputers.Row(bare).name == "10.0.0.5" && LocalComputers.Row(bare).inboxAID == nil)
    }

    @Test func theAdoptedInboxIsShownOnlyWhileThePhoneHasIt() async {
        let spy = ComputerSpy([row()])
        let l = list(spy)
        await l.reload()
        #expect(l.rows == [row()])
        #expect(l.inbox(of: l.rows[0])?.name == "Lin's MacBook Pro")
        let gone = list(spy, inboxes: [:])                                  // the Inbox was removed in its own group
        await gone.reload()
        #expect(gone.inbox(of: gone.rows[0]) == nil)
        #expect(list(spy).inbox(of: row(inbox: nil)) == nil)
    }

    @Test func removingTheComputerKeepsItsInboxByDefault() async {
        let spy = ComputerSpy([row()])
        let l = list(spy)
        await l.reload()
        #expect(await l.remove(l.rows[0], alsoInbox: false))
        #expect(spy.unpaired == ["a1b2c3d4"] && spy.removedInboxes.isEmpty && l.rows.isEmpty)
    }

    @Test func theOwnerMayRemoveTheInboxInTheSameConfirmation() async {
        let spy = ComputerSpy([row()])
        let l = list(spy)
        await l.reload()
        #expect(await l.remove(l.rows[0], alsoInbox: true))
        #expect(spy.unpaired == ["a1b2c3d4"] && spy.removedInboxes == [adoptedAID])
        // A computer whose Inbox this phone does not have removes nothing else.
        let spy2 = ComputerSpy([row()])
        let l2 = list(spy2, inboxes: [:])
        await l2.reload()
        #expect(await l2.remove(l2.rows[0], alsoInbox: true))
        #expect(spy2.removedInboxes.isEmpty)
    }

    @Test func aFailedRemovalChangesNothing() async {
        let spy = ComputerSpy([row()])
        spy.fail = true
        let l = list(spy)
        await l.reload()
        #expect(await l.remove(l.rows[0], alsoInbox: true) == false)
        #expect(l.rows.count == 1 && l.failed == "a1b2c3d4" && spy.removedInboxes.isEmpty)
    }
}
