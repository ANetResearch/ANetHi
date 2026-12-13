import Foundation
import Testing
@testable import ANetNode
@testable import ANetWire

/// One phase per `swift test` process; the phase is `ANET_PHASE`. See `scripts/interop.sh` for the scenarios (I1-I12) built from them.
@Suite(.serialized) struct InteropTests {
    @Test func phase() async throws {
        guard Env.hubURL != nil, let ph = Env.phase else { return }
        do {
            try await Phases.run(ph)
            print("INTEROP \(ph) PASS"); fflush(stdout)
        } catch {
            print("INTEROP \(ph) FAIL \(error)"); fflush(stdout)
            Issue.record("phase \(ph): \(error)")
        }
    }
}

enum Phases {
    static func summary(_ p: InteropPhone, _ rep: DrainSummary?) async {
        let s = await p.node.status()
        out("state", "\(s.state)")
        if let rep { out("report", "fetched=\(rep.fetched) opened=\(rep.opened) acked=\(rep.acked) refused=\(rep.refused) held=\(rep.held) tasks=\(rep.tasksReceived) clean=\(rep.finishedCleanly) errors=\(rep.errors.joined(separator: ","))") }
        out("accepted", String(p.sink.accepted.count)); out("offers", String(p.sink.offers.count))
        out("held_items", String(await p.node.heldItems().count)); out("outbox_pending", String(s.outboxPending))
        for e in p.events.all {
            switch e {
            case .taskFinished(let t, let text, let v, let d): say("finished \(t) verified=\(v) detail=\(d) text=\(text.prefix(60))")
            case .taskFailed(let t, let r): say("failed \(t) \(r)")
            case .delivery(let t, let d): say("delivery \(t) \(d)")
            case .pairing(let a, let s): say("pairing \(a.prefix(10)) \(s)")
            case .held(let ix, _, _): say("held \(ix)")
            case .inbound(let i): say("inbound \(i.ix) from=\(i.fromAID.prefix(10)) text=\(i.text.prefix(60))")
            case .inboundCanceled(let ix): say("canceled \(ix)")
            case .identityRenewed: say("identityRenewed")
            case .taskStep(let t, let title, _): say("step \(t) \(title.prefix(40))")
            }
        }
    }

    static func run(_ phase: String) async throws {
        let env = Env.get
        switch phase {
        case "configure":
            let p = try await InteropPhone.open()
            try await p.configure()
            let card = try await p.node.ownCard()
            out("phone_aid", card.aid); out("hub_aid", card.hubAID)
            let rep = await p.drain()
            await summary(p, rep)

        case "join":
            let p = try await InteropPhone.open()
            try await p.configure()
            _ = try await p.node.ownCard()
            let ok = await p.pump(Double(env("ANET_TIMEOUT") ?? "90") ?? 90) {
                let st = await p.node.status().state
                if env("ANET_EXPECT_STATE") == "awaitingAdmission" { return st == .awaitingAdmission }
                return st == .ready
            }
            await summary(p, nil)
            try check(ok, "join did not reach the expected state")
            let s = await p.node.status()
            out("phone_aid", s.aid ?? "")
            out("pow_bits", String(store(p).kvInt("pow_solved_bits") ?? 0))
            if s.state == .ready, let aid = s.aid {
                // the hub serves our key set to anyone (GET /agents/{aid}/keys)
                var req = URLRequest(url: Env.hubURL!.appendingPathComponent("agents/\(aid)/keys"))
                req.setValue("3", forHTTPHeaderField: "X-ANet-Wire")
                let (data, resp) = try await URLSession.shared.data(for: req)
                try check((resp as? HTTPURLResponse)?.statusCode == 200, "GET keys status")
                let j = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let kb = (j?["keys"] as? String).flatMap { B64URL.decodeStrict($0) } ?? []
                let signed = try SignedEncKeySet.unmarshal(kb)
                try check(kb == (store(p).kvGet("own_keyset") ?? []), "hub key set differs from ours")
                out("keys_seq", String(signed.keyStateSeq))
            }

        case "drain":
            let p = try await InteropPhone.open()
            let rep = await p.pump(Double(env("ANET_PUMP") ?? "0") ?? 0) { false }
            _ = rep
            let r = await p.drain()
            await summary(p, r)
            if let n = env("ANET_EXPECT_ACCEPTED").flatMap(Int.init) { try check(p.sink.accepted.count == n, "accepted \(p.sink.accepted.count), want \(n)") }
            if let n = env("ANET_EXPECT_OFFERS").flatMap(Int.init) { try check(p.sink.offers.count == n, "offers \(p.sink.offers.count), want \(n)") }
            if let n = env("ANET_EXPECT_HELD").flatMap(Int.init) { let hc = await p.node.heldItems().count; try check(hc == n, "held \(hc), want \(n)") }
            if let s = env("ANET_EXPECT_STATE") { let stn = "\(await p.node.status().state)"; try check(stn == s, "state \(stn), want \(s)") }

        case "wait":
            // pump until the events named in ANET_WAIT (joined with +) have all arrived (for task ANET_TASK_ID where it applies)
            let kinds = (env("ANET_WAIT") ?? "finished").split(separator: "+").map(String.init), tid = env("ANET_TASK_ID") ?? ""
            let kind = kinds.joined(separator: "+")
            func has(_ kind: String, _ p: InteropPhone) -> Bool {
                // the dack may have been verified by an earlier process: the outbox row of the delegate keeps the fact
                if kind == "delivered", let ix = p.ixOf(taskID: tid),
                   ((try? p.store.db.query("SELECT 1 FROM outbox WHERE ix=? AND kind='anet.delegate/1' AND state='delivered'", [.text(ix)])) ?? []).count > 0 { return true }
                return p.events.has { e in
                    switch (kind, e) {
                    case ("finished", .taskFinished(let t, _, let v, _)): return t == tid && (env("ANET_UNVERIFIED_OK") != nil || v)
                    case ("failed", .taskFailed(let t, let r)): return t == tid && (env("ANET_REASON").map { $0 == r } ?? true)
                    case ("delivered", .delivery(let t, .delivered)): return t == tid
                    case ("handed", .delivery(let t, .handedToHub)): return t == tid
                    case ("refused", .delivery(let t, .refused(let r))): return t == tid && (env("ANET_REASON").map { $0 == r } ?? true)
                    case ("pairing", .pairing(_, let s)): return s.rawValue == (env("ANET_PAIRING") ?? "active")
                    case ("inbound", .inbound): return p.sink.accepted.count >= (Int(env("ANET_COUNT") ?? "1") ?? 1)
                    case ("held", .held): return true
                    default: return false
                    }
                }
            }
            let p = try await InteropPhone.open()
            let ok = await p.pump(Double(env("ANET_TIMEOUT") ?? "90") ?? 90) { kinds.allSatisfy { has($0, p) } }
            await summary(p, nil)
            try check(ok, "no \(kind) event for \(tid)")

        case "peer":
            let p = try await InteropPhone.open()
            try await p.configure()
            let role = env("ANET_PEER_ROLE").flatMap(NodePeerRole.init(rawValue:))
            let peer = try await p.node.addPeer(aid: env("ANET_PEER_AID") ?? "", name: env("ANET_PEER_NAME") ?? "", role: role, hello: env("ANET_HELLO") == "1")
            out("peer_role", peer.role.rawValue)

        case "submit":
            let p = try await InteropPhone.open()
            let tid = env("ANET_TASK_ID") ?? "task", to = env("ANET_PEER_AID") ?? ""
            let id = try await p.node.submit(taskID: tid, to: to, text: env("ANET_TEXT") ?? "interop task")
            if env("ANET_TWICE") == "1" { _ = try await p.node.submit(taskID: tid, to: to, text: env("ANET_TEXT") ?? "interop task") }
            let ok = await p.pump(40) { p.events.has { if case .delivery(tid, .handedToHub) = $0 { true } else { false } } }
            out("task_id", id); out("ix", p.ixOf(taskID: tid) ?? "")
            out("outbox_rows", String(try store(p).db.scalar("SELECT COUNT(*) FROM outbox WHERE kind='anet.delegate/1'")))
            await summary(p, nil)
            if env("ANET_NO_HANDED_CHECK") == nil { try check(ok, "no handedToHub delivery") }

        case "respond":
            let p = try await InteropPhone.open()
            let ixs = await p.node.unrespondedInbound()
            out("unresponded", String(ixs.count))
            for ix in ixs {
                if env("ANET_FAIL") != nil { try await p.node.respond(to: ix, .failed(reason: env("ANET_FAIL")!)) }
                else { try await p.node.respond(to: ix, .done(text: (env("ANET_TEXT") ?? "answer from the phone") + " [" + ix.prefix(6) + "]")) }
            }
            let rep = await p.drain()
            await summary(p, rep)
            if let n = env("ANET_EXPECT_RESPONDED").flatMap(Int.init) { try check(ixs.count == n, "responded \(ixs.count), want \(n)") }

        case "policy":
            let p = try await InteropPhone.open()
            try await p.node.setPolicy(NodePolicy(rawValue: env("ANET_POLICY") ?? "closed") ?? .closed)

        case "decide":
            let p = try await InteropPhone.open()
            let held = await p.node.heldItems()
            try check(!held.isEmpty, "nothing held")
            out("decided_ix", held[0].ix); out("held_text", held[0].text)
            try await p.node.decideHeld(ix: held[0].ix, allow: env("ANET_DECIDE") != "deny")
            let rep = await p.drain()
            await summary(p, rep)

        case "remove-peer":
            let p = try await InteropPhone.open()
            try await p.node.removePeer(aid: env("ANET_PEER_AID") ?? "")

        case "expire-held":
            let p = try await InteropPhone.open()
            try store(p).db.exec("UPDATE held SET created_at = created_at - ?", [.u(73 * Limits.hourMS)])     // 72 h simulated (spec 7.5 I12)
            let rep = await p.drain()
            await summary(p, rep)
            let hl = await p.node.heldItems().count; try check(hl == 0, "held item did not expire")

        case "rollback":
            let p = try await InteropPhone.open()
            try store(p).kvSet("enc_seq", UInt64(0))
            try await p.node.republishForTest()
            await summary(p, nil)
            out("enc_seq", String(store(p).kvInt("enc_seq") ?? 0))

        case "clock":
            // device clock off by ANET_CLOCK_OFFSET_MS: the status says so; with the clock right again the node recovers
            let p = try await InteropPhone.open()
            let rep = await p.drain()
            await summary(p, rep)
            let st = await p.node.status().state
            if let off = env("ANET_CLOCK_OFFSET_MS"), off != "0" { if case .clockSkew = st {} else { throw PhaseFailure("state \(st), want clockSkew") } }
            else { try check(st == .ready, "state \(st), want ready") }

        case "i11-reset-db":
            // node.sqlite is gone, the keys stay: a reinstall. New identity, old keys wiped, nothing resumed.
            let before = try? String(contentsOf: Env.stateRoot.appendingPathComponent(Env.phoneName).appendingPathComponent("last_aid.txt"), encoding: .utf8)
            let p = try await InteropPhone.open(dropDB: true)
            try await p.configure()
            let card = try await p.node.ownCard()
            out("old_aid", before ?? ""); out("new_aid", card.aid)
            try check(card.aid != before, "the old AID was reused")
            try check(p.events.has { if case .identityRenewed = $0 { true } else { false } }, "no identityRenewed event")

        case "i11-lose-keys":
            // the database stays, the keys are gone: failed(identity_keys_missing), nothing regenerated, no registration call
            let p = try await InteropPhone.open(dropKeys: true)
            let aidBefore = await p.node.status().aid
            let rep = await p.drain()
            await summary(p, rep)
            let st = await p.node.status()
            try check(st.state == .failed(code: "identity_keys_missing"), "state \(st.state)")
            try check(st.aid == aidBefore, "AID changed")
            let reg = p.transport.paths.contains { $0.contains("/register") }; try check(!reg, "a registration call was made")
            let ks = try FileKeystore(directory: p.dir.appendingPathComponent("keys"))
            let kn = try ks.names(prefix: ""); try check(kn.isEmpty, "keys were regenerated")

        case "push-v4":
            try await PushInterop.run()

        case "standby-setup", "standby-failover", "standby-recover":
            try await StandbyInterop.run(phase)

        default:
            throw PhaseFailure("unknown phase \(phase)")
        }
        if phase == "configure" || phase == "join" { try? await recordAID(phase) }
    }

    static func store(_ p: InteropPhone) -> NodeStore { p.node.store }

    static func recordAID(_ phase: String) async throws {
        let p = try await InteropPhone.open()
        if let aid = await p.node.status().aid { try aid.write(to: Env.stateRoot.appendingPathComponent(Env.phoneName).appendingPathComponent("last_aid.txt"), atomically: true, encoding: .utf8) }
    }
}

extension ANetNode {
    func republishForTest() async throws { try await publishKeys(signer: ident.currentSigner()) }
}
