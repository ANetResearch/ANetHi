#if DEBUG
import Foundation
import HiCore

/// DEBUG end-to-end run against the local rig (spec 8.4 C3). Launch with
/// `-HiHarness 1 -HiHarnessFaux 1 -HiE2E 1 -HiE2EInvite <anethi://pair?...> [-HiE2ESend "text"] [-HiE2ESeconds 240]`.
/// It pairs with the invite, waits for the computer to accept, sends one task out through the app's own `CommandHub`, keeps waking
/// the runtime so a task from the computer is run by the real kernel (faux model), and prints `E2E ...` lines to stdout and to
/// `tmp/e2e.log`. Never contacts anything but the hub named in the invite (the rig: HubURLPolicy allows loopback http in DEBUG only).
@MainActor
enum HarnessE2E {
    static var requested: Bool { DebugScenes.arg("-HiE2E") != nil }

    private static func log(_ s: String) {
        print("E2E " + s)
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("e2e.log")
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }

    static func run() async {
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("e2e.log"))
        guard let rt = HarnessHost.shared.runtime(), let parts = HarnessHost.shared.parts else { log("FAIL no runtime (harness off?)"); return }
        guard let raw = DebugScenes.arg("-HiE2EInvite"), let invite = try? PairInvite.parse(raw) else { log("FAIL bad invite"); return }
        let node = parts.node
        await rt.start()
        let hub = HarnessHost.shared.kernelHub()
        hub.setClient(HarnessHost.shared.makeClient())
        HarnessHost.shared.attach(hub: hub)
        do { try await node.configureHub(invite.hubURL, expectedHubAID: invite.hubAID) } catch { log("FAIL configureHub \(error)"); return }
        guard let card = try? await node.ownCard() else { log("FAIL ownCard"); return }
        log("phone-aid \(card.aid)")
        log("phone-trust-cmd \(card.trustCommand)")
        do { let p = try await node.pair(invite); log("pair() -> \(p.pairing.rawValue) role=\(p.role.rawValue)") } catch { log("FAIL pair \(error)"); return }

        let total = Double(DebugScenes.arg("-HiE2ESeconds") ?? "") ?? 240
        let start = Date()
        var lastState = "", sent = false, seenTasks: [String: String] = [:]
        while Date().timeIntervalSince(start) < total {
            _ = await rt.wake(reason: .foreground, deadline: .after(15))
            let st = await node.status()
            let peer = await node.peers().first { $0.aid == invite.peerAID }
            let line = "node=\(st.state) pairing=\(peer?.pairing.rawValue ?? "-") inbox_held=\(st.inboundHeld) outbox=\(st.outboxPending)"
            if line != lastState { log(line); lastState = line }
            if peer?.pairing == .active, !sent {
                sent = true
                await NodeModel.shared.refresh()
                await hub.refreshAgents()
                let text = DebugScenes.arg("-HiE2ESend") ?? "E2E task from the phone: reply with one word"
                let d = hub.draftTask(from: nil, text: text)
                let state = await hub.submit(d)
                log("outbound submitted task=\(d.id) state=\(state.rawValue) paired=\(hub.isPaired)")
                seenTasks[d.id] = state.rawValue
            }
            for t in ((try? hub.vault.tasks(states: [.draft, .queued, .sent, .running, .done, .failed, .cancelled])) ?? []) where !t.isHarnessInternal {
                let d = "\(t.state.rawValue) steps=[\(t.steps.map { "\($0.title):\($0.state.rawValue)" }.joined(separator: ","))]"
                if seenTasks[t.id] != d { seenTasks[t.id] = d; log("task \(t.id) \(t.isInbound ? "INBOUND" : "OUTBOUND") agent=\(t.agent ?? "-") \(d)") }
            }
            try? await Task.sleep(for: .seconds(3))
        }
        log("END")
    }
}
#endif
