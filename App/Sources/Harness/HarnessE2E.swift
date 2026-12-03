#if DEBUG
import ANetNotify
import Foundation
import HiCore
import Security

/// DEBUG end-to-end run against the local rig (spec 8.4 C3). Launch with
/// `-HiHarness 1 -HiHarnessFaux 1 -HiE2E 1 -HiE2EInvite <anethi://pair?...> [-HiE2ESend "text"] [-HiE2ESeconds 240]`.
/// It pairs with the invite, waits for the computer to accept, sends one task out through the app's own `CommandHub`, keeps waking
/// the runtime so a task from the computer is run by the real kernel (faux model), and prints `E2E ...` lines to stdout and to
/// `tmp/e2e.log`. Never contacts anything but the hub named in the invite (the rig: HubURLPolicy allows loopback http in DEBUG only).
///
/// `-HiE2EProbe 1` (push e2e, design 18 section 10): once paired, the app stops draining and instead runs, every 2 s, exactly what the
/// Notification Service Extension runs (`NotifyRun` with the App Group snapshot and the shared keychain group), printing the words it
/// would show. The simulator does not run the extension for `simctl push`, so this is how its logic meets a real hub and real mail.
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
        let probe = DebugScenes.arg("-HiE2EProbe") != nil
        let start = Date()
        var lastState = "", sent = false, seenTasks: [String: String] = [:], lastProbe = "", probing = false
        while Date().timeIntervalSince(start) < total {
            if probing {
                let line = await notifyProbe()
                if line != lastProbe { log(line); lastProbe = line }
                try? await Task.sleep(for: .seconds(2))
                continue
            }
            _ = await rt.wake(reason: .foreground, deadline: .after(15))
            let st = await node.status()
            let peer = await node.peers().first { $0.aid == invite.peerAID }
            let line = "node=\(st.state) pairing=\(peer?.pairing.rawValue ?? "-") inbox_held=\(st.inboundHeld) outbox=\(st.outboxPending)"
            if line != lastState { log(line); lastState = line }
            if probe, peer?.pairing == .active, case .synced? = PushCenter.shared.lastMirror {
                probing = true
                log("probe on: no more drains; mirror \(mirrorItems())")
                continue
            }
            if !probe, peer?.pairing == .active, !sent {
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

    /// One run of the extension's code path, in this process: same snapshot file, same keychain group, same words.
    private static func notifyProbe() async -> String {
        // The app's own language as the extension reads it (App Group `ui.language`), then the other one, to show both tables work.
        let lang = NotifyShared.language() ?? "en"
        var parts: [String] = []
        for l in [lang, lang == "zh-Hans" ? "en" : "zh-Hans"] {
            let o = await NotifyRun.run(snapshotURL: NotifyShared.container()?.appendingPathComponent(NotifyShared.snapshotFile),
                                        keys: SharedKeyStore(accessGroup: NotifyShared.accessGroup()), language: l,
                                        deadline: Date().addingTimeInterval(NotifyRun.budget))
            parts.append("[\(l)] title=\"\(o.title)\" body=\"\(o.body)\" detail=\(o.detail)")
        }
        return "notify-probe app-language=\(lang) " + parts.joined(separator: " ")
    }

    /// Names and protection class of the mirrored items in the shared group (never a value): `ck` is AfterFirstUnlockThisDeviceOnly.
    private static func mirrorItems() -> String {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: NotifyShared.keychainService,
                                kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        if let g = NotifyShared.accessGroup() { q[kSecAttrAccessGroup as String] = g }
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let rows = out as? [[String: Any]] else { return "none" }
        return rows.map { r in
            let name = r[kSecAttrAccount as String] as? String ?? "?"
            let cls = r[kSecAttrAccessible as String] as? String ?? "?"
            let grp = (r[kSecAttrAccessGroup as String] as? String).map { $0.hasSuffix(".chat.anet.hi.shared") ? "shared" : "OTHER" } ?? "?"
            return "\(name.hasPrefix("epoch.") ? "epoch.*" : name):\(cls):\(grp)"
        }.sorted().joined(separator: ",")
    }
}
#endif
