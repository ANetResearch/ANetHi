# 00 - Build spec: PR "Resident harness (pi kernel) + native iOS ANet node", and Track UI

Status: build spec, revised after a staff-level critique (every change is listed in section 11, Critique log; items there are cited as C1..); ready to implement. Language: English. No emoji. Written 2026-12-02 from the six investigation docs in this folder
(10 protocol, 11 hub, 12 pi kernel, 13 residency, 14 IME, 15 UI audit). Where those docs disagree, section 0.2 decides.

Owner request (verbatim, Chinese): "打字输入部分，中文都没办法完整的输入一行。。再就是交互上你确定是新设计的风格了吗？UI icon的设计规范了吗？再就是我们要在手机端做一个常驻的、可自己继续运行的harness，就使用pi为内核，然后在ios上内置一个https://github.com/ANetResearch/ANet的节点，这就是我的项目，ios上可能需要单独写一份协议实现以接入anet网络。你可以实现后给项目提一个pr。"

Two deliveries:

| Delivery | Content | Lands | Part |
|---|---|---|---|
| Track UI | IME fix, icon standard ICON-STD v1, interaction fixes | directly on `main`, before the PR branch is cut | Part B (section 10) |
| The PR | resident harness on the pi kernel + native Swift ANet node | branch `harness/resident-node`, one PR to `main` | Part A (sections 1-9) |

Citation shorthand used below (same as docs 10-15): `CORE:` = /data/projs/anet-ref/ANetCore, `NODE:` = /data/projs/anet-ref/ANet, `HUB:` = /data/projs/anet-ref/ANetHub,
`PI:` = /data/projs/anet-ios/refs/pi/packages, `Doc10 s7.3` = section 7.3 of `10-anet-protocol.md`. All reference trees are read only: never modify, never push.

Hard rules for every worker: do not contact hub.agentnetwork.org.cn or any external ANet service (interop only against the locally built hub, section 7.5);
no secret is ever printed, logged or committed (DeepSeek key only through gitignored `Config/Secrets.xcconfig`; never open `*KEY*`, `*TOKEN*`, `.env`, credentials files);
no emoji anywhere (code, strings, docs); UI default English with live switch to zh-Hans; Sh* components only in product UI (`scripts/lint-ui.sh`).

---

## 0. Decisions and reconciliation

### 0.1 Fixed by the owner (do not re-open)

1. The iOS ANet node is a native Swift implementation of the protocol subset a mobile node needs. No gomobile, no embedded Go, no JS runtime.
2. pi is the kernel as a faithful Swift port of its agent core design (Doc12 s1), running inside a resident on-phone harness.
3. Memory stays on the phone. DeepSeek is the default model. Zen UI (one thing at a time), strict shadcn components, Lucide icons, transitions.dev motion.
4. "Resident" means resident in data and state, not in process (Doc13 s0, s3). The PR description and all UI copy say so.

### 0.2 Conflicts between the investigation docs, and the ruling

| # | Conflict | Ruling |
|---|---|---|
| D1 | Doc10 s4.5 puts node state in "NodeStore SQLite"; Doc13 s4.1 puts a queue in the App Group; Doc12 s4 puts the journal in `harness.sqlite` in Application Support. | Two SQLite files, both in Application Support (excluded from backup), main app is the single writer, no App Group copy: `ANetNode/node.sqlite` (protocol state, inbox, outbox) and `Harness/harness.sqlite` (kernel journal). The App Group stays as it is today (Spool for extensions); keeping SQLite out of the shared container also keeps the `0xdead10cc` suspension kill (a suspended process holding a lock on a file in a shared container) away from the node and journal. Intents that touch the node live in the main target (not `Intents/Shared`) and run in the app process; a `flock` on `Harness/harness.lock` guards the rare second process. Data protection class `completeUntilFirstUserAuthentication` on both. |
| D2 | Doc13 s4 table `jobs` and Doc12 s6.1 `h_run` describe the same thing. | Only `h_run` (Doc12). Doc13's `inbox/outbox` live in `node.sqlite`. No `jobs` table. |
| D3 | Foreground poll cadence: Doc10 s11.4 1-3 s, Doc11 s6 backoff 1-5-30 s, Doc13 s4 5 s/30 s. | `PollSchedule` (WP0 constants): 2 s while a task awaits a reply or the Tasks page is open, 20 s otherwise, error backoff 5 -> 30 -> 120 s, never faster than 2 s. Poll has no hub rate limit (Doc11 s6) but battery matters. |
| D4 | Hub URL and ATS: Doc13 s7 says hub is https and the local rig is debug only; Doc11 s10.4 says plain `http://127.0.0.1` needs `NSAllowsLocalNetworking`. | `HubURLPolicy`: https required in Release, with no exception (an unencrypted hub link leaks the AID, timing and sizes to the LAN and, without `hubaid` in the invite, the hub pin is trust-on-first-use). `http` to a loopback, RFC 1918 or `.local` host exists in DEBUG builds only (`#if DEBUG` inside `HubURLPolicy`, so the Release binary cannot be talked into it by a pasted invite). `Info.plist` gets `NSAppTransportSecurity.NSAllowsLocalNetworking = true` in all configs (least-privilege exception; XcodeGen cannot vary a plist key per config). WP-C verifies on the simulator whether it is needed at all for `127.0.0.1` (Apple documents ATS as not applying to IP literals and `.local` names; verify, do not assume); if not, the key is removed. A Release build carrying the key is acceptable only because the policy refuses cleartext in code; if App Review questions it, drop the key and use a Debug-only plist overlay. The setting is empty by default; no hub URL is baked in. |
| D5 | Doc10 s12 offers CryptoKit HPKE as primary and a hand-rolled one as fallback. CryptoKit cannot inject the ephemeral key, so seal vectors cannot be reproduced. | Production HPKE is hand-rolled RFC 9180 (suite 1) over CryptoKit primitives (`Curve25519.KeyAgreement`, `HKDF<SHA256>`, `ChaChaPoly`), behind `protocol HPKEProvider` with an injectable ephemeral key. CryptoKit's own HPKE is used only as a differential check in tests, if the exporter API exists (spike S1). Further CryptoKit gaps (all-zero DH output, `extract`/`expand` versus `deriveKey`, Ed25519 acceptance differences, `Data` slice indices) are in section 1.7. |
| D6 | Doc12 s0.7 and s10.3: approvals need `ApprovalRecord.taskID`; local-agent approvals have no task. | Hidden pseudo-task `hrun_<runId>` (Doc12 s10.3), filtered out of Tasks by id prefix `hrun_`. No schema migration in this PR. |
| D7 | Doc12 s6.6 says "no APNs path"; Doc13 s6 designs a future hub push. | No push in this PR. Hub push is a documented follow-up that needs an ANetCore change (Doc11 s7.2). The wake sources are exactly Doc13 phases 1-6. |
| D8 | Doc13 s9 uses the word "resident" in the forbidden list; owner uses it. | The word is forbidden in user-facing copy only. The PR title may use it. |
| D9 | Doc12 s0.4 / R8: agent-core says "gateway, app holds no key", the code ships `HiDeepSeekKey` in Info.plist. | Unchanged in this PR. `DeepSeekProvider` takes `GatewayAuth` closure, default reads `LLMConfig` exactly as `ChatClient` does today. Flagged for the owner in section 9. |
| D10 | Doc10 s8.4 treats `/relay/status` as optional; Doc11 s5.7 shows a 15 minute sender give-up. | `/relay/status` is in v1 (small, anonymous) because it is the only way to show "the other side has not accepted you yet". UI copy never says "sent"/"delivered" before a verified dack (lint P9). |

### 0.3 Facts re-checked against source for this spec (spot checks of docs 10-15)

Confirmed: relayauth v2 preimage (`CORE:relayauth/relayauth.go:150-160`), Padme (`CORE:seal/fields.go:218-229`), `DefaultNoResponseAfter = 15m` (`NODE:internal/daemon/no_response.go:62`),
poll interval 1 s (`NODE:internal/daemon/relay.go:38`), `PublishAheadMS = 14 days` (`CORE:seal/limits.go:28`), `QuietAfter = 1h` (`HUB:internal/aghub/liveness.go:41`),
`peers trust` exists (`NODE:docs/RELEASE-NOTES-0.2.0.md:38`), IME root cause (`HomeComposer.swift:12` `@FocusState`, `ShInputGroup.swift:65` takes `FocusState<Bool>.Binding?`),
`UIBackgroundModes` is `[audio, screen-capture]` (`project.yml:71`), `123456` demo pairing is `App/Sources/Pages/Drawers.swift:196` under `#if DEBUG`,
`ANetClient` is `Packages/HiKit/Sources/HiCore/Agent/Contracts.swift` (protocol after `ANetError`; Doc10's line 88 is off by a few lines).
Corrected by the critique (C41): the physical device connected to the Mac is an iPhone 13 Pro Max (iPhone14,3, 428 pt wide, `xcrun devicectl list devices`), not a 375 pt phone; `artifacts/device.png` (1125 x 2436) is not a 13 Pro Max capture and must not be used as the device reference. `scripts/mac.sh` pins `DEVICE` to that phone.
Not confirmable here: CryptoKit HPKE/Ed25519 behaviour (the CryptoKit swiftinterface was not found over ssh; spike S1), URLSession request-target fidelity (R5), iOS 27 BackgroundTasks changes.
Facts that the docs left out and this spec adds: no Swift toolchain on the Linux box (all Swift builds and tests run on the Mac through `scripts/mac.sh`), so "compiles on Linux" claims in Doc12 s2 are dropped;
Node 22 exists at `/home/ink/.local/node/bin/node` on the Linux box (usable for pi golden generation, section 7.2);
the ANet licence is a modified Apache 2.0 owned by the owner's organisation, so ported files carry its header (section 1.6).

---

# Part A - The PR: resident harness (pi kernel) + native iOS ANet node

## 1. Architecture

### 1.1 Targets and dependency direction

```
                         App (ANetHi target)  App/Sources/Harness  App/Sources/Pages ...
                          |                    |
              +-----------+--------+     +-----+-------------------------+
              v                    v     v                               v
   Packages/ANetKit            Packages/HiKit                       Packages/HiDesign
   ANetWire   (pure)           HiCore   (contracts, Vault, Privacy, CommandHub)
   ANetNode   (actor I/O)      HiLLM    (ChatClient, HiBrain)
   ANetHiBridge ----------->   HiAgentCore (NEW, pure Foundation: pi loop)
        |  depends on HiCore   HiAgent     (NEW: store, durable, provider, policy, tools)
        v                      HiPrivacyModel, HiTokenizer
   (CryptoKit, SQLite3)
```

Rules (enforced by `scripts/check-deps.sh`, WP0, greps each `Package.swift` and `import` lines):

1. `ANetWire` imports Foundation and CryptoKit only. No clock, no randomness except through `RandomSource`/`Clock` parameters (Doc10 s2).
2. `ANetNode` imports `ANetWire`, Foundation, Security (Keychain), SQLite3. It does not import HiCore, SwiftUI, UIKit or BackgroundTasks. It has no timers and no threads of its own: it does work only when called (`drain`, `submit`, `respond`).
3. `ANetHiBridge` is the only ANetKit target that imports HiCore. It conforms to `ANetClient` and `ANetNodeControl`.
4. `HiAgentCore` imports Foundation only. `HiAgent` imports HiAgentCore, HiCore, HiLLM (for `LLMConfig`, `endpoint`), SQLite3. Neither imports ANetKit: the kernel reaches the network only through `ANetClient` and `CommandHub`.
5. `App/Sources/Harness` is the only place that imports BackgroundTasks, UserNotifications and wires ANetKit to HiAgent. It is the only code that decides when anything runs.
6. Extensions (Share, Widgets) never link ANetKit, HiAgent or HiAgentCore.

### 1.2 Package manifests (WP0 creates, owners fill in)

`Packages/ANetKit/Package.swift` (swift-tools 6.2, platforms `.iOS(.v26), .macOS(.v26)` so `swift test` runs on the Mac host):

```swift
products: [.library(name: "ANetWire", targets: ["ANetWire"]), .library(name: "ANetNode", targets: ["ANetNode"]),
           .library(name: "ANetHiBridge", targets: ["ANetHiBridge"])]
dependencies: [.package(path: "../HiKit")]
targets: [
  .target(name: "ANetWire"),
  .target(name: "ANetNode", dependencies: ["ANetWire"]),
  .target(name: "ANetHiBridge", dependencies: ["ANetNode", .product(name: "HiCore", package: "HiKit")]),
  .testTarget(name: "ANetWireTests", dependencies: ["ANetWire"], resources: [.copy("Vectors")]),
  .testTarget(name: "ANetNodeTests", dependencies: ["ANetNode", "ANetWire"]),
  .testTarget(name: "ANetBridgeTests", dependencies: ["ANetHiBridge"]),
  .testTarget(name: "ANetInteropTests", dependencies: ["ANetNode", "ANetWire"]),   // skipped unless ANET_RIG_HUB_URL is set
]
```

`Packages/HiKit/Package.swift` gains (WP0 declares, WP-B owns afterwards):

```swift
.library(name: "HiAgentCore", targets: ["HiAgentCore"]), .library(name: "HiAgent", targets: ["HiAgent"]),
.target(name: "HiAgentCore"),                                                   // Doc12 AgentCore: messages, events, loop, Agent, tools, JSONSchema, FauxProvider
.target(name: "HiAgent", dependencies: ["HiAgentCore", "HiCore", "HiLLM"]),     // Doc12 ProviderKit+SessionStore+HarnessKit+PolicyKit+PrivacyBridge+HiTools
.testTarget(name: "HiAgentCoreTests", dependencies: ["HiAgentCore"], resources: [.copy("Goldens")]),
.testTarget(name: "HiAgentTests", dependencies: ["HiAgent", "HiAgentCore", "HiCore"]),
```

Doc12 proposed seven targets; two keep `Package.swift` stable and let WP-B organise directories (`Sources/HiAgent/{Provider,Session,Durable,Policy,Privacy,Tools}`).

`project.yml` (WP0 only): add `packages: ANetKit: {path: Packages/ANetKit}`; ANetHi target dependencies `ANetNode`, `ANetHiBridge`, `HiAgent`, `HiAgentCore` (+ `ANetWire` transitively); plist keys of section 5.1; no change to the three extensions' dependencies.

### 1.3 Files by target (names are the contract for ownership, section 8)

`Packages/ANetKit/Sources/ANetWire/` (Doc10 s3-s9; one file per row):

| File | Public surface |
|---|---|
| `CBOR.swift`, `CoreDet.swift` | `enum CBOR`, `struct CBORKey`, `CoreDet.encode/decodeStrict/decodeCanonical` (Doc10 s3.1 signatures verbatim), `CBORItem` with raw slices |
| `Base32.swift`, `Base64URL.swift`, `CID.swift`, `AID.swift` | `Base32Lower`, `B64URL.encode/decodeStrict`, `CID.dagCBOR(_:)`, `CID.raw(_:)`, `struct AID` (59 chars, strict) |
| `SmallOrder.swift` | `SmallOrder.isSmallOrder(_ pub: Data) -> Bool` (`CORE:identity/smallorder.go:11-50`) |
| `KeyEvent.swift`, `KEL.swift` | `KeyEvent`, `SignedEvent`, `KEL.replay(_:) throws -> [KeyState]`, `KEL.merge(stored:incoming:now:)`, `CheckNewEvents` |
| `Notice.swift` | `Notice.verify(_ wire: Data, kel: KEL, hubKEL: KEL, arrival: Date) throws -> NoticeBody` (6 steps, Doc10 s5.5) |
| `EncKeys.swift` | `EncKey`, `Mbox`, `EncKeySet`, `SignedEncKeySet`, `KeySets.sign/verify/select(now:)`, `kid(suite:pub:)` |
| `HPKE.swift`, `HPKERFC9180.swift`, `HPKECryptoKitCheck.swift` | `protocol HPKEProvider { func newSender(recipientPub:info:ephemeral:) -> HPKESender; func newRecipient(skR:enc:info:) -> HPKERecipient }`, `HPKESender.seal/export`, `HPKERecipient.open/export`; `RFC9180Suite1: HPKEProvider` |
| `Envelope.swift`, `Padme.swift`, `Inner.swift` | `Envelope.seal(inner:to:key:signer:random:now:) -> (envelope: Data, ackKey: Data)`, `Envelope.open(...)`, `Envelope.setAccess(_:_:)`, `Padme.length(_:)`, `Padme.applyPad` |
| `Access.swift`, `DAck.swift` | `Access.kind0`, `DAck.token(ackKey:outcome:note:nonce:)`, `DAck.handle(ackKey:)`, `DAck.verify` |
| `RelayAuth.swift`, `SessionMAC.swift`, `RegPow.swift`, `DirBox.swift` | `RelayAuth.preimageV2(action:aid:hubAID:ts:method:pathAndQuery:body:)`, `MonoClock`, `SessionKey.open`, `SessionMAC.compute`, `RegPow.solve(...) async`, `DirBox.hash/open/prefix` |
| `Bodies.swift`, `TaskDoc.swift`, `Receipt.swift`, `Transcript.swift` | `DelegateReq`, `ChatMsg`, `StatusMsg`, `ResultResp`, `TaskDoc`, `Binding`, `ReceiptBody`, `Receipt.build/verify`, `Transcript` JSON v2 |
| `Limits.swift`, `RandomSource.swift`, `WireError.swift` | frozen constants (Doc10 App. A), `protocol RandomSource`, `enum WireError: Error` with the `reason` codes of Doc11 s3.4 |

`Packages/ANetKit/Sources/ANetNode/`:

| File | Content |
|---|---|
| `Keystore.swift` | `protocol Keystore: Sendable { func get(_ name: KeyName) throws -> Data?; func put(_:_:) throws; func delete(_:) throws }`, `KeychainKeystore` (service `chat.anet.hi.node`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not synchronizable, default access group), `MemoryKeystore`, `FileKeystore` (tests only, in the test target) |
| `NodeStore.swift` | SQLite wrapper and schema (1.5), `struct NodeStoreConfig { url, protection }` |
| `Identity.swift` | `NodeIdentity.create(rs:random:now:) -> (icp, k0, k1)`, `NodeIdentity.buildWitnessRot(...)`, `RecoverySeed.derive(rs:aid:seq:)` (Doc10 s4.4), `Signer` adapter over `Keystore` |
| `HubClient.swift`, `HubURLPolicy.swift`, `HubPin.swift` | `actor HubClient` with two ephemeral `URLSession`s (signed/anonymous), strict JSON, `X-ANet-Wire: 3`, no redirects, `MonoClock` per hub, one retry on `ts_stale` (Doc11 s2, s4.2, s8.1) |
| `HubJoin.swift` | `HubJoin.run(...) async throws -> JoinOutcome` implementing Doc10 s5.1 steps 1-7; `JoinOutcome { registered, awaitingAdmission(aid), powRequired }` |
| `KeyRing.swift` | epoch ring: current + 14 ahead, retention `not_after + 15 d`, republish rules (Doc10 s6.2) |
| `Mailbox.swift` | poll cursor `relayCursor` (Doc11 s5.4), persist-then-ack (Doc11 s5.5), batch ack 1000 |
| `ReceivePipeline.swift` | Doc10 s7.7 steps 1-11, result classes A/P/T, `kindKeysOK`, replay table |
| `SendPipeline.swift`, `Outbox.swift` | resolve keys, seal once, persist envelope before send, retry same bytes, session management (Doc10 s8.1-8.2, s11.3) |
| `PeerBook.swift`, `PeerDirectory.swift`, `InboundPolicy.swift` | roles `owner/trust/allow/deny`, policy `closed/approve`, bucket lookups with cache (Doc10 s8.3, s10) |
| `TaskEngine.swift` | requester and provider state machines (Doc10 s9.4, s9.5), `protocol InboundTaskSink`, `respond(ix:_:)` building transcript + receipt |
| `ANetNode.swift` | `public actor ANetNode`: the facade of 3.2 |
| `NodeClock.swift`, `PairingInvite.swift` | `protocol NodeClock`, offset from HTTP `Date` header, `PairingInvite.parse/uri` (section 3) |

`Packages/ANetKit/Sources/ANetHiBridge/`: `NodeANetClient.swift` (`ANetClient`), `NodeController.swift` (`ANetNodeControl`), `EventMapper.swift`, `NodeFactory.swift` (`ANetHiBridge.makeNode(paths:keystore:) -> (any ANetClient & ANetNodeControl)`).

`Packages/HiKit/Sources/HiAgentCore/` (Doc12 s3, s5): `JSON.swift`, `Messages.swift`, `Events.swift`, `EventStream.swift`, `Tools.swift`, `JSONSchema.swift`, `AgentLoop.swift`, `Agent.swift`, `Queue.swift`, `FauxProvider.swift`.
`Packages/HiKit/Sources/HiAgent/`:

| Dir | Files |
|---|---|
| `Provider/` | `DeepSeekProvider.swift`, `SSE.swift`, `ProviderRetry.swift` (Doc12 s9) |
| `Session/` | `Schema.swift`, `SessionStore.swift`, `Compactor.swift`, `JSONLCodec.swift` (Doc12 s4, s12) |
| `Durable/` | `Journal.swift`, `DurableTool.swift`, `Recovery.swift`, `SignalStore.swift`, `WakeScheduler.swift`, `RunInbox.swift`, `HarnessKernel.swift` (implements `HarnessEngine`) |
| `Policy/` | `PolicyEngine.swift`, `ApprovalBridge.swift` |
| `Privacy/` | `RedactingRequestGuard.swift`, `RedactedTranscript.swift` |
| `Tools/` | `MemorySearchTool`, `MemoryReadTool`, `CaptureNoteTool`, `AskTool`, `CreateTaskTool`, `SendTaskTool`, `CheckApprovalsTool`, `RequestApprovalTool`, `ScheduleWakeTool`, `HiToolSet.swift` (Doc12 s10.2) |

`App/Sources/Harness/` (WP-C): `HarnessRuntime.swift`, `PollLoop.swift`, `BackgroundTaskCoordinator.swift`, `ContinuedRunController.swift`, `WakeHost.swift`, `LocalNotifier.swift`, `HarnessSettings.swift`, `NodeEventBridge.swift`, `InboundTaskRouter.swift`, `HarnessActivity.swift`; plus `App/Sources/Intents/DrainMailboxIntent.swift`.

### 1.4 Boundaries as protocols (frozen by WP0 in HiCore, section 8 WP0)

File `Packages/HiKit/Sources/HiCore/Agent/NodeContracts.swift` (all `public`, `Sendable`):

```swift
public enum PeerRole: String, Codable, Sendable { case owner, trust, allow, deny }
public enum InboundPolicyMode: String, Codable, Sendable { case closed, approve }          // never `open` on a phone (Doc10 s10.3)
public enum PairingState: String, Codable, Sendable { case invited, awaitingTrust, active, refused }
public enum JoinStep: String, Codable, Sendable { case pinHub, probe, solvePow, register, publishKeys }
public enum NodeState: Sendable, Equatable, Codable {
    case notSetUp                       // no hub configured
    case joining(JoinStep)
    case awaitingAdmission              // 403 admission_required: show the admit line
    case ready
    case offline(since: Date)
    case clockSkew(seconds: Int)        // |offset| > 120 s
    case failed(code: String)           // a registered `reason` code
}
public struct NodeStatus: Sendable, Equatable, Codable {
    public var aid: String?; public var hubURL: URL?; public var hubAID: String?
    public var state: NodeState; public var lastPollAt: Date?; public var lastNoticeAt: Date?
    public var keysValidThrough: Date?; public var outboxPending: Int; public var inboundHeld: Int
    public var policy: InboundPolicyMode; public var clockOffsetMs: Int?
}
public struct PeerInfo: Identifiable, Sendable, Hashable, Codable {
    public var id: String { aid }; public var aid: String; public var name: String; public var role: PeerRole
    public var pairing: PairingState; public var addedAt: Date; public var lastSeenAt: Date?
}
public struct PairInvite: Sendable, Equatable {                 // section 3.2
    public var peerAID: String; public var hubURL: URL; public var hubAID: String?; public var name: String?
    public static func parse(_ text: String) throws -> PairInvite       // accepts the URI form and a bare 59-char AID plus a separate hub
    public var uri: String { get }
}
public struct OwnCard: Sendable, Equatable { public var aid: String; public var hubURL: URL; public var hubAID: String; public var name: String
    public var uri: String { get }; public var trustCommand: String { get }; public var admitCommand: String { get } }
public struct InboundTask: Sendable, Hashable, Identifiable, Codable {
    public var id: String                  // = interaction id (ix); stable across redelivery
    public var fromAID: String; public var fromName: String; public var role: PeerRole
    public var text: String; public var receivedAt: Date
}
public enum InboundResult: Sendable, Equatable { case done(text: String), failed(reason: String), needsInput(question: String), rejected(reason: String) }
public enum DrainReason: String, Codable, Sendable { case launch, foreground, grace, refresh, processing, continued, intent, manual }
public struct Deadline: Sendable { public let at: Date; public var remaining: TimeInterval { at.timeIntervalSinceNow }; public static func after(_ s: TimeInterval) -> Deadline; public static let none: Deadline }
public struct DrainReport: Sendable, Equatable { public var fetched = 0, opened = 0, acked = 0, refused = 0, held = 0, tasksReceived = 0
    public var errors: [String] = []; public var finishedCleanly = true }

public protocol InboundTaskSink: Sendable {
    /// Returns only after the task is durably committed on the kernel side (`h_run` row, requestID "ix:"+task.id, idempotent: a second call returns normally).
    /// Throws if it could not be committed; the node then does NOT ack the mailbox row and re-offers the task on the next wake (section 2.6).
    func accept(_ task: InboundTask) async throws
}

public protocol ANetNodeControl: Sendable {
    func status() async -> NodeStatus
    var statusUpdates: AsyncStream<NodeStatus> { get }
    func configureHub(_ url: URL, expectedHubAID: String?) async throws          // throws .invalidHubURL; starts join on next drain
    func ownCard() async throws -> OwnCard                                         // creates identity lazily
    func pair(_ invite: PairInvite) async throws -> PeerInfo                       // adds `owner` (first) or `trust`; sends the hello probe (3.4)
    func peers() async -> [PeerInfo]
    func removePeer(aid: String) async throws
    func setPolicy(_ p: InboundPolicyMode) async throws
    func setSink(_ sink: (any InboundTaskSink)?) async
    func respond(to inboundID: String, _ r: InboundResult) async throws             // idempotent per (inboundID, kind); deterministic mid (2.6 item 1f)
    func unrespondedInbound() async -> [String]                                    // handed but not responded interaction ids, for post-crash reconciliation
    func drain(reason: DrainReason, deadline: Deadline) async -> DrainReport        // join if needed, poll, process, ack, flush outbox
    func forgetHub() async throws                                                  // keeps identity and keys; clears hub pin, notice, cursor
}
```

`ANetClient` (existing, `Contracts.swift`) gets two additive cases and nothing else:

```swift
public enum ANetEvent: Sendable {
    case step(taskID: String, title: String, state: TaskStep.State)
    case approvalRequested(ApprovalRecord)
    case finished(taskID: String, resultMemoryID: String?)
    case failed(taskID: String, reason: String)
    case inbound(InboundTask)                                    // NEW: a peer asked this phone to do something
    case delivery(taskID: String, DeliveryState)                 // NEW
}
public enum DeliveryState: Sendable, Equatable { case handedToHub, delivered, refused(reason: String) }
```

WP0 updates every `switch` over `ANetEvent` (`CommandHub.swift`, `DemoANetClient.swift`, `UnpairedANetClient.swift`, tests) so the tree compiles; `inbound` and `delivery` are ignored by Demo/Unpaired.

File `HarnessContracts.swift` (HiCore) - the boundary between the kernel (WP-B) and the runtime (WP-C):

```swift
public enum HarnessOrigin: Sendable, Equatable, Codable { case user, peer(aid: String, role: PeerRole), wake, share, intent }
public struct HarnessInput: Sendable { public var requestID: String       // idempotency key; peer tasks use "ix:" + ix
    public var origin: HarnessOrigin; public var text: String; public var trustCap: Int   // 0...3
    public var tainted: Bool }                                            // true when origin is a peer whose role != owner
public struct HarnessRunID: Hashable, Sendable, Codable { public var raw: String }
public enum HarnessOutcome: Sendable, Equatable { case done(text: String), failed(reason: String), needsInput(question: String), parked(approvalID: String) }
public enum HarnessEvent: Sendable {
    case runStarted(HarnessRunID, requestID: String), progress(HarnessRunID, done: Int, planned: Int), toolStarted(HarnessRunID, name: String)
    case parked(HarnessRunID, approvalID: String), runEnded(HarnessRunID, requestID: String, HarnessOutcome)
}
public struct WakeReport: Sendable, Equatable { public var ranTurns = 0, finishedRuns = 0, stillParked = 0; public var nextWake: Date?; public var stoppedByDeadline = false }
public protocol HarnessEngine: Sendable {
    func recover() async                                                   // before UI binds and before every wake (Doc12 s6.3)
    func submit(_ input: HarnessInput) async throws -> HarnessRunID        // idempotent by requestID
    func wake(_ reason: WakeReason, deadline: Deadline) async -> WakeReport
    func quiesce() async                                                   // Doc12 s6.6: cancel in-flight request, set quiesced=1
    func deliverApproval(approvalID: String, allow: Bool, scope: ApprovalRecord.Scope) async
    func abort(_ run: HarnessRunID) async
    func outcome(for requestID: String) async -> HarnessOutcome?           // nil while unfinished or unknown; lets the runtime answer a peer after a kill between runEnded and respond (2.6)
    var events: AsyncStream<HarnessEvent> { get }
    var nextWake: Date? { get async }
}
```

File `HarnessResidency.swift` (HiCore): `enum HarnessPhase { foreground, grace, continued, refresh, processing, intent, suspended }`, `enum WakeReason { launch, foreground, refresh, processing, continued, intent, notification, schedule }`, `struct HarnessSchedule` (constants of D3 and Doc13 s4.2: `refreshEarliest = 15 min`, `processingBacklogThreshold = 50`, `emptyDrainBackoffCap = 4 h`, `refillFloor = 3 s` safety margin before system deadline, `graceBudget = 25 s`), `struct ResidencyStatus { phase, lastDrainAt, lastDrainReport, backgroundRefreshAvailable: Bool, protectedDataAvailable: Bool }`.

File `ApprovalHooks.swift` (HiCore, WP0; closes an ownership gap, C32): `public protocol ApprovalDecisionObserver: Sendable { func approvalDecided(id: String, allow: Bool, scope: ApprovalRecord.Scope) async }`, `CommandHub.setApprovalObserver(_:)` (called from `decide`/`resolve`, `CommandHub.swift:242,249`), and `CommandHub.registerInbound(_ t: InboundTask, agentName: String) async` (creates the `TaskRecord(id: "in_"+ix)`, updates it from `InboundResult`). WP-B's `ApprovalBridge` implements the observer, WP-C wires it; neither edits `CommandHub.swift`.

File `Fakes.swift` (HiCore, public so DEBUG scenes and WP tests use them): `FakeNodeControl` (scripted status, peers, inbound injection), `FakeHarnessEngine` (scripted events). WP-C builds the whole runtime and UI against these before A and B land.

Extension in HiCore (WP0): `extension TaskRecord { public var isInbound: Bool { id.hasPrefix("in_") }; public var isHarnessInternal: Bool { id.hasPrefix("hrun_") } }`, `HiPaths.nodeDirectory()` and `HiPaths.harnessDirectory()` (same pattern as `vaultDirectory()`, `HiPaths.swift:29`, with `isExcludedFromBackup` and protection class).

### 1.5 Data stores and where they live

| Store | Path (Application Support unless noted) | Writer | Protection | Contents |
|---|---|---|---|---|
| `vault.sqlite` | existing `HiPaths.vaultDirectory()` | main app | as today | memories, tasks, approvals (unchanged schema) |
| `node.sqlite` | `ANetNode/node.sqlite` (WAL, `synchronous=FULL`) | `ANetNode` actor | `.completeUntilFirstUserAuthentication`, excluded from backup | below |
| `harness.sqlite` | `Harness/harness.sqlite` (WAL, `synchronous=FULL`) | `HarnessKernel` | same | `h_session, h_entry, h_run, h_tool_call, h_signal, h_wake, h_queue, h_redaction` exactly as Doc12 s4, s5.3, s6.1 |
| Keychain | service `chat.anet.hi.node`, default access group `JDE8LX3UR4.chat.anet.hi`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not synchronizable | `Keystore` | Keychain | seeds only (list below) |
| App Group `group.chat.anet.hi` | existing Spool | extensions + app | as today | unchanged; node and harness data are NOT stored here |
| `UserDefaults`/kv | Vault `kv` | app | | `harness.enabled`, `node.policy`, `node.hubURL`, `bg.remind`, `node.name` |

Keychain access groups: only the app's default group. No shared keychain group is added, because no extension may touch node keys. This keeps the entitlement file unchanged.

Keychain item names (`KeyName`): `node.install` (16 B random id, also stored in `kv.install_id`; section 1.5a), `rs` (32 B recovery seed), `k0` (consumed after rot 1, deleted), `k1` (until rot 2 is signed), `sign.current` (seed of the current identity key), `mbox` (CBOR `{0:"anet.mbox/1",1:epoch,2:seed}`, Doc10 s6.3), `epoch.<yyyymmdd>` (X25519 private key, 32 B, retained until `not_after + 15 d`), `holder.<capid>` (reserved, phase 2). Ed25519 is stored as 32-byte seeds (Doc10 s4.1). Secure Enclave is not used (P-256 only). Nothing is written to iCloud.

`node.sqlite` schema (WP-A owns exact DDL; table set is the contract):

```
kv(k PRIMARY KEY, v)                                  -- hub_url, hub_aid, hub_kel, notice, ts_floor.<hub>, enc_seq, after_id, policy
kel(seq PRIMARY KEY, event BLOB, sig BLOB, id TEXT)   -- own KEL
peer(aid PRIMARY KEY, name, role, pairing, kel BLOB, keyset BLOB, keyset_seq, added_at, last_seen_at)
inbox(hub_id INTEGER PRIMARY KEY, envelope BLOB, accepted_at, state, t_attempts, outcome, ack_handle BLOB, dack BLOB)
                                                      -- fetched | opened | decided | handed | acked   (2.6; `handed` = harness commit done)
replay(from_aid, mid BLOB, exp INTEGER, PRIMARY KEY(from_aid, mid))
interaction(ix PRIMARY KEY, peer_aid, role,            -- requester | provider
            task_id, state, request_cid, nonce, rsalt BLOB, review_pub BLOB, created_at, updated_at,
            handed_at, responded_kind)                  -- received -> responding -> responded; handed_at NULL = still owed to the kernel
message(ix, mid BLOB, dir, kind, body BLOB, ts, PRIMARY KEY(ix, mid, dir))
outbox(id INTEGER PRIMARY KEY AUTOINCREMENT, ix, to_aid, mid BLOB, envelope BLOB, ack_key BLOB, handle BLOB,
       rid BLOB, state, attempts, next_at, created_at)     -- idempotency: UNIQUE(ix, mid)
held(ix PRIMARY KEY, from_aid, inner BLOB, ack_key BLOB, arrival, created_at)  -- `approve` queue: the VERIFIED decoded inner, not the sealed envelope; <= 20 total, 3 per peer, 72 h TTL (Doc10 s10.1, section 2.6 item 2)
```

### 1.5a Key storage, consistency and loss (critique C8-C13)

1. Write is `SecItemAdd`, on `errSecDuplicateItem` `SecItemUpdate`. Never delete-then-add: the existing helper `Keychain.set` (`App/Sources/Settings.swift:92-102`) does `SecItemDelete` then `SecItemAdd`, and a kill between the two calls loses the item. For every key the order is generate -> write -> read back and compare -> only then sign or publish anything that names it (icp, rot 1, epoch keys, mailbox key). A crash leaves at worst an unused orphan item.
2. `errSecInteractionNotAllowed` (-25308) means "protected data unavailable" (before first unlock), not "missing". `Keystore.get` throws `KeystoreError.protectedDataUnavailable`; likewise a SQLite open failure while `UIApplication.isProtectedDataAvailable == false`. No code path may create a key or identity, recreate a schema, or delete a file in response to an error: creation is allowed only from the explicit rows of the table below. The failure this prevents is a locked-phone wake minting a fresh AID.
3. No `kSecAttrAccessControl` flags on node items (background wakes cannot prompt). Do not add the Data Protection capability or `com.apple.developer.default-data-protection = NSFileProtectionComplete`: it changes the default class of every new file and breaks locked wakes. Without it the default class is `completeUntilFirstUserAuthentication`. `NodeStore` and `HarnessStore` assert at open that the db, `-wal` and `-shm` files report that class through `URLResourceKey.fileProtectionKey` and repair with `setAttributes`.
4. Keychain items survive app deletion; Application Support does not. `NodeIdentity.check` runs at every `ANetNode` start:

| Keychain (`sign.current`, `rs`, `node.install`) | node.sqlite (own KEL, `kv.install_id`) | Result |
|---|---|---|
| absent | absent | fresh install: identity created lazily by `ownCard()`/`pair()` |
| present | absent | reinstall: the old AID cannot be resumed (its KEL and `enc_seq` are gone). Delete all `chat.anet.hi.node` items, tell the user once ("This phone has a new address"), create a new identity; peers must trust the new AID |
| absent | present | `NodeState.failed("identity_keys_missing")`; never regenerate under the same AID. Offer "Reset identity" (AlertDialog, destructive; wipes node.sqlite and items; new AID) |
| present | present, but `pub(sign.current)` is not the KEL tip key, or `kv.install_id != node.install`, or the `rs` commitment check fails | `identity_keys_mismatch`, same remedy |
| unreadable (-25308 or locked db) | any | `protectedDataUnavailable`: do nothing, retry after first unlock |

5. Backup and migration: both stores are excluded from backup and the Keychain class is `ThisDeviceOnly`, so a restore or new phone yields a NEW identity, never a clone (two devices with the same seeds fork the KEL and split one mailbox between two pollers). This is intended and the copy says "the address does not move to a new phone"; the computer must trust the new AID. Moving an identity (export `rs` as a phrase, refetch the KEL from the hub) is a follow-up. Until then `rs` has no consumer except `RecoverySeed.derive` for rot 2 (Doc10 s4.4).
6. Hygiene: seeds are `Data`, which cannot be reliably zeroed (CryptoKit keys are opaque); keep them in memory only for the call that needs them (`Signer` reads per signing batch), never log or interpolate a key, `os_log` with `.private`, never put key bytes in `DrainReport.errors`, the `h_` journal or a crash breadcrumb.
7. Tests: `KeychainKeystore` cannot run under `swift test` on the Mac (unsigned SPM test runner, -34018 with the data-protection keychain). Its tests (add-or-update atomicity, read-back, query of accessibility class and `kSecAttrSynchronizable == false`, -25308 mapping through an injected `SecItem` shim) live in `ANetHiTests` (app-hosted, simulator). `NodeIdentity.check` is a pure function over two protocols, tested with `MemoryKeystore` in `ANetNodeTests`.

### 1.6 Licence and attribution

Ported files (CoreDet, KEL, seal, relayauth, ...) are derivatives of ANetCore. Each begins with `// Port of ANetCore <path> (v0.16.2). ANet Open Source License, (c) 2026 Agent Network Research.`
`LicencesDrawer` (`App/Sources/Pages/Drawers.swift`) gets one row "ANet protocol (ANetCore) / ANet Open Source License" (WP-C; the "ANet logo" clause applies to hub/CLI UIs, not here, `CORE:LICENSE` clause 1b).

### 1.7 CryptoKit gaps and byte hygiene (critique C14-C19)

Doc10 s12 maps primitives one to one. What it leaves open, each gated by a test in WP-A A0/A1:

1. X25519 low-order or all-zero output: RFC 9180 section 7.1.4 requires rejecting an all-zero DH result. Check the bytes ourselves instead of relying on CryptoKit, and add a vector with a low-order `enc` (Go side `crypto/ecdh` refuses it; `CORE:seal/envelope.go` open path returns an error): Swift must refuse too.
2. HPKE needs the PRK of `LabeledExtract` as bytes: use `HKDF<SHA256>.extract(inputKeyMaterial:salt:)` and `expand(pseudoRandomKey:info:outputByteCount:)`, not `deriveKey`, which fuses both. `deriveKey` is right only for dirbox and recovery seeds (RFC 5869, stated salt). Unit-test with the RFC 5869 vectors, including the empty-salt case.
3. Ed25519: CryptoKit verification (BoringSSL) can accept encodings Go's `crypto/ed25519` rejects, or the reverse (non-canonical R or A, small-order A; ANetCore has its own `CORE:identity/smallorder.go:11-50`). Our gates (`SmallOrder.isSmallOrder`, `S < L` on the signature bytes, exact lengths) run before CryptoKit and are covered by the KEL-2N counterexamples; the other direction (Go accepts everything Swift signs) is what `cross-check.sh` proves. `Curve25519.Signing.PublicKey(rawRepresentation:)` throws on malformed keys: map to `WireError`, no `try!`.
4. `Data` slices keep the parent's indices: `slice[0]` is the classic cross-language byte bug. `ANetWire` internals use `[UInt8]`; `Data` crosses the module boundary only rebased (`Data(slice)`); `CBORItem` raw slices are `[UInt8]` copies. `check-deps.sh` fails on `Data` subscripts with a literal index inside `ANetWire` (grep rule).
5. Randomness: production `RandomSource` is `SystemRandomNumberGenerator` (arc4random); tests inject a deterministic source; `ANetWire` never calls a random API directly (grep rule).
6. Time: `MonoClock` is `max(NodeClock wall time, ts_floor + 1)` with the floor persisted before the request is sent (Doc11 s4.2); it does not use `ProcessInfo.systemUptime` (a required-reason API for the privacy manifest, section 4.3, and not monotone across reboot).
7. CPU: `RegPow.solve` is foreground only, checks `Task.isCancelled`, and in a debug build is 10-50x slower: its 22-bit test runs with `swift test -c release` (section 7.8).

---

## 2. Protocol subset for v1

All byte layouts live in Doc10 and are not repeated; this table is the scope decision. "Doc10 sX" is the byte-level reference, "Vector" the test that proves it (section 7.1).

### 2.1 In v1

| Capability | Doc10 / Doc11 reference | Key source | Vector or oracle |
|---|---|---|---|
| CoreDet-CBOR strict encode/decode, canonical check, raw slices | Doc10 s3.1 | `CORE:coredet/coredet.go:84,124`, `CORE:coredet/null.go` | `anetvec coredet` (22 + 10 cases) |
| Base32 AID/CID, strict base64url | Doc10 s3.2-3.3 | `CORE:identity/aid.go:12-33`, `CORE:anetcid/cid.go:21,36` | VEC_AET_CID_1, VEC_CID_RAW_1 |
| KEL v2: icp + witness rot, replay, merge | Doc10 s4.2-4.4 | `CORE:identity/identity.go:238-440`, `controller.go:257,507` | KEL-2A, KEL-2B, KEL-2N, VEC_SUITE_IDENTITY_1 |
| Recovery-seed derivation (no recovery file) | Doc10 s4.4 | `CORE:identity/recovery.go:200-232` | RECOVERY-1 |
| Witness notice verify (6 h max age) | Doc10 s5.5 | `CORE:identity/notice.go:27-225` | KSN-1 (42 cases) |
| Enc key set + epoch ring (today + 14), mailbox key | Doc10 s6 | `CORE:seal/enckeys.go:19-380`, `limits.go:19-28` | ENCKEYS-2 |
| Hub join: `/hub/identity` pin, `/register` check_only, regpow if asked, `/agents/{aid}/keys` | Doc10 s5.1-5.3, Doc11 s3.1-3.2 | `NODE:internal/daemon/hubjoin.go:900`, `HUB:internal/aghub/server.go:537-720` | REGPOW-1, WIRE3-* shapes, interop I1 |
| relayauth v2 (actions `register keys session poll ack`), monotone ts, `ts_stale` retry | Doc10 s5.4, Doc11 s4 | `CORE:relayauth/relayauth.go:33-160`, `monoclock.go:31-73` | RELAYAUTH-3, `anetvec relayauth` |
| Session key + MAC, first-contact send (access kind 0) | Doc10 s8.1-8.2 | `CORE:relayauth/session.go:57-235` | SESSION-1 |
| Directory bucket lookup (dirbox) | Doc10 s8.3 | `CORE:dirbox/dirbox.go:174-295` | DIR-1, `anetvec dir` |
| Seal/open, layer 1 only, Padme, HPKE suite 1 (hand-rolled) | Doc10 s7 | `CORE:seal/envelope.go:20-922`, `fields.go:138-295` | rfc9180-a2-1, SEALED-2A, 2C, `sealto`/`openenv` |
| Delivery token (dack) + `/relay/ack` + `/relay/status` | Doc10 s8.4 | `CORE:seal/dack.go:14-215` | DACK-1 |
| Poll with cursor, held rows, persist-then-ack | Doc11 s5.4-5.5 | `HUB:internal/aghub/relay.go:499`, `NODE:internal/daemon/relay.go:80-250` | interop I4, I6 |
| Bodies `anet.delegate/1`, `message/1`, `status/1`, `result/1` | Doc10 s9.1 | `CORE:delegation/delegation.go:56-83` | DELEGATE-3, CHATMSG-3, RESULT-3, VEC_STATUS_1 |
| TaskDoc subset (id, intent, contexts) + 3 binding contexts, request CID | Doc10 s9.2-9.3 | `CORE:tsir/taskdoc.go:129-165`, `CORE:delegation/binding.go:18-143` | TASKDOC-3 |
| Receipts: produce (provider) and verify (requester) | Doc10 s9.4 | `CORE:evidence/evidence.go:166-260` | EV2-1 |
| Inbound policy `closed`/`approve`, peer lists, refusal notes | Doc10 s10.1, s10.3 | `NODE:internal/daemon/inbound.go:5-135` | interop I5 |
| Replay table `(from, mid)`, redelivery idempotence | Doc10 s7.7 step 8.5 | `NODE:internal/daemon/receive.go:5-30` | interop I6 |

### 2.2 Deferred (listed so nobody builds them by accident; each has a refusal rule)

| Deferred | Behaviour in v1 |
|---|---|
| Payments (x402, `x402.payment.*` metadata, VEC_PAYMENT_*) | priced task refused with registered reason `not_accepting` (Doc10 s9.6) |
| MCP serving, `anet.card.get/1`, AgentCard publish (JCS/JWS) | card never published; phone listed only through directory entry; a card request is dropped. Phase 2 per Doc10 s9.7, s16 P4 |
| Capabilities and grants (access kind 1, `/mailbox/revoke`) | never issued; received grants ignored (CORE-K4, Doc10 s10.4). First-contact bucket 30/min is enough for pairing |
| Interaction keys, layer 2, stream previews, `rk` | never announced; preview frames refused (Doc10 s7.7 step 4a, R13) |
| Recovery file (Argon2id, XChaCha20), restore on a new phone | `rs` can be exported as a phrase in a later PR; no UI in v1 |
| Federation, P2P, ANetLink, liability tree, supply epochs, reviews, org/blackboard | not ported |
| Hub push / APNs wake | Doc13 s6, follow-up PR; needs ANetCore action `push` (Doc11 s7.2) |
| Planned key rotation UI, emergency rot | `Identity.rotate` is implemented and tested (needed for `keys_rollback` recovery tests) but has no UI |
| TaskDoc predicates, scope clauses, thresholds, floats | a delegate carrying them is refused `bad_request` |
| Second hub / multi-hub | one hub per node (`kv.hub_url`); `forgetHub()` then `configureHub` switches |
| Background URLSession transport (Doc12 R2, Doc13 s2.4) | not in this PR |

### 2.3 Provider behaviour (the phone serves tasks)

The phone must produce a valid result for every inbound `anet.delegate/1` it accepts, or the Go requester shows `receipt_mismatch` (Doc10 R9).
`TaskEngine.respond(ix, .done(text))` builds exactly Doc10 s9.4: transcript JSON `{"v":2,"nonce":<anet.nonce>,"messages":[{"from":"requester","body":goal},{"from":"provider","body":text}]}`,
`ReceiptBody{ix_commit, requester_commit, review_key, provider, request_cid, result_cid, completed_day}`, `ResultResp{1:"done",2:transcript,3:receipt,6:{1:"text",2:text,9:msg_id}}`.
`.failed` -> `anet.result/1 status failed` (no receipt). `.rejected` -> `anet.status/1 rejected` with `anet.reason`. `.needsInput` is NOT sent in v1 (critique C7): the answer would arrive as an `anet.message/1` inside the interaction, and v1 does not route follow-ups to the kernel (2.6 item 9), so an `input-required` task would hang until the sender gives up. Peer-origin runs therefore get a tool set without `ask`; if the model produces one anyway the run ends `failed("needs_input")` and the requester gets `anet.result/1 failed`.
While a run is working, `anet.status/1 working` is sent once (not per token). Replies are sealed to the requester's verified key set, access kind 0.

### 2.4 Requester behaviour (the phone sends tasks)

`NodeANetClient.submit(TaskSubmission)` -> `SendPipeline` per Doc10 s11.3 with `ix = random 16 bytes base32`, `mid = random 16`, fresh nonce/rsalt/review key (private half discarded in v1, `review_pub` stored). `exp = ts + 14 d`.
`TaskSubmission.taskID` is stored in `interaction.task_id`; submitting the same `taskID` twice returns the same `RemoteTaskID` and sends nothing (this makes `send_task` idempotent at the app layer; whether the *network* dedupes is irrelevant because the outbox row is UNIQUE(ix, mid)). This settles Doc12 R3 for `replay: safe` on `send_task`: the kernel marks `send_task` `.safe` only after interop test I6 is green; until then it stays `.never` (flag `HarnessSettings.sendTaskReplaySafe`, default false).
Result checking (Doc10 s9.4): reply equals last provider transcript entry, signer == receipt.provider == to, three commitments, `request_cid`, `result_cid`, `completed_day` window. Failure -> text shown marked unverified, never silently verified.

Send outcomes (critique C6; the retry rule "retry same bytes" alone is wrong for several answers). `Outbox` transitions, sources `Doc11 s3.4` and `HUB:internal/aghub/wire3/reasons.go:100-212`:

| Hub answer | Outbox action |
|---|---|
| `200 queued` / `duplicate` | `sent`, keep `rid`+`handle` for `/relay/status`; `duplicate` after a timeout means the earlier attempt landed |
| timeout or connection loss after the body was written | outcome unknown: retry the SAME bytes (`duplicate` resolves it) |
| `401 session_invalid` | open a new session, retry once (`NODE:internal/daemon/relay_send.go:108-123`) |
| `401 unauthorized` with `ts_stale` | re-sign with a fresh `ts`, retry once; a second failure runs the clock check (`clockSkew`) |
| `403 access_invalid` | one new session then `failed("access_invalid")` |
| `409 kid_stale` | refetch the recipient key set, RE-SEAL (same `ix`/`mid`, new bytes), at most 2 times |
| `429 rate_limited`, `strangers_busy` | wait `Retry-After` (cap 1 h); not counted as an attempt |
| `429 redelivery_limited` | the same digest was sent 3 times in 24 h (`HUB:internal/aghub/limits.go:293-296`): stop re-sending those bytes until `Retry-After`; UI shows waiting, never failed |
| `5xx`, `502 home_unreachable` | backoff 5/30/120 s, same bytes |
| `507 mailbox_full` | delivery `refused("mailbox_full")`, retry after 1 h |
| `404 recipient_unknown` | `failed("recipient_unknown")` (peer not on this hub; ask for the `hub` field of the invite) |
| `413`, `400 bad_envelope` | `failed` |
| `400 expired` / `bad_exp` | re-seal with fresh `ts`/`exp` if the task is younger than 14 d, else `failed` |

An outbox row sealed more than 5 h ago and not yet sent is re-sealed before its next attempt (same `ix`, same `mid`, fresh notice): the receiver judges the carried notice against the hub's `accepted_at` with `NoticeMaxAge = 6 h` (`CORE:identity/notice.go:29-31,215`), so a notice that was fresh when sealed can be stale when finally accepted. The receiver's replay table keys on `(from, mid)`, so the re-seal cannot create a second task.

Event mapping (`EventMapper.swift`): `status working` -> `.step(taskID, V4Node "task.working", .running)`; `status input-required` -> `.step(..., text, .waiting)` (answering from the phone is deferred; the Go side answers on desktop);
`status rejected` -> `.failed(reason)` where reason is the `anet.reason` code; `status canceled` -> `.failed("canceled")`; `result done` verified -> memory item (provenance `agent_result`) then `.finished(taskID, resultMemoryID)`; unverified -> same with the unverified mark in `TaskStep`;
`result failed` -> `.failed`; dack note `not_accepting` -> `.delivery(taskID, .refused("not_accepting"))`; verified dack token -> `.delivery(taskID, .delivered)`; `queued` from `/relay/send` -> `.delivery(taskID, .handedToHub)`.

### 2.5 Hub and clock facts the node must honour (from Doc11, verified)

- Session configuration (critique C5, R5): both `URLSession`s are ephemeral, no cache, no cookies, `waitsForConnectivity = false`, `httpShouldUseHeuristics`-free, redirects refused in `willPerformHTTPRedirection`, `tlsMinimumSupportedProtocolVersion = .TLSv12`, request target taken from `URLComponents.percentEncodedPath`/`percentEncodedQuery`, body passed as `Data` exactly as hashed, `timeoutIntervalForRequest` bounded by the `Deadline` (2.6 item 7).
- Every request carries `X-ANet-Wire: 3`; `426` otherwise. No redirects. Two `URLSession`s: signed (`register keys session poll ack`) and anonymous (`/hub/identity`, `/directory:bucket`, `/relay/status`); `/relay/send` kind 0 goes on the signed one (Doc11 s2 table).
- Sign at send time; never persist a signed request (RC1, Doc11 s4.2). A retry re-signs with a new `ts`.
- Clock: derive offset from the HTTP `Date` header of the first hub call; `|offset| > 120 s` -> `NodeState.clockSkew`; a KEL event `ts` outside +-5 min of the hub is rebuilt with a fresh `ts` (Doc10 s4.4).
- Before the first send of a session, and whenever `lastNoticeAt` is older than 5 h, poll first (notice max age 6 h, Doc10 s5.5). This applies to every reply too: a result produced hours after the task arrived (long run, parked approval) re-polls before it is sealed. Refuse to send with no confirming notice (Doc10 s5.5 last paragraph).
- Republish the key set whenever the app wakes after more than 7 days without publishing, and always on join (Doc11 s8.4). The 14-day window and the 15-day private-key retention are shown to the user as "this phone can be offline for about 2 weeks" (section 4.4 copy).
- Peers' default sender-side give-up is 15 minutes (`no_response_after`, Doc11 s5.7). The pairing card tells the owner how to relax it (section 3.3).

### 2.6 Mailbox, ack and handoff rules (normative; critique C1-C4)

Sources: Doc11 s5.4-5.5; result classes `NODE:internal/daemon/receive.go:24-37`; hub ack `HUB:internal/aghub/relay.go:612-640`; held queue `NODE:internal/daemon/inbound.go:115-122`, `pending.go:10-25`.

1. State per hub row in `node.sqlite.inbox`: `fetched -> opened -> decided -> handed -> acked`.
   a. A poll page is persisted as `fetched` in one transaction before anything is processed.
   b. Each row is opened and verified (Doc10 s7.7 steps 1-9). Class A: one node.sqlite transaction writes the replay row, the interaction (`state=received`, `handed_at NULL`), the message, the dack token to use (tok(1)) and `inbox.state=decided`. Class P: the same transaction with tok(2) and note. Class T: row stays `fetched`, `t_attempts += 1`.
   c. Handoff: for a class A task, `InboundTaskSink.accept` awaits the durable `h_run` commit in `harness.sqlite` (requestID `"ix:"+ix`, idempotent); then `interaction.handed_at` is set and the row becomes `handed`. Rows that carry no task (status, message, result, hold, replay copy) go straight to `handed`.
   d. Ack: `handed` rows are acked in batches of at most 1000 with their `handle`+`dack`; HTTP 200 -> `acked`.
   e. The two SQLite files cannot share a transaction, so the order is fixed: harness commit, node mark, ack. Every crash window then ends as a redelivery or a re-offered handoff, never a loss: after `decided` and before the harness commit, the next wake re-calls `accept` for every `decided` task row (`HarnessEngine.submit` is idempotent by requestID); after the harness commit and before `handed`, the same path returns the existing run; after `handed` and before the ack, the hub redelivers, step 8.5 finds the replay row with `handed_at` set, and the row is acked again with the same token (tokens are deterministic from `ack_key`, `CORE:seal/dack.go:14-30`). A redelivered row whose `handed_at` is NULL is re-offered, never acked on the strength of the replay row alone. This is the difference from the Go node, which has one database.
   f. Result direction: `HarnessEvent.runEnded` -> `node.respond`; `interaction.state` goes `received -> responding -> responded`. After every `engine.recover()` the runtime asks `engine.outcome(for:)` for each id in `node.unrespondedInbound()` and responds, so a kill between `runEnded` and `respond` loses nothing. `mid` of a response is `SHA-256("anethi-resp/v1" 00 ix 00 kind)[0:16]` (deterministic), so a response sealed again after a crash carries the same `(from, mid)` and the receiver's replay table drops the copy.
2. `approve` policy: open and fully verify first, then hold the VERIFIED decoded inner plus `ack_key` and `arrival`, not the sealed envelope (a sealed envelope would tie the hold to epoch-key retention). The hold is the step-10 write, class A, so the row is acked with tok(1) once the hold row is committed (`receive.go:24-34`, `inbound.go:14`). On Allow, re-run time window, sender KEL (as of now) and signature under the CURRENT key state before creating the interaction, as the Go node does (`pending.go:15-20`). On Deny or expiry the requester gets `anet.status/1 rejected` with `anet.reason` `denied` or `pending_expired` (`pending.go:25`, `inbound.go:452`); a full queue answers note `pending_full` (`inbound.go:450`). Bounds 20 total / 3 per peer / 72 h (Go: 200 / 3 / 72 h, `inbound.go:118-120`; lower on a phone because the UI shows each one), at most 5 follow-up messages per held item (`inbound.go:122`).
3. Poll cursor: the first poll of every wake uses `after_id = 0`. `after_id` advances only inside one drain, to step past rows that are `fetched` but T (so they do not starve newer mail, `NODE:internal/daemon/relay.go:80-250`), and returns to 0 at the next drain, on `forgetHub`, and on every 5th poll. Polling deletes nothing and acked rows are gone, so a head poll returns only unfinished rows, and a persisted high cursor cannot hide new mail if a restored hub database restarted its AUTOINCREMENT ids (ids only grow within one database, `relay.go:612-640`). Rows are deduped by `hub_id` inside the transaction.
4. Page size: `limit` 100 in the foreground, 20 in refresh, intent and grace. A page can carry up to 48 MiB and the first row is returned even when larger (Doc11 s5.4), so memory is bounded by reading the response with `URLSession.bytes` into a capped buffer; on a memory warning stop and leave `more` true.
5. T is bounded: `t_attempts <= 20`, never beyond the envelope `exp` or `accepted_at + 14 d`; after that it becomes P (ack, tok(2) with note `key_state` if the first layer opened), so a poison row cannot hold a drain open forever. The usual T (witness notice not yet known) clears when the poll answer's `key_state_notice` is stored (`receive.go:24-34`).
6. Undecryptable rows (unknown `kid`, HPKE failure, including envelopes sealed to an epoch key already pruned past `not_after + 15 d`): no `ack_key` exists, so no token may be made (`receive.go:24-37`, ENG-V4). Ack WITHOUT handle or dack, count in `DrainReport.refused`, never retry. One-shot envelopes (outer key 8) are acked without a token.
7. Oversize: an inbound envelope above `MaxInboundEnvelope` (2 MiB, phone setting) is P with note `bad_request` after it opened (it must still be downloaded). Every hub request has `timeoutIntervalForRequest = min(15 s, deadline.remaining - 3 s)`; with under 4 s left no request starts. If the previous drain's ack request failed, the first act of the next drain is to retry it (ack is idempotent, unknown ids are skipped, Doc11 s5.5).
8. `ix` is chosen by the requester. A delegate whose `ix` exists for a different `from` is class P (`bad_request`; Go drops it as `not-peer`, `receive.go:82-100`); the harness requestID `"ix:"+ix` is formed only after that check; `peer_aid` is compared on every message of the interaction.
9. Inbound `anet.status/1 canceled` for a task we serve: `engine.abort(run)`, mark `responded`, send nothing. A follow-up `anet.message/1` on a served interaction is stored, class A, and not forwarded to the kernel in v1.

---

## 3. Pairing: making the phone reachable by the owner's own computer

### 3.1 Model

ANet has no owner-to-device authority object (Doc10 s10.2). Pairing is a mutual AID list: the computer's `peers.trust` contains the phone AID, the phone's PeerBook contains the computer AID with role `owner`.
The first peer added is `owner` (the "controller" in product language: the only peer whose tasks run untainted). Further peers are `trust`. `InboundPolicyMode` is `closed` by default; the Settings switch "Ask me about new senders" sets `approve`.
Seeds never move between devices; each device is its own AID.

### 3.2 Invite and card formats (replace the DEBUG `123456`)

```
Invite (computer -> phone):   anethi://pair?v=1&aid=<59>&hub=<pct-encoded https URL>[&hubaid=<59>][&n=<name>]&chk=<8 chars>
Own card (phone -> computer): anethi://peer?v=1&aid=<59>&hub=<pct-encoded URL>&hubaid=<59>&n=<phone name>&chk=<8 chars>
chk = first 5 bytes of SHA-256("anethi-pair/v1" 00 canonical query without chk), base32lower   (catches truncation and typos, not an attacker)
```

`PairInvite.parse` also accepts a bare 59-character AID (hub taken from the already configured hub) and the three-field manual form. Hub AID in the invite means the pin is checked, not learned (Doc10 R11); without it the hub is pinned trust-on-first-use and the UI says so.
`scripts/anet-invite.sh <aid> <hub-url> [hub-aid] [name]` (WP-A) prints an invite for a Go node (`anet status` gives AID and hub); the QR is produced by the owner with any QR tool, the phone only scans (`DataScannerViewController` or `AVCaptureMetadataOutput`, WP-C) or pastes.

### 3.2a Invite trust rules (critique C20-C22)

1. The invite names the future `owner`, the only peer whose tasks run untainted. It is the trust root; `chk` is a typo check, not authentication.
2. `anethi://` is a custom URL scheme (`CFBundleURLTypes`) that any web page or app can open. Opening a pair URL only prefills the pair drawer; it never pairs, never configures a hub and never starts a network call. No universal links.
3. Before `pair()` the drawer shows one confirmation step (one question): name, AID in groups of 5 with first and last group in bold, hub host, "pinned" or "not verified" (`pair.unverified`). Adding the first peer (`owner`) also requires `LAContext.evaluatePolicy(.deviceOwnerAuthentication)`, the same path as approvals. The copy tells the user to compare the address with `anet status` on the computer; that comparison is the only authentication there is. Pasting an invite received over chat is allowed on those terms.
4. `PairInvite.parse` rejects an `http` hub in Release (D4), a host that is neither a DNS name nor an IP literal, and never follows redirects.
5. A second `owner` cannot arrive through an invite; promotion and demotion are in Settings, behind device authentication.

### 3.3 Flow

```
Phone (Agents page / menu "Pair now")                          Computer (owner)
1. Pair drawer step 1: Paste or scan invite  ------------------ anet status  -> AID, hub URL;  scripts/anet-invite.sh
2. configureHub(invite.hub) if none; pair(invite):
     PeerBook.add(owner or trust, pairing = .invited)
     NodeStatus: pinHub -> probe -> register -> publishKeys     (hub closed: awaitingAdmission, show OwnCard.admitCommand)
3. Drawer step 2: "Waiting for your computer": shows OwnCard
     QR + copy of `anethi://peer?...`
     two commands, copyable:  `anet peers trust <phone AID>`      -------> run on the computer
                              (hub operator, if closed) `anet-hub admit <phone AID>`
     one note: `no_response_after` in the computer's config.json (15 m default) -> set "0" or "24h"
4. Hello probe: after join, node sends one anet.delegate/1 text "ANet Hi pairing check, no action needed" to the peer (access kind 0). On a Go node that already trusts the phone this is a real task: its handler may run (model cost, a row in its task list, possibly a reply). Sent once per pairing; "Check again" sends a NEW one, because the first was refused and is final (class P).
     /relay/status dack note not_accepting  -> pairing = .awaitingTrust  (UI: "Your computer has not accepted this phone yet", retry button)
     dack processed (1)                      -> pairing = .active          (UI: toast "Paired with <name>")
5. Done. Drawer closes; Agents page lists the computer (ANetClient.agents()).
```

The hello probe is the only task the phone sends on its own, and the drawer says what the computer will see (`pair.probe.note`). It is skipped when the owner taps "Skip check" (pairing stays `.invited` and becomes `.active` on the first inbound message from that AID).
Unpair: `removePeer` deletes the PeerBook row and the held rows; it does not tell the computer (UI copy says to run `anet peers untrust` there, Settings > Network).

### 3.4 UI replacement

`PairDrawer` in `App/Sources/Pages/Drawers.swift` loses `ShInputOTP` and the `123456` branch. New body: one `ShInput` ("Paste invite") + `ShButton(.outline)` "Scan" + footer `ShButton(.default)` "Pair"; step 2 as above (one thing at a time: step 2 replaces step 1 inside the same drawer via `blurFade`).
`DemoANetClient` is selected only by launch arg `-HiDemoAgent` / kv `demo_agent` in DEBUG (`CommandBootstrap.makeClient`, already so) and by the `pair-demo` debug scene; scenes `pair-error-shake` and gallery `V4GalleryScenes.swift:409` keep working with a fake invite string `anethi://pair?...&chk=bad`.
Strings in section 5.3 (`V4Node`).

### 3.5 Trust semantics once paired (Doc10 s10.3, Doc12 s10.4)

| Peer role | May send tasks | Run as | Tools |
|---|---|---|---|
| `owner` | yes | `HarnessInput.origin = .peer(aid, .owner)`, `tainted = false`, `trustCap = min(1, owner setting)` | all nine, gated by `PolicyEngine` and local approvals (Face ID path unchanged) |
| `trust` | yes | `tainted = true`, `trustCap = 1` | `memory_*` read tools only until the local user raises the grant; send/approval tools always park |
| `allow`, `deny` | allow: yes, deny: no | allow: as trust; deny: refused `denied` | |
| stranger | `closed`: refused `not_accepting`; `approve`: held, appears under Approvals as "New sender" (risk 1) | | |

No path raises trust by time passing; unattended runs never obtain approvals (Doc12 s10.4). The kernel never auto-approves from a peer's request.

---

## 4. Harness lifecycle (Doc13 s4, with the rulings of section 0.2)

### 4.1 Wake sources and what each does

All of them call one function: `HarnessRuntime.wake(reason:deadline:)`:

```
recover()                    // HarnessEngine.recover(): Doc12 s6.3; counts a restart only if quiesced == 0
node.drain(reason, deadline) // join if needed, poll pages (limit 100) until !more or deadline, persist, ack (Doc11 s5.5)
route InboundTask -> engine.submit(requestID "ix:"+ix, origin .peer, ...) + TaskRecord("in_"+ix)
engine.wake(reason, deadline) // run due turns while time remains; refuse a new provider request with < 10 s left in refresh (Doc13 s5)
flush outbox (node.drain does it); map HarnessEvent.runEnded -> node.respond(ix, ...)
schedule next: BGAppRefresh (15 min earliest, adaptive up to 4 h after 3 empty drains), BGProcessing if backlog > 50 or low-priority work, local notification floor for parked approvals and schedule_wake
```

| Phase (`HarnessPhase`) | Trigger | Max time | Notes |
|---|---|---|---|
| `foreground` | `scenePhase == .active` | unbounded | `PollLoop` per D3; engine runs freely |
| `grace` | `.background` only. `.inactive` does nothing: the Face ID prompt, Control Center and system alerts make the scene inactive while an approval or an LLM request is in flight | `min(25 s, backgroundTimeRemaining - 3 s)`, read at entry and again in the expiration handler (the 25 s is a guess, not a promise) | `beginBackgroundTask`: `engine.quiesce()`, flush outbox, ack, stop poll; end Live Activity if idle |
| `refresh` | `BGAppRefreshTask` `chat.anet.hi.harness.refresh` | ~30 s [unverified] | one bounded drain; local notification if mail was found and `bg.remind` is on |
| `processing` | `BGProcessingTask` `chat.anet.hi.harness.processing` | minutes | backlog, compaction, low-urgency runs |
| `continued` | user taps Run, then leaves the app: `BGContinuedProcessingTask` `chat.anet.hi.run.<runId>` | minutes, system decides | strategy `.queue`; progress = `HarnessEvent.progress`; never for mailbox drains (Doc13 s2.3) |
| `intent` | `DrainMailboxIntent` (Shortcuts, Action button) | ~30 s [unverified] | `openAppWhenRun = false`, main target only |
| `suspended` | OS | none | nothing runs |

Forbidden (Doc13 s3, lint rule `scripts/lint-bg.sh`: fails on `AVAudioSession`-keepalive patterns, `beginBackgroundTask` in a loop, any new `UIBackgroundModes` value other than `fetch` and `processing`): silent audio, fake VoIP, location keep-alive, chained background tasks, permanent `BGContinuedProcessingTask`.
`audio` stays only for recording; `project.yml` gets the comment `# audio: recording only; never keep-alive`.

Rules carried over: only the foreground has a poll loop; every wake begins with `recover()` and ends by scheduling the next wake; budgets are enforced by us via `Deadline` (stop 3 s early); the `expirationHandler` runs on an arbitrary queue and must not await the main actor: it flips an atomic cancel flag on the `Deadline`, starts one `Task { await engine.quiesce() }` (the protocol method is `async`, so it cannot be called synchronously), calls `setTaskCompleted` exactly once through a guarded `finish()` shared with the normal path (a second call crashes), and marks continued runs `Paused`, never `Failed`;
unpaired or `harness.enabled == false` devices never schedule anything and never register a task (same rule as `LiveActivityBridge`).

### 4.1a Wake rules added by the critique (C23-C29)

1. Single flight: `HarnessRuntime.wake` is serialised by one `WakeCoordinator` actor. A BG refresh firing while the app is foreground, or an intent while a refresh runs, joins the in-flight drain (deadline = max of the two) instead of starting a second one; the `flock` on `Harness/harness.lock` remains only for a second process.
2. Join (PoW, `/register`, key publish) happens in the foreground only. A BG wake in state `notSetUp`, `joining` or `awaitingAdmission` does nothing but record it; Doc10 s13 forbids PoW in a BG task.
3. Scheduling: submit `BGAppRefreshTaskRequest` on every transition to `.background` and at the end of every wake, after `getPendingTaskRequests` shows none pending. `earliestBeginDate` is a hint only (Doc13 s2.1). `notPermitted`, `unavailable` and `tooManyPendingTaskRequests` are non-fatal and set `backgroundRefreshAvailable = false`; `UIApplication.backgroundRefreshStatus` and `ProcessInfo.isLowPowerModeEnabled` feed `bg.off` and the status line.
4. BackgroundTasks does not work on the iOS Simulator (Apple's testing guidance: use a device); `submit` fails there. `BackgroundTaskCoordinator` and `ContinuedRunController` treat that failure as "no background", never crash, and the DEBUG launch arg `-HiSimulateWake refresh|processing|continued|expire` calls the same handler functions the system would, so the logic is exercised on the simulator and on the device without lldb (section 7.4). Only the scheduling itself is device-only.
5. Notifications: the text is generic (count only, e.g. "2 messages are waiting"); never a peer name, task text or approval title, because the lock screen shows it. Permission is asked only when `bg.remind` is turned on.
6. Everything a wake touches needs protected data: first act of every wake is `isProtectedDataAvailable`; `false` -> record `ResidencyStatus.protectedDataAvailable = false`, schedule the next wake, return (1.5a item 2).
7. `BGTaskScheduler.register` for refresh and processing runs in `ANetHiApp.init` and so also on a cold launch started by an App Intent; the handlers must tolerate being invoked before the UI exists.

### 4.2 Resilience rules (what must hold under kill and suspension)

1. Ack only after the effect is durable in BOTH stores: `inbox.state = handed` (harness commit done), not merely `decided`. Order harness commit, node mark, ack; every crash window ends in redelivery or a re-offered handoff (section 2.6 item 1e; Doc11 s5.5, Doc10 s7.7 step 8.5). The first version of this rule acked on `decided` and could lose a task between the node and the kernel.
2. Every `toolCall` in a committed assistant message ends with exactly one `toolResult`, including after kill (Doc12 s2, s6.3). `send_task` is `.never` until interop I6 (section 2.4).
3. Persist `ts_floor` per hub and sign requests at send time; wrong device clock surfaces as `clockSkew` (Doc13 s10.5).
4. Epoch private keys are kept 15 days past `not_after`; key set republished on every join and after > 7 days idle (section 2.5).
5. Before first unlock after a reboot: `protectedDataAvailable == false`; the runtime does nothing and reports it; after first unlock the first wake proceeds (Doc13 s8 lock test). A locked-state read error is never interpreted as "missing" (section 1.5a item 2).

### 4.3 Project configuration (WP0, exact)

```yaml
UIBackgroundModes: [audio, screen-capture, fetch, processing]       # audio: recording only
BGTaskSchedulerPermittedIdentifiers: [chat.anet.hi.harness.refresh, chat.anet.hi.harness.processing, chat.anet.hi.run.*]
NSAppTransportSecurity: {NSAllowsLocalNetworking: true}              # D4
NSLocalNetworkUsageDescription: ANet Hi connects to the hub you choose, which can be on your own network.
NSCameraUsageDescription: <existing text> plus "and to scan a pairing code"   # QR scan reuses the camera permission; the old string only names captures
ITSAppUsesNonExemptEncryption: true     # owner decides, section 9.3 item 6; it must not be left undeclared
```
No GPU entitlement, no `aps-environment`, no `remote-notification`, no new App Group. `BackgroundTaskCoordinator` registers `refresh` and `processing` in `ANetHiApp.init` (before launch finishes); continued-run identifiers are registered when the user taps Run (Doc13 s2.3).
A SelfTest (`App/Sources/SelfTest.swift`, WP-C) asserts every identifier the code can submit matches an entry of `Bundle.main.infoDictionary["BGTaskSchedulerPermittedIdentifiers"]` as a glob (`chat.anet.hi.run.*` matches `chat.anet.hi.run.hrun_ab12`; Doc13 s8). Whether `BGTaskScheduler` honours the wildcard form on iOS 26 and 27 is [unverified] (Doc13 s2.3 cites WWDC25 session 227): the device checklist submits one continued request and records the result; the fallback is one fixed identifier `chat.anet.hi.run.current` with the run id kept in our database.

Privacy manifest: the repo has no `PrivacyInfo.xcprivacy` (`find`), which App Store Connect has required since 2024 for apps that use required-reason APIs. WP0 adds `App/PrivacyInfo.xcprivacy`: `NSPrivacyTracking = false`; collected data types answered per section 9.3 item 6 (user content goes to the LLM provider); accessed-API categories limited to what a grep of `App` and `Packages` shows (expected: UserDefaults `CA92.1`; file timestamps and disk space only if used). The harness adds no new category (`MonoClock` avoids `systemUptime`, section 1.7).

### 4.4 Honest copy (English default; zh-Hans mirrored; all in `V4Node.xcstrings`; no emoji; en without `!`)

Words never used in UI: "always running", "24/7", "instant", "real-time", "resident", "live connection". Copy never says "sent" for anything not delivered (lint P9).

| Key | en | zh-Hans |
|---|---|---|
| `bg.title` | Background | 后台 |
| `bg.body` | ANet Hi checks your mailbox when iOS lets it, and every time you open the app. iOS decides when, usually every few hours, and not at all if you force-quit the app. Nothing is lost while it waits: messages stay on the network for up to 14 days. | ANet Hi 会在 iOS 允许时、以及你每次打开 App 时检查信箱。具体时间由 iOS 决定，通常相隔数小时；如果你在后台划掉了 App，则不会检查。等待期间消息不会丢，会在网络上保留最长 14 天。 |
| `bg.checked` | Last checked %@ | 上次检查 %@ |
| `bg.checking` | Checking now | 正在检查 |
| `bg.never` | Not checked yet | 还没有检查过 |
| `bg.off` | Paused: Background App Refresh is off | 已暂停：后台 App 刷新已关闭 |
| `bg.openSettings` | Open iOS Settings | 打开 iOS 设置 |
| `bg.unlock` | After a restart, background checks start once you've unlocked your phone. | 重启之后，要解锁一次手机，后台检查才会开始。 |
| `bg.locked` | Waiting for your first unlock after restart | 重启后等待第一次解锁 |
| `bg.remind` | Remind me about waiting messages | 有等待处理的消息时提醒我 |
| `bg.run.caption` | Keeps going for a few minutes if you leave the app. iOS shows progress and lets you stop it. | 离开 App 后会再继续几分钟。iOS 会显示进度，你也可以随时停止。 |
| `bg.run.paused` | Paused by iOS. Tap to continue. | iOS 暂停了它，点一下继续。 |
| `bg.quiet` | People who message you may see you as quiet when your phone hasn't checked in for an hour. They can still send; it will wait. | 手机超过一小时没有检查信箱时，给你发消息的人会看到你「安静」。他们仍然可以发，消息会等着。 |
| `bg.giveup` | A computer that sends you a task may give up after 15 minutes if this phone hasn't checked in. | 如果手机 15 分钟内没有检查信箱，发任务给你的电脑可能会放弃等待。 |
| `bg.offline` | This phone can be away from the network for about 2 weeks. After that, others can't reach it until you open the app. | 这台手机离开网络约 2 周后，别人就联系不上它了，打开 App 后恢复。 |
| `bg.shortcut` | Want it more often? In Shortcuts, run "Check ANet mailbox" when your phone is charging. | 想更频繁一些？在「快捷指令」里设置：充电时运行「检查 ANet 信箱」。 |

---

## 5. UI surfaces touched (ux-v4 spec + ICON-STD v1; WP-C, after Track UI is on main)

Rules: Sh* only; Lucide via `Icon`/`MorphIcon` with sizes 12/16/20/24 (section 10.3); one thing at a time (no new tab, no banner); transitions.dev motion only through `Motion.td`; strings only through `V4.node(...)` (new table, WP0).

### 5.1 Agents page (`App/Sources/Pages/AgentsPage.swift`)

- First row, above paired agents: "This phone" `ShItem` (`ShItemMedia` icon `smartphone`, 16) with `ShDot` state (neutral = not set up, `brand` only for `ready`), title = `node.title`, description = state sentence (`node.state.*`) + `bg.checked`. Tap opens the Node drawer (`-HiDrawer node`).
- Agent rows come from `ANetClient.agents()` (real peers), unchanged layout; trust T0-T3 drawer unchanged. Empty state copy unchanged.
- Node drawer (`NodeDrawer`, new, in `App/Sources/Pages/NodeDrawer.swift`): `ShDrawerHeader`; fields via `ShField`: Address (AID, monospaced, copy button `iconSm` with `copy->check` morph), Hub (host only, tap -> Hub drawer), Last checked, Keys valid through; below, the `OwnCard` QR (monochrome, `foreground` modules) and the two copyable commands of 3.3; footer `ShButton(.outline)` "Check now" (`drain(.manual)`), destructive row "Forget hub" (AlertDialog, `destructive` token, `forgetHub()`).
- State sentences: `node.state.none` "Not set up", `node.state.joining` "Joining the hub", `node.state.admit` "Waiting for the hub operator to admit this phone", `node.state.ready` "On the network", `node.state.offline` "Can't reach the hub", `node.state.clock` "This phone's clock is off by %lld min".

### 5.2 Settings > Network (`App/Sources/Pages/AppSettingsPage.swift`, group `settings.network`)

Rows in this order: Hub address (`ShItem` -> `HubDrawer` with one `ShInput`, validation `node.hub.invalid` from `HubURLPolicy`), "Ask me about new senders" (`ShSwitch`, `setPolicy`), Background (`ShItem` -> Background section below as a drawer, not a new group), "Forget hub" is NOT here (Agents page owns it).
Background drawer: `bg.title` header, `bg.body` paragraph, live status line (`ResidencyStatus`), `bg.remind` switch, `bg.openSettings` button when Background App Refresh is off, `bg.unlock`, `bg.shortcut`, `bg.giveup`, `bg.offline`, `bg.quiet`. Section order is the same as copy order; no boxes inside the drawer (lesson F12 of Doc15).
The existing `set.network.d` ("Pair now" entry) remains the entry for unpaired phones.

### 5.3 Pairing drawer: section 3.4. Keys: `pair.title`, `pair.desc`, `pair.paste` ("Paste invite" / 粘贴邀请), `pair.scan` ("Scan" / 扫描), `pair.invalid` ("That invite can't be read." / 这个邀请读不出来。), `pair.wait` ("Waiting for your computer" / 正在等你的电脑), `pair.cmd.trust` ("On your computer, run" / 在电脑上运行), `pair.cmd.admit` ("If the hub is closed, its operator runs" / 如果 Hub 是封闭的，请管理员运行), `pair.notyet` ("Your computer has not accepted this phone yet." / 电脑还没有接受这台手机。), `pair.retry` ("Check again" / 再检查一次), `pair.ok` ("Paired with %@" / 已与 %@ 配对), `pair.skip` ("Skip check" / 跳过检查), `pair.unverified` ("The hub's identity was not checked." / 没有核对 Hub 的身份。), `pair.confirm` ("Make %@ your controller?" / 让 %@ 成为你的控制端？), `pair.compare` ("Check that this address matches the one on your computer." / 请核对此地址与电脑上显示的一致。), `pair.probe.note` ("Your computer will see one short task named 'ANet Hi pairing check'." / 你的电脑会看到一个名为「ANet Hi 配对检查」的短任务。), `node.identity.new` ("This phone has a new address." / 这台手机有了新地址。), `node.identity.reset` ("Reset identity" / 重置身份), `node.identity.lost` ("This phone's keys are missing. Reset the identity to continue." / 这台手机的密钥丢失，重置身份后才能继续。).

### 5.4 Tasks and Approvals wired to real events (`TasksPage.swift`, `ApprovalsPage.swift`, `CommandHub.swift` host side only)

- Outbound: `CommandHub.submit` -> `NodeANetClient.submit`; row state from `ANetEvent`: `.delivery(.handedToHub)` -> "Handed to the network" (`task.handed`), `.delivered` -> "Delivered" (`task.delivered`), `.refused("not_accepting")` -> `pair.notyet`. Queued-while-unpaired copy is unchanged (P9).
- Inbound: `CommandHub.registerInbound` (WP0 hook) creates `TaskRecord(id: "in_"+ix, title: text.prefix(80), agent: peerName, state: .running)`; Tasks row prefix "From <agent>" (`task.from`); finishes with `.done`/`.failed` from `HarnessEvent.runEnded`. Hidden `hrun_` pseudo-tasks are filtered by `isHarnessInternal`.
- Approvals: `request_approval` and gated tool calls produce `ApprovalRecord` with `taskID = "hrun_<runId>"`; `CommandHub.resolve/decide` notifies the `ApprovalDecisionObserver` hook that WP0 adds (section 1.4, `ApprovalHooks.swift`); WP-B's `ApprovalBridge` implements it and calls `HarnessEngine.deliverApproval`, WP-C wires it in `CommandBootstrap`. Nobody edits `CommandHub.swift` after WP0. New-sender holds (`approve` policy) appear as an approval "New sender" with scope `once`; Allow adds the peer as `allow` and processes the held envelope.
- Live Activity: `LiveActivityBridge` suppressed while a continued task owns the run (Doc13 s2.6); one `HarnessActivity` for parked approvals.
- Stage: no new occupant type. An inbound task result or a parked approval reuses the existing approval/answer occupants through `StageArbiter` (no change to ranks).

### 5.5 Debug scenes (for screenshots; `App/Sources/Debug/V4NodeScenes.swift`)

`node-drawer`, `node-drawer-awaiting`, `pair-invite`, `pair-waiting`, `pair-notyet`, `bg-drawer`, `bg-drawer-off`, `agents-node`, `tasks-inbound`, `approval-new-sender`; fixtures use `FakeNodeControl` and `FakeHarnessEngine`; launch args follow `docs/design/ux-v4/20-contract.md` s3 (`-HiDrawer node|hub|bg|pair`). Screenshots en+zh, light+dark, 428 pt and 375 pt widths.

### 5.6 Copy checks

`scripts/lint-copy.sh` is extended by WP0: `V4NAMES = ("V4Home","V4Menu","V4Pages","V4Node")`, en+zh for every key, equal placeholder counts, no `!` in en, no emoji, P9 key list gains `task.handed`, `task.delivered`, `pair.notyet`. Imperative-start words (`Tap`, `Use`, ...) are avoided; the one allowed button label list gains `pair.scan`, `pair.paste`.

---

## 6. Kernel (pi port) scope in this PR

The kernel is specified in Doc12; this section only fixes what is in and out and the acceptance tests. Build order is Doc12 s15.

In: `HiAgentCore` (messages, events, loop, `Agent` actor, tools, JSON schema validator, `FauxProvider`); `SessionStore` (SQLite journal, branch, compaction, JSONL import/export); durable layer (`DurableTool`, `Recovery`, `SignalStore`, `WakeScheduler`, `RunInbox`, restart budget with `quiesced`); `PolicyEngine` wired to `CommandHub`/`TrustLevel`; `RedactingRequestGuard` + `Privacy.swift` additions (restore init, snapshot, known-originals-first, finding callback, Doc12 s8.2); `DeepSeekProvider` (tool calling, `reasoning_content` replay, `include_usage`); nine Hi tools; compaction with the phone budget (64k working budget, 8k reserve, 12k keep; guesses, kept in `HarnessSettings`).
Out: pi `proxy.ts`, extensions system, coding tools, other providers, task graph/codemode/MCP/subagents of pi-durable, background URLSession transport, routing `HiBrain` through the harness (Doc12 s15 step 8).

Interfaces with the rest: input through `HarnessEngine.submit`; peer results back through `HarnessEvent.runEnded`; effects only through `CommandHub` (`create_task`, `send_task`, approvals) and `Vault` (memory tools); no ANetKit import.
`send_task` calls `CommandHub.submit(draft)` -> `ANetClient.submit`; `replay` is `.never` until `HarnessSettings.sendTaskReplaySafe` (section 2.4).
`ChatClient.endpoint` becomes `public` (one-line change, `HiLLM/ChatClient.swift`, owned by WP-B for this line only). Existing `ChatClient.complete/stream` and `HiBrain` keep working untouched (Doc12 s11).
R5 probe first: WP-B runs one live DeepSeek tool-call probe on the dev box with the existing key plumbing (read from the environment, never printed) and records field names for cache usage and mid-conversation system acceptance in `docs/design/harness/12a-deepseek-probe.md` before writing `DeepSeekProvider`.

---

## 7. Verification

### 7.1 Swift unit tests against ANetCore golden vectors (WP-A)

Vector files are copied by `scripts/sync-vectors.sh` (WP-A) from `/data/projs/anet-ref/ANetCore` into `Packages/ANetKit/Tests/ANetWireTests/Vectors/` and committed, with `Vectors/VERSION` = tag `v0.16.2` + sha256 of each file; the test `VectorsVersionTests` fails if a file hash changes (Doc10 R7). The reference tree is only read.

| Test file (`Tests/ANetWireTests/`) | Vector files | Must reproduce or refuse |
|---|---|---|
| `CoreDetTests` | generated `coredet.json` (`anetvec coredet`) | 22 canonical encodings, 10 refusals (non-shortest, indefinite, unsorted, duplicate, tag, null, undefined, trailing byte, bad UTF-8) |
| `IdentifierTests` | `golden/testdata/index.json` entries VEC_AET_CID_1, VEC_CID_RAW_1 (transcribed from `CORE:golden/wire_test.go`) | AID/CID bytes, base32 spare-bit strictness |
| `KELTests` | `vec-kel-2a.json`, `vec-kel-2b.json`, `vec-kel-2n.json`, `vec-recovery-1.json`, `anetvec identity` | preimages, ids, signatures; every 2N counterexample refused with the listed reason; `VEC_SUITE_IDENTITY_1` AIDs |
| `NoticeTests` | `vec-ksn-1.json` | 42 cases, each verification step |
| `EncKeyTests` | `vec-enckeys-2.json` | day 0/14/15 sets, missing mbox, `SelectKey` |
| `HPKETests` | `rfc9180-a2-1.json`, `anetvec hpke` | seq-0 encryption and three exports byte-exact (hand-rolled provider with injected ephemeral key); CryptoKit cross-check if available |
| `SealTests` | `vec-sealed-2a.json`, `vec-sealed-2c.json`, `vec-sealed-2b.json` (assert layer-2 refusal), `vec-sealed-preview-1.json` (assert refusal) | info bytes, inner CBOR, preimage with keys 33/34 null, pad length, `enc`, sealed bytes, `a10100`; open recovers inner and verifies |
| `PadmeTests` | `anetvec padme -n 1..70000` | table equality |
| `DAckTests` | `vec-dack-1.json` | `ack_key`, handle, tok(1), tok(2), notes with fixed nonce, `VerifyDAck` negatives |
| `RelayAuthTests` | `RELAYAUTH-3` values via `anetvec relayauth`; `vec-session-1.json` | preimage string, body hash, signature verify, `%2F`/`%25` escaping, MAC input/output, `key_delivery_refused` (7), `mac_refused` (13) |
| `DirBoxTests` | `vec-dir-1.json`, `anetvec dir` | h, K, box under fixed nonce, 16 wrong-AID refusals |
| `RegPowTests` | `vec-regpow-1.json` | seed derivation, 22- and 21-bit nonces, 7 negatives; slow 22-bit test tagged `.timeLimit` |
| `BodiesTests` | generated `delegate.json`, `result.json` (new `anetvec` subcommands), DELEGATE-3, CHATMSG-3, RESULT-3, VEC_STATUS_1 | body encodings, retired keys refused |
| `TaskDocTests`, `ReceiptTests` | TASKDOC-3, `vec-ev2-1.json` | three binding contexts, request CID, ReceiptBody/Wire, NUL cases |

Gate (Doc10 s14.2): L0 (codec) + L1 (vectors) green, then L2 (Go cross), then L3 (interop).

### 7.2 Go-generated cross vectors (WP-A extends `tools/anetvec`)

Existing subcommands (built, `go vet` + `go test` pass per Doc10 s14.3): `identity coredet relayauth pow dir session sealto openenv`. WP-A adds: `padme`, `enckeys`, `delegate`, `result` (TaskDoc + binding + DelegateReq; receipt both directions via `delegation.VerifyDelegateReqWithKEL` and `VerifyResultForRequest`), `hpke` (Go `crypto/hpke` derive-key-pair outputs), `kelmutate`.
Build and run: `cd tools/anetvec && GOPROXY=off /home/ink/.local/go/bin/go build -o $RIG/anetvec .` (never writes into `anet-ref`). `scripts/gen-vectors.sh` writes `Packages/ANetKit/Tests/ANetWireTests/Vectors/generated/*.json`; generated files are committed.
Both directions in Swift tests: Go -> Swift (decode/verify what Go emitted) and Swift -> Go (`ANetNodeTests/CrossTests` writes envelopes and bodies to `build/cross/*.hex`; `scripts/cross-check.sh` ships them to Linux and runs `anetvec openenv`/`verifydelegate`/`verifyresult`; exit status gates the WP).
pi goldens (WP-B): `tools/pi-golden/` (Node script, dev box only, never shipped or in CI) drives `PI:agent` with pi's faux provider through about 20 scripts (Doc12 s13.1) and writes `Packages/HiKit/Tests/HiAgentCoreTests/Goldens/*.json`. If `refs/pi` does not run with the installed Node 22, WP-B hand-writes the same scripts as expected-event JSON and records why in the PR notes.

### 7.3 Kernel tests with a scripted fake model (WP-B, `swift test` in `Packages/HiKit`)

`FauxProvider` takes a script `[FauxStep]` (`.text("..."), .toolCall(name,args), .error(...), .abort`). Required tests (Doc12 s13):

1. `AgentLoopGoldenTests`: events and session entries equal the pi goldens for text only, one tool call, two sequential calls, `length` truncation (all calls fail), abort during tool, steering mid-run, follow-up, `terminate` batch rule, compaction in `prepareNextTurn`.
2. `CrashInjectionTests` with `CrashPoint { afterUserCommit, midRequest, afterAssistantCommit, afterIntent, afterEffectBeforeResult, afterResultBeforeNextRequest, duringPark, afterSignalBeforeWake }`: "kill" = drop all in-memory state and reopen `harness.sqlite`; assert: `.safe` effects counted once through the idempotency key, `.never` tools get the interrupted error result, every toolCall has exactly one toolResult, transcript is a valid OpenAI message sequence, `restarts` increments only when `quiesced == 0`, five unclean restarts end the run `failed(restart_limit)`.
3. `ParkTests`: gate -> park -> `SignalStore.deliver` (duplicate, closed, expired == denied) -> resume re-runs the gate from the top.
4. `PolicyMatrixTests`: tools x T0..T3 x taint x `HiLock` x grant expiry -> `GateDecision`.
5. `PrivacyTests`: random transcripts with injected secrets never leave the guard (`verifyOutbound` on the serialized body); placeholders identical after restore; known-originals-first catches a value a detector missed earlier; `init(restoring:)` keeps counters (existing `HiCoreTests` unchanged and green).
6. `DeepSeekProviderTests` with a recorded SSE fixture: tool-call argument accumulation by index, `reasoning_content` replay, `argumentsError` on malformed JSON, finish-reason mapping, `include_usage`. The live round trip stays opt-in in `DeepSeekLiveTests.swift` (key from environment, never printed).
7. `ToolTests`: the nine tools against an in-memory `Vault`, schema validation failures return error results the model can read, memory tools never return asset paths.
8. `NoOutboundBypassTest`: greps `Sources/**` for `URLSession` and `.bytes(for:` outside `HiAgent/Provider`, `HiLLM/ChatClient.swift` and ANetKit (Doc12 R6).

### 7.4 Background task simulation (WP-C)

- Unit (app test target `ANetHiTests`): `BackgroundTaskCoordinator.performRefresh(deadline:)` and `HarnessRuntime.wake` are plain async functions; `HarnessRuntimeTests` (new `ANetHiTests` unit-test target in `project.yml`, WP0 declares, `scripts/mac.sh test app` runs `xcodebuild test` on the simulator) drive them with `FakeNodeControl` + `FakeHarnessEngine`: drain order, deadline stop (3 s early), expiration -> `quiesce()` called once, no schedule when unpaired, next-wake backoff after 3 empty drains, local notification only when `bg.remind` and mail found.
- BackgroundTasks is not available on the simulator (section 4.1a item 4), so the lldb recipe `e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"chat.anet.hi.harness.refresh"]` (and the `...ExpirationForTaskWithIdentifier:` variant, Doc13 s8) is device-only and needs an attached debugger, which this Linux -> ssh -> Mac loop cannot drive unattended. It stays a manual step for the owner. Automated coverage is the DEBUG launch arg `-HiSimulateWake <refresh|processing|continued|expire>` (WP-C) that invokes the same `performRefresh`/`expire` functions on the simulator or the device, plus the unit tests above; `harness-selftest` runs with it. Do not read a green simulator run as evidence that iOS will schedule anything.
- Debug scene `harness-selftest` (WP-C, DEBUG): runs `wake(.refresh)` against `FakeNodeControl` with 3 inbound tasks and a scripted faux model, prints `HARNESSTEST PASS`/`FAIL` lines greppable like `IMETEST` (Doc14 s5).
- SelfTest asserts BG identifiers match the plist (section 4.3).
- `scripts/lint-bg.sh` (WP0): forbidden patterns of 4.1.

### 7.5 Interop against a locally built hub and Go node (WP-A builds it, merge phase runs it)

Rig: `scripts/anet-rig.sh` (WP0 extracts verbatim from Doc11 s12; subcommands `build up down clean status aid admit allow send inbox thread reply stop-node start-node mailbox mac-install mac-hub-up mac-hub-down mac-tunnel-up mac-tunnel-down`).
It builds hub 0.3.3 and node 0.3.9 offline (`CGO_ENABLED=0 go build`, `GOPROXY=off`) into `$ANET_RIG_DIR` (default `/tmp/anet-rig`; never inside `anet-ref` or the repo), hub on `127.0.0.1:$HUB_PORT` (default 18088), closed admission, federation off.
Reaching the rig from the Mac: `anet-rig.sh mac-tunnel-up` (`ssh -R 127.0.0.1:18088:127.0.0.1:18088 mac`, one ssh process, rig-verified in Doc11 s10.4). Two workers use different `HUB_PORT`s and `ANET_RIG_DIR`s (WP-A 18088, merge phase 18089).
Mac discipline: no Go on the Mac, no `anet` daemons there, one ssh tunnel, builds serialized (the Mac ran out of processes once).

Driver: `scripts/interop.sh` (WP-A). It runs on Linux and executes the matrix below; Swift phases run on the Mac as separate `swift test --filter` invocations through `scripts/mac.sh sh`, sharing state in `$ANETHI_INTEROP_STATE` on the Mac (a `FileKeystore` and `node.sqlite` in a state dir, so a "phone restart" is a new process on the same state). Environment: `ANET_RIG_HUB_URL=http://127.0.0.1:18088`.
The Swift test target `ANetInteropTests` is skipped unless `ANET_RIG_HUB_URL` is set, so plain `swift test` stays offline.

| ID | Scenario | Pass criteria (Swift asserts + Go-side observation) |
|---|---|---|
| I1 | Join: pin hub, `check_only` -> `admission_required` -> `anet-rig.sh admit` -> register with witness rot -> keys published -> notice stored | `NodeState.ready`; hub `/stats.online_nodes` includes the phone; `GET /agents/{aid}/keys` returns our set; interop with `pow_required` via `anet-hub admission open` (22-bit solved in foreground) |
| I2 | Phone -> Go task: Go node B `allow` phone; phone submits; B replies `message` + `result` | `anet-rig.sh inbox b` shows the goal; phone receives status/result, receipt verified (`verified == true`), `delivery` event `.delivered` after `/relay/status` dack |
| I3 | Go -> phone task: phone `owner` = Go node A; A `delegate`s to phone; phone handler answers through `respond(.done)` | `anet-rig.sh thread a <ix>` shows the phone's reply and delivery `confirmed`; Go reports no `receipt_mismatch`; task text and `ix` identical both sides |
| I4 | Offline: phone process not running; A sends 2 tasks; `anet-rig.sh mailbox <phone aid>` shows 2 rows; phone restarts on the same state and drains | rows 0 after drain; both tasks surfaced once; acks happened after handoff. Sub-cases use `NodeFaults` (a test seam compiled into `ANetNode` and active only when env `ANET_FAULTS=<point>` is set in a test run): `afterDecided`, `afterHarnessCommit`, `afterHandedBeforeAck` each `_exit(77)`; the driver restarts on the same state dir; result: no lost task, no duplicate task, exactly one dack per row. A shell `kill` from Linux cannot hit these windows deterministically, hence the seam |
| I5 | Policy: stranger node B (not trusted) sends; policy `closed` -> refused, sender sees `not_accepting`; switch to `approve` -> held; `allow` decision processes it | held count and approval record; no task before decision; `deny` leaves nothing |
| I6 | Duplicate/redelivery and `send_task` idempotency: ack skipped by fault injection; same `taskID` submitted twice | one interaction, one outbox row, one Go inbox entry; unlocks `sendTaskReplaySafe` |
| I7 | Clock: test `NodeClock` +10 min -> `ts_stale`/`unauthorized` classified `clockSkew`; KEL rot with stale ts rebuilt | status reflects skew; recovers when clock fixed |
| I8 | `keys_rollback` (reset local `enc_seq`), then republish with `prev_seq` from `stored_seq` | `keys_status ok`, sender can still seal to us |
| I9 | Hub restart (`down` + `up` keeping data): session and RC1 state lost | transparent session reopen on `session_invalid`; no `replayed` loop |
| I10 | Sender give-up (documentation test): set A `no_response_after = 1m`, stop phone 2 min, send, restart phone | A shows `delivery_unconfirmed`; the row still drains; phone does not respond to a cancelled interaction; result recorded in the PR notes, not asserted green |
| I11 | Identity consistency (1.5a): delete `node.sqlite` with keys kept; keep the db and delete the keys; both with `FileKeystore` | first: keys wiped, new AID, old AID's mailbox untouched; second: `failed(identity_keys_missing)`, nothing regenerated, no registration call |
| I12 | `approve` hold: A (untrusted) sends, row acked with tok(1) once held, then rotate A's key on the Go side, then Allow | the delegate is re-verified at Allow against the current KEL (`pending.go:15-20`); sender sees `rejected pending_expired` after 72 h simulated by `NodeClock` |

Pass = I1-I9, I11 and I12 green twice in a row from a clean rig (`anet-rig.sh clean`); I10 recorded.

### 7.6 Other checks (merge phase)

- `scripts/mac.sh test` (kit + design + new `anet` and `app` modes), `scripts/mac.sh build-sim`, `scripts/mac.sh check-device`.
- `scripts/lint-ui.sh`, `scripts/lint-copy.sh`, `scripts/lint-icons.sh` (Track UI), `scripts/lint-type.sh` (doc ux-v4/35), `scripts/lint-bg.sh`, `scripts/check-deps.sh`, `scripts/check-owners.sh`; secrets scan (`gitleaks`-style grep for `sk-`, `DEEPSEEK`, `BEGIN .* PRIVATE KEY`) before every push.
- Screenshots of every new scene (5.5) with `scripts/shots.sh`, en+zh, light+dark, plus 375 pt.
- Device smoke: section 9.2 (human).

### 7.8 What can actually run where (critique C37-C40)

Environment: Linux box (Go, Node 22, no Swift), one Mac over ssh (Xcode 27.2, simulators, no Go), one iPhone 13 Pro Max. The table fixes tests the spec previously implied could run in a place where they cannot.

| Test | Runs on | Not provable there, so also |
|---|---|---|
| `ANetWireTests`, `ANetNodeTests`, `HiAgent*Tests` | `swift test` on the Mac host (macOS 26+ platform entry) | |
| `RegPowTests` 22-bit | `swift test -c release` only (debug is 10-50x slower); tagged `.timeLimit(.minutes(2))` | |
| `KeychainKeystore` | app-hosted `ANetHiTests` on the simulator | `swift test` on the host cannot (no keychain entitlement) |
| File protection class behaviour (locked phone, before first unlock) | device only | simulator and macOS do not enforce data protection; the attribute assertions of 1.5a run everywhere, the behaviour is the device lock test of 9.2 |
| `ShTextareaIMETests`, `ime-selftest` | simulator (`xcodebuild test`, `simctl launch`) | synthetic `UITextInput` calls, no keyboard process: they guard OUR mechanism (responder resign, identity), they do not prove Pinyin works; the on-glass test of 9.2 does (10.1 item 8) |
| Interop I1-I12 | Linux rig + Mac `swift test` over `ssh -R` tunnel to `127.0.0.1` | the phone cannot reach a loopback rig, so nothing about background behaviour or https/ATS on glass is tested there |
| BG scheduling, `BGContinuedProcessingTask`, Live Activity end | device only | simulator lacks BackgroundTasks; logic via `-HiSimulateWake` (4.1a item 4) |
| `harness-selftest` | simulator, then device | |
| ATS decision for http loopback (D4) | simulator `app` run | Release behaviour is code-enforced (`HubURLPolicy`), test it as a pure function |
| pi goldens | Linux Node 22, `tools/pi-golden`, reads `/data/projs/anet-ios/refs/pi` by absolute path (the `refs/` dir is gitignored and absent in worktrees) | |
| `scripts/cross-check.sh` | Mac writes hex, Linux runs `anetvec` | needs the Mac and Linux rig both up; serialise with builds |

---

## 8. Work packages (parallel worktrees, strict file ownership)

### 8.0 Branching and rules

```
main (Track UI lands here first)
  |
  +-- harness/resident-node          integration branch, cut from main after WP-UI is merged (WP0 starts earlier on its own branch, rebased)
        |-- wp/harness-0-contract    WP0
        |-- wp/harness-a-anetkit     WP-A   (worktree ../anethi-wp-a, ANETHI_REMOTE_DIR=work/anethi-wp-a, ANETHI_SIM="ANetHi WP-A")
        |-- wp/harness-b-kernel      WP-B   (worktree ../anethi-wp-b, work/anethi-wp-b, "ANetHi WP-B")
        |-- wp/harness-c-runtime     WP-C   (worktree ../anethi-wp-c, work/anethi-wp-c, "ANetHi WP-C")
```

Create: `git worktree add ../anethi-wp-a -b wp/harness-a-anetkit harness/resident-node`. All simulators `ANETHI_SIM_TYPE="iPhone 13 Pro Max"`; 375 pt shots use a separate sim "ANetHi mini" (type "iPhone 13 mini"), serialized with others. WP-A and WP-B mostly use `swift test` (no simulator). At most two Mac builds at once; never run `xcodebuild` from more than two worktrees concurrently.
Physical device: only the merge phase owner (single device, an iPhone 13 Pro Max). `git worktree` checkouts lack the gitignored `refs/` and `artifacts/`: scripts that need `refs/pi` use the absolute path `/data/projs/anet-ios/refs/pi`, and `Config/Secrets.xcconfig` is regenerated per worktree by `mac.sh`.

Ownership is machine-checked: `docs/design/harness/owners.txt` lists `<WP> <glob>` lines (the "Owns" column below); `scripts/check-owners.sh <WP> <base>` runs `git diff --name-only <base>...HEAD` and fails on any path outside the WP's globs. Requests for files owned by another WP go to that WP's OWN request file, `docs/design/harness/requests-<wp>.md` (`requests-wp0.md`, `-a`, `-b`, `-c`, `-ui`; same format as ux-v4 `requests.md`), written by the requester; one shared append-only file would conflict on every merge. The owner applies them. Every WP commits small and often to its branch; no WP pushes to `main`; secrets scan before each push.

Timeline: WP-UI (main) and WP0 start together (disjoint files, 8.1/8.2; WP-UI never edits `scripts/mac.sh`, it uses `mac.sh sh`). A, B, C start when WP0 is merged into `harness/resident-node`. C's page work (C2) additionally waits until WP-UI is merged into `harness/resident-node` (it edits pages Track UI also edits). From the cut onward `main` is frozen for the C2 files (8.5 exception list); any later fix to them on `main` goes through `requests-ui.md`, and `harness/resident-node` is rebased on `main` at each WP merge, so a long-lived branch does not drift into a conflict at PR time. Merge order: A, B, C (any order, disjoint), then M.

### 8.1 WP0 - contract (one worker; small; everything others compile against)

Owns (writes): `Packages/ANetKit/**` skeleton (manifest + one `Placeholder.swift` per target + empty test files), `Packages/HiKit/Package.swift` (declaration of HiAgentCore/HiAgent + test targets, placeholder sources),
`Packages/HiKit/Sources/HiCore/Agent/{NodeContracts,HarnessContracts,HarnessResidency,ApprovalHooks,Fakes}.swift`, `App/PrivacyInfo.xcprivacy`, `Packages/HiKit/Sources/HiCore/Agent/Contracts.swift` (ANetEvent additions only), the three `switch ANetEvent` sites (`CommandHub.swift`, `DemoANetClient.swift`, `UnpairedANetClient.swift`),
`Packages/HiKit/Sources/HiCore/HiPaths.swift` (`nodeDirectory`, `harnessDirectory`), `Packages/HiKit/Sources/HiCore/Stream/Records.swift` (extension for `isInbound`/`isHarnessInternal` only, in a new file `TaskRecord+Harness.swift`),
`project.yml`, `App/Sources/Session/V4Strings.swift` (`V4.node`), `App/Resources/V4Node.xcstrings` (all keys of sections 4.4 and 5 with en+zh), `scripts/lint-copy.sh`, `scripts/mac.sh` (`test anet|app`, `interop`), `scripts/anet-rig.sh`, `scripts/check-deps.sh`, `scripts/check-owners.sh`, `scripts/lint-bg.sh`,
`docs/design/harness/{00-spec.md (this file, copied unchanged), owners.txt, requests-wp0.md, requests-a.md, requests-b.md, requests-c.md, requests-ui.md (empty stubs)}`, `App/Sources/Debug/DebugScenes.swift` (one line: `V4NodeScenes.register()`) + empty `App/Sources/Debug/V4NodeScenes.swift`, `ANetHiTests/` unit-test target stub.

Acceptance:
1. `scripts/mac.sh test kit` green (existing tests + `NodeContractsTests`: `PairInvite` parse/uri round trip for URI, bare AID, bad `chk`; `HubURLPolicy` table; `FakeNodeControl`/`FakeHarnessEngine` smoke).
2. `scripts/mac.sh test anet` runs (all targets compile, zero real tests) and `scripts/mac.sh build-sim` and `check-device` are green.
3. `scripts/lint-copy.sh`, `lint-ui.sh`, `check-deps.sh`, `lint-bg.sh` pass; `scripts/anet-rig.sh build && up && status && down` works on Linux.
4. The public signatures of 1.4 compile exactly as written (a `ContractFreezeTests` file pins them by assigning each protocol requirement to a typed constant, so any later change fails to compile).

May not touch: any `ANetWire`/`ANetNode` implementation, any HiAgent implementation, `App/Sources/Harness/**`, pages, HiDesign.
After merge the contract is frozen; changes go through `requests-wp0.md` and need WP0's owner (the merge phase owner) to approve and rebase everyone.

### 8.2 WP-A - ANetKit (native protocol node)

Owns: `Packages/ANetKit/**` (including its `Package.swift`), `tools/anetvec/**` (untracked today; its `go.mod` has `replace github.com/ANetResearch/ANetCore => ../../../anet-ref/ANetCore`, a path outside the repo that breaks every other clone and worktree location: WP-A commits it without the `replace` and `go.sum`, and `scripts/gen-vectors.sh` writes an untracked `go.work` with the `replace` taken from `$ANETCORE_DIR`, default `/data/projs/anet-ref/ANetCore`), `scripts/{sync-vectors.sh, gen-vectors.sh, cross-check.sh, interop.sh, anet-invite.sh}`, `Packages/ANetKit/Tests/**/Vectors/**`, `docs/design/harness/10a-spikes.md`.
Order of work (each step ends with `scripts/mac.sh test anet` green):
- A0 spike S1 on the Mac (half a day): Ed25519 determinism and edge cases in CryptoKit, HPKE exporter availability, `URLSession` target fidelity (R5) against the local hub, `Date`-header clock. Output `10a-spikes.md`. Decision rules: signatures verifying in Go is enough (determinism not required); if `Curve25519.Signing` accepts non-canonical S or small-order keys, our own checks run first; HPKE is hand-rolled regardless (D5).
- A1 `ANetWire` codecs (CoreDet, base32/64, CID, Padme) -> `CoreDetTests`, `IdentifierTests`, `PadmeTests`.
- A2 KEL, notice, enc keys, HPKE, seal/open, dack, relayauth, session, dirbox, regpow, bodies, TaskDoc, receipts -> all of 7.1; `sealto`/`openenv` round trips both ways (gate L2).
- A3 `ANetNode`: keystore, node store, hub client, join, key ring, mailbox, receive/send pipelines, peer book, policy, task engine, `ANetNode` actor; implements 1.5a, 2.6 and the send-outcome table of 2.4, and the `NodeFaults` seam of 7.5.
- A4 `ANetHiBridge`: `NodeANetClient`, `NodeController`, `EventMapper`, `NodeFactory`; `ANetBridgeTests` with a mock `HubClient` transport.
- A5 `scripts/interop.sh` and I1-I9 against the rig; I10 recorded.
Acceptance: 7.1 all green; L2 cross-check green; interop I1-I9 green twice; `check-owners.sh wp-a` clean; no `import HiCore` outside `ANetHiBridge` (`check-deps.sh`); no network call to any host other than the one in `ANET_RIG_HUB_URL` in tests (a `URLProtocol` guard in test setup fails on any other host).
May not touch: HiCore sources (requests go to WP0), HiAgent*, `App/**`, `project.yml`.

### 8.3 WP-B - pi kernel (HiAgentCore + HiAgent)

Owns: `Packages/HiKit/Sources/HiAgentCore/**`, `Packages/HiKit/Sources/HiAgent/**`, `Packages/HiKit/Tests/HiAgentCoreTests/**`, `Packages/HiKit/Tests/HiAgentTests/**`, `Packages/HiKit/Package.swift` (the whole file once WP0 has merged; "stanzas only" is not checkable by a glob list, and WP-A, WP-C and WP-UI never touch it), `tools/pi-golden/**`,
exactly these edits outside: `Packages/HiKit/Sources/HiCore/Privacy.swift` (restore init, snapshot, known-first pass, `onNewFinding`, Doc12 s8.2; default path byte-identical, new tests in `Packages/HiKit/Tests/HiCoreTests/PrivacyRestoreTests.swift`), `Packages/HiKit/Sources/HiLLM/ChatClient.swift` (`endpoint` public), `docs/design/harness/12a-deepseek-probe.md`.
Order: B0 R5 DeepSeek probe -> B1 AgentCore + Faux + goldens -> B2 SessionStore + JSONL + compaction -> B3 journal/DurableTool/Recovery/Park/Signal + crash injection -> B4 Privacy additions + guard -> B5 DeepSeekProvider -> B6 PolicyEngine + approval bridge + nine tools + `HarnessKernel: HarnessEngine`.
Acceptance: 7.3 tests 1-8 green via `scripts/mac.sh test kit`; existing `HiCoreTests` unchanged and green; `HarnessKernel` passes a contract test written against `FakeHarnessEngine`'s observable behaviour (same `HarnessEvent` ordering); `check-owners.sh wp-b` clean; no import of ANetKit; no `send_task` replay-safe by default.
May not touch: ANetKit, `App/**`, HiDesign, HiCore files other than `Privacy.swift`, `project.yml`.

### 8.4 WP-C - resident runtime, app wiring, UI surfaces

Owns: `App/Sources/Harness/**`, `App/Sources/Intents/DrainMailboxIntent.swift`, `App/Sources/ANetHiApp.swift`, `App/Sources/Command/CommandBootstrap.swift`, `App/Sources/LiveActivityBridge.swift` (suppression hook only), `App/Sources/SelfTest.swift` (BG id assertion + harness selftest hook),
C2 (after WP-UI merge): `App/Sources/Pages/{AgentsPage,AppSettingsPage,TasksPage,ApprovalsPage,NodeDrawer,HubDrawer,BackgroundDrawer}.swift`, `App/Sources/Pages/Drawers.swift` (PairDrawer + LicencesDrawer row only), `App/Sources/Menu/MenuSidebar.swift` (pairing row state only),
`App/Resources/V4Node.xcstrings` (values; keys frozen by WP0, additions allowed), `App/Sources/Debug/V4NodeScenes.swift`, `ANetHiTests/**`, `docs/design/harness/pr-notes-c.md` (input for the PR body; `pr-body.md` belongs to M alone).
Order: C1 (with fakes, parallel to A and B): `HarnessRuntime`, `PollLoop`, `BackgroundTaskCoordinator`, `ContinuedRunController`, `WakeHost`, `LocalNotifier`, `DrainMailboxIntent`, `InboundTaskRouter`, `NodeEventBridge`, `HarnessSettings`, `ANetHiApp` hooks, `CommandBootstrap` real client factory (falls back to `UnpairedANetClient` when `harness.enabled == false` or unpaired) -> `HarnessRuntimeTests`, `harness-selftest`. C2: pages, drawers, scenes, screenshots. C3 (after A and B merge): replace fakes with `ANetHiBridge.makeNode` and `HarnessKernel`, run `harness-selftest` against the real kernel with a faux model.
Acceptance: 7.4 unit tests and `harness-selftest PASS`; every scene of 5.5 screenshots en+zh light/dark at 428 and 375 pt reviewed; `lint-ui`, `lint-copy`, `lint-icons` clean; no `Image(systemName:)`; Release build with `harness.enabled` default false shows the app exactly as today (screenshot diff of Home and Agents with `-HiPaired 0`); `check-owners.sh wp-c` clean.
May not touch: ANetKit, HiAgent*, HiCore contracts (requests), HiDesign (requests to WP-UI/WP0), `project.yml`.

### 8.5 WP-UI - Track UI (on `main`)

Section 10. Owns: `Packages/HiDesign/**`, `App/Sources/{Home,Menu,Pages (except the C2 files),Note,Composer,Debug/{ImeSelfTest,V4GalleryScenes,V4HomeScenes,V4PageScenes,V4MenuScenes}}`, `App/Resources/{V4Home,V4Menu,V4Pages}.xcstrings`, `scripts/{lint-ui.sh, lint-icons.sh, shots.sh}`, `docs/design/harness/16-track-ui-notes.md`.
May not touch: anything of the PR (Harness, ANetKit, HiAgent*, contracts, `project.yml`).
Exception: `App/Sources/Pages/{AgentsPage,AppSettingsPage,TasksPage,ApprovalsPage,Drawers}.swift` and `App/Sources/Menu/MenuSidebar.swift` are edited by WP-UI first (gutters, icon sizes, settings density, menu parity) and handed to WP-C after the merge into `harness/resident-node`. The ownership lines above ("Pages except the C2 files") describe the steady state; during Track UI WP-UI is the only editor of these six files.

### 8.6 M - merge, interop, review, PR (merge phase owner; one worker)

1. Merge `wp/harness-a-*`, `-b-*`, `-c-*` into `harness/resident-node` (disjoint by construction); fix integration compile errors only in glue (`CommandBootstrap`, `HarnessRuntime` factory).
2. Run the full check list of 7.6 and the interop matrix of 7.5 on a fresh rig (ports 18089).
3. Code review (`/code-review` high on the whole diff) focused on: ack-after-persist, no unredacted outbound text, Keychain item attributes, no secret in logs, BG identifier sync, trust never raised by wake, `send_task` replay default, no emoji, no external host.
4. Write `docs/design/harness/pr-body.md` (M is its only author; `pr-notes-c.md` is input): what ships, what is deferred (2.2), the honest-residency statement (0.1.4), the test evidence (commands and results), the device checklist (9.2) as unchecked boxes, the open decisions (9.3).
5. Do NOT push and do NOT open the PR (no `gh` on this box; the lead pushes the branch and opens the PR through the GitHub REST API after reviewing). For reference only: `gh pr create --base main --head harness/resident-node --title "Resident harness (pi kernel) + native iOS ANet node" --body-file docs/design/harness/pr-body.md`. Repository ANetResearch/ANetHi (private). Do not merge it; the owner reviews. Commit messages end with the attribution line from the session reminder.

### 8.7 Ownership overlaps found by the critique (C30-C36)

| Overlap | Why it would conflict | Resolution (applied above) |
|---|---|---|
| `docs/design/harness/requests.md` appended by five WPs | every merge conflicts at end of file | one request file per WP |
| `pr-body.md` drafted by WP-C, rewritten by M | two authors | WP-C writes `pr-notes-c.md`; M owns `pr-body.md` |
| `Packages/HiKit/Package.swift`: WP0 and WP-B, "stanzas only" | `check-owners.sh` matches paths, not stanzas | WP-B owns the whole file after WP0 |
| `CommandHub.swift` edits needed for approvals and inbound tasks | no WP owned them: WP0 frozen, WP-C "host side only", WP-B "no HiCore except Privacy" | WP0 adds `ApprovalHooks.swift` and the hook methods (1.4) |
| Pages and `MenuSidebar.swift`: WP-UI "owns Pages except C2 files" but 10.2 edits those files first | contradictory globs | exception list in 8.5, `main` frozen for them after the cut |
| `V4Node.xcstrings` edited by WP0 then WP-C | one JSON file, key-order churn | sequential by timeline; WP-C only appends keys and uses `scripts/xcstrings_add.py` (exists), never hand-edits |
| `scripts/mac.sh` wanted by WP-UI (ime recipe) and WP0 (`test anet|app`) in parallel | same file, parallel branches | WP-UI uses `mac.sh sh`; WP0 alone edits it |
| `project.yml` single owner WP0, but WP-C adds app-hosted tests and the privacy manifest | WP-C blocked or tempted to edit | WP0 declares `ANetHiTests` and `PrivacyInfo.xcprivacy` up front; later needs go to `requests-wp0.md` |
| `tools/anetvec` untracked with an out-of-repo `replace` | nothing builds on a clean clone | WP-A item in 8.2 |

---

## 9. Risks, device checklist, open decisions

### 9.1 Risks (ranked; cites to the docs)

| # | Risk | Mitigation in this spec |
|---|---|---|
| 1 | CoreDet/seal byte exactness (Doc10 R1, R3) | vectors L0/L1 + Go cross L2 + hand-rolled HPKE (D5); no PR merge without L2 and I1-I9 |
| 2 | iOS grants few wakes to a low-engagement app (Doc13 s10.1) | copy never promises timing (4.4); device telemetry local only; Shortcuts intent; the PR states "resident in data, not in process" |
| 3 | `BGContinuedProcessingTask` unsuitable for network-bound LLM loops, iOS 26 regressions, unknown iOS 27 (Doc13 s2.3, Doc12 R1) | user-started only; resumable runs; "Paused" never "Failed"; device spike in 9.2 before UI claims; feature behind `harness.enabled` |
| 4 | Sender give-up after 15 minutes (`no_response_after`) makes a sleeping phone a poor task target (Doc11 s5.7) | pairing card tells the owner to relax it (3.3); `bg.giveup` copy; I10 recorded; real fix is hub push (follow-up) |
| 5 | Key set window 14 d, key retention 15 d (Doc11 s8.4) | republish on join and after 7 d idle; `bg.offline` copy |
| 6 | ATS and loopback on simulator/device (Doc11 R7) | D4; WP-C verifies; Release requires https |
| 7 | Data protection vs privacy promise: `AfterFirstUnlock` keychain and DB (Doc13 s10.4) | explicit in D1 and `bg.unlock`; flagged for owner (9.3) |
| 8 | Redaction table persistence changes `Privacy.swift` for existing callers (Doc12 R4) | default path byte-identical, new init opt-in, existing tests unchanged |
| 9 | Mac process exhaustion with parallel builds | serialized Mac builds, <= 2 concurrent, `swift test` preferred (8.0) |
| 10 | Licence: ported ANetCore code is a derivative | headers (1.6); owner owns the licence |
| 11 | CryptoKit Ed25519 / HPKE behaviour unknown until spike S1 | D5 and A0 decision rules |
| 12 | Two outbound LLM paths (legacy `ChatClient` + harness) | `NoOutboundBypassTest`; phase 2 routes `HiBrain` through the harness |
| 13 | Scope: a PR this large | integration branch with disjoint WPs; `harness.enabled` default false in Release; unpaired devices schedule nothing |
| 14 | App Review 2.5.4 / 2.3.1: `fetch` and `processing` modes must be visibly used for the mailbox, copy must not promise continuous running; `audio` already needs the recording justification | review notes name the background modes and the Settings switch; the Background setting is visible, not hidden (`harness.enabled` is a user-visible toggle, not a server flag); `scripts/lint-bg.sh` |
| 15 | App Review 5.1.2(i) and the privacy label: text from peers and from the user goes to a third-party AI provider (DeepSeek) | consent text before first use of the harness, `PrivacyInfo.xcprivacy` (4.3), nutrition-label answers decided by the owner (9.3 item 6); peer text passes the redaction guard first (6) |
| 16 | App Review 1.2: strangers can send content to the user | default policy `closed`; `approve` shows a held item with Allow, Deny and a Block action (`deny` role); no stranger text reaches the model before a decision |
| 17 | Export compliance: HPKE/Ed25519 messaging crypto beyond OS TLS | `ITSAppUsesNonExemptEncryption` declared (9.3 item 6); owner files the annual self-classification if required |
| 18 | Reviewers have no hub, no computer, no pairing partner | review notes describe the feature as off by default with a built-in explanation; demo path is `-HiDemoAgent`-equivalent only in DEBUG, never shipped; optional hub for reviewers is the owner's decision |
| 19 | Identity loss or accidental regeneration (locked wake, reinstall, restore) | 1.5a table and I11; no code path creates keys from an error |

### 9.2 What a human must test on the device (cannot be done on the simulator or Linux)

The device is the owner's iPhone 13 Pro Max (iPhone14,3, 428 pt; `xcrun devicectl list devices` on the Mac, the physical entry that is `connected`), so 428 pt is the acceptance width and 375 pt (iPhone 13 mini simulator) is the secondary, smaller supported width. A second physical phone listed by `devicectl` was `unavailable` and is ignored. Only one agent drives the device (`scripts/mac.sh run-device`).

Track UI (before the PR branch is cut):
- [ ] Pinyin: type one full line of at least 17 characters with candidate-bar taps, then 9-key, Zhuyin or handwriting if used; keyboard never drops; the send glyph lights as soon as there is text or a composition.
- [ ] Composer: zh line holds at least 20 characters at 428 pt (this phone) and 17 at 375 pt (simulator); plus and send buttons reachable; no layout jump when the first line wraps; the keyboard does not drop when the composer expands on focus.
- [ ] Trigger icon has no dot; pressed state visible; chrome does not dim while typing.
- [ ] Icons: gallery page `gallery-icons` on glass at 1x look (stroke weights 1.5/1.75/2.0 read evenly), dark mode, Dynamic Type large.
- [ ] Approval screen: Approve/Deny equal pair; hold-to-confirm still works with VoiceOver.

PR:
- [ ] Release/TestFlight build with `harness.enabled` default off behaves as today; Agents page unchanged when unpaired.
- [ ] Pair with the owner's own computer through the owner's own hub (https): invite scan and paste, `anet peers trust`, hello probe goes `awaitingTrust` then `active`; unpair.
- [ ] Task both ways: phone -> computer, computer -> phone; receipt verified; Approvals shows a real parked approval with Face ID.
- [ ] Background App Refresh on/off wording; lock-state: reboot without unlock, then unlock once, first refresh succeeds (`bg.locked` copy).
- [ ] Real `BGAppRefreshTask` over a night on power: log `os_log` category `harness`, read with Console; record how often it ran (Doc13 R1).
- [ ] `BGContinuedProcessingTask`: start a long run, press Home, confirm system progress UI, progress moves, Cancel -> "Paused", force-quit cancels silently; screen locked with 10 sequential DeepSeek requests (Doc12 R1).
- [ ] Shortcuts: "Check ANet mailbox" run by hand and as a "charger connected" automation.
- [ ] Force-quit then wait: confirm nothing runs (and the copy says so). Low Power Mode and Background App Refresh off: status line text.
- [ ] Clock skew: set the phone clock +10 min; status shows skew; fix and recover.
- [ ] Notifications: permission requested only when `bg.remind` is turned on; no emoji in notification text.
- [ ] Airplane mode mid-run: run parks and resumes (sleep 60 s) rather than failing.
- [ ] A 2-week offline claim is not tested; only the copy is reviewed.
- [ ] Identity: reinstall the app and confirm the new-address notice and that the old AID is not reused; with the phone locked after a reboot, a refresh wake must not create a key or schema (check the `harness` log for `protectedDataUnavailable`).
- [ ] Pairing: a pasted invite and an `anethi://pair` link opened from Safari both stop at the confirmation step and never pair by themselves.
- [ ] Notifications: lock screen text shows a count only (no peer name, no task text).
- [ ] `BGContinuedProcessingTask` with the wildcard identifier: submit once, record whether the system accepts `chat.anet.hi.run.*` (4.3).

### 9.3 Open decisions for the owner (do not block implementation)

Lead's defaults for this PR (2026-12-02), each listed in the PR body so the owner can overrule: (1) the DeepSeek key stays where it is today; (3) `AfterFirstUnlock` is accepted for the node and journal; (5) the first paired peer becomes `owner` only after the on-phone confirmation with device authentication; (6) compliance declarations ship as drafts; (7) identity loss on reinstall is accepted for v1.

1. DeepSeek key: stays in Info.plist (today) or moves behind the gateway (agent-core A7)? The provider is built for either (`GatewayAuth`).
2. Hub push (APNs wake) as the follow-up PR: needs a hub change and an ANetCore signed action; who operates the push gateway and holds the `.p8`.
3. Whether the Keychain/DB protection class `AfterFirstUnlock` is acceptable against `ANetHi-privacy.md` (it is the minimum for background wakes).
4. Marked-text publishing policy is decided in Track UI (section 10.1 item 3); revisit only if the send glyph feels wrong.
5. Default ownership of the first paired peer as `owner` (3.1) and whether `trust` peers may ever drive write tools. Decided here: `owner` only after the confirmation and device-auth step of 3.2a.
6. Compliance answers only the owner can give: `ITSAppUsesNonExemptEncryption` and the annual BIS self-classification, the App Store privacy-label answers for "user content shared with a third-party AI provider", and whether a reviewer demo hub is provided. The spec ships the declarations as drafts; the PR body lists them as unchecked.
7. Loss of identity on reinstall or a new phone is accepted for v1 (1.5a item 5); say if the owner wants the `rs` phrase export before release.

---

# Part B - Track UI (ships to `main` first; the PR stays about the harness)

## 10. Track UI: IME fix, icon standard, interaction fixes

Base docs: `14-ime.md`, `15-ui-audit.md`. Commit per item to `main` (owner's git autonomy: commit and push without asking, secrets scan first), `scripts/mac.sh test design` and `kit` green before each push, screenshots in `artifacts/ux-v4/audit/` (gitignored) for review. Order matters: 10.1 first, because it unblocks the owner immediately.

### 10.1 IME / composer input (owner: "Chinese can't fill one line")

1. Apply the verified fix (`docs/design/harness/14-ime-repro/fix-and-hook.patch`, Doc14 s4):
   - `Packages/HiDesign/Sources/HiDesign/Components/ShInputGroup.swift`: `ShTextarea.focus` (stored property line 65 and `init` line 66) becomes `Binding<Bool>?`.
   - `App/Sources/Home/HomeComposer.swift:12`: `@FocusState private var focused: Bool` -> `@State private var focused = false`.
   - `updateUIView`: drive the responder only when `isFocused != v.isFirstResponder`; never resign while `v.markedTextRange != nil`.
2. Keep the DEBUG scene: rename `14-ime-repro/ImeSelfTest.swift.txt` to `App/Sources/Debug/ImeSelfTest.swift`, register `ime-selftest` (one line in the WP-UI-owned scene registry, not in `DebugScenes.swift`: add `ImeSelfTest.register()` from `V4HomeScenes.register()`); the scene prints `IMETEST ... PASS`; `scripts/mac.sh sh` recipe documented in `16-track-ui-notes.md` and run before each push that touches the composer.
3. Marked text (rewritten by the critique, C42). `ShTextView.Coordinator` publishes to `parent.text` only when `markedTextRange == nil` (a commit), and again in `textViewDidEndEditing` so a composition committed by focus loss is not lost. While composing it sets a new `isComposing: Binding<Bool>?` (-> `NoteSession.isComposing`). Consequences: `updatePredictedIntent()` runs on commit only; the send glyph is lit for committed text only (`!draft.isEmpty`). The first version lit it on `isComposing`, but then a tap would act on an empty draft and do nothing: the question Doc14 s4/s6 left open is closed as "not lit while composing". A send action that arrives while composing (rare race; hardware Return already picks a candidate, `ShTextView.Coordinator.shouldChangeTextIn`) first runs a `commitComposition()` closure (`tv.unmarkText()`, publish) and then reads the draft. `updateUIView` keeps `typingAttributes` compare-before-set (Doc14 s4 follow-up) and never assigns `text`/`attributedText` while marked. Files: `ShInputGroup.swift` (`Coordinator`), `HomeComposer.swift:75`, `Session/NoteSession.swift`.
4. Add `Packages/HiDesign/Tests/HiDesignTests/ShTextareaIMETests.swift` (Swift Testing, UIKit host in a `UIWindow` via `UIHostingController`): A/B/C loops of Doc14 s3 on the live `UITextView`, assert text, marked state, identity, `isFirstResponder`, focus binding; programmatic focus true/false toggles the responder; plus a compile-time guard: `ShTextarea` has no `FocusState` parameter. Run via `scripts/mac.sh test design`.
5. Width (F1, rank 1 of Doc15 s4): composer expands when `focused || !draft.isEmpty || recording`. **Revised in round 5** (`docs/design/ux-v4/32-round5.md`, motion a, "Expansion rule"): focus only moves the pill with the keyboard; it expands with the first committed or marked character, an attachment, or a recording once the keyboard is down, and keeps its shape while the keyboard moves. Collapsed (idle, empty) keeps the one-row pill `[plus][placeholder][mic]`. Expanded = two rows (shadcn InputGroup `block-end`): row 1 the textarea full width (composer inset 16 per spec, not 24; `ShTextView` insets 8 + lineFragmentPadding 5), row 2 a 44 pt addon row with `plus` left and the primary round button right. Add `ShInputGroup` addon alignment `.blockEnd`. Transition: height and addon move with `Motion.td` (existing `Motion.td.*` tokens), no layout jump on the first wrap.
   Acceptance (measured in the scene at 17 pt body, default Dynamic Type; at AX sizes report only): at 428 pt, the owner's iPhone 13 Pro Max (C41), at least 20 CJK characters on line one; at 375 pt at least 17. `ime-selftest` asserts it with `sizeThatFits` and counts `layoutManager` glyph rects; screenshots `typing-keyboard-3lines.zh` at 428 first, then 375. The collapsed pill is what truncates today (`[plus][field][mic]` leaves about 229 pt of text width at 375 and about 282 pt at 428 after the 16 pt insets, 44 pt buttons and the 8 + 5 pt text insets), which is why expansion on focus is the width fix and the focus-binding fix is the keyboard-drop fix: two independent defects, both needed.
   Identity: the `UITextView` must keep one identity across the collapse -> expand transition. `ShTextarea` stays in one stable position of the view tree (no `if focused { A } else { B }` around it, no `.id` change), because recreating it drops the first responder, the same failure class Doc14 s2 ruled out only for today's layout. `ime-selftest` asserts `ObjectIdentifier(tv)` equal before and after the transition and `isFirstResponder` throughout.
6. Other text inputs (`ShCommand` search, `ShInputOTP` pair code - being replaced in Part A, `ShInput`) use SwiftUI `TextField` with attached `.focused`; verify on the simulator by driving them in a new `ime-selftest-fields` scene (UITextInput on the underlying field) and record the result in `16-track-ui-notes.md`.
7. Instrumentation for the on-glass case (C44): a DEBUG-only `Logger(subsystem: "chat.anet.hi", category: "ime")` records `didBeginEditing`/`didEndEditing`, marked-range changes, every focus-binding write and every responder decision in `updateUIView` with its reason; read with `scripts/mac.sh log-device`. If typing still fails on the phone after the fix, the ordered suspects are: (1) `textViewDidEndEditing` during candidate selection (Doc14 s6), (2) the window-level `MenuPanInstaller` pan against touches in the keyboard area, (3) Stage or arbiter re-render triggered by `focused`. `lint-ui.sh` gains a rule that fails when a `FocusState` binding is passed to any `UIViewRepresentable` initializer, so the original bug class cannot return.
8. Exit criterion: the owner types one full Chinese line on the 13 Pro Max, with candidate-bar taps. Synthetic `UITextInput` tests (`ime-selftest`, `ShTextareaIMETests`) guard our own responder logic; they cannot prove that the real Pinyin keyboard works (Doc14 s3 limit), so they do not close this item alone.

### 10.2 Interaction fixes (Doc15 s1, s4; priority P0 = merge gate for Track UI, P1 = should, P2 = may defer with a note)

| Pri | Fix (Doc15 rank / finding) | Files (WP-UI owned) | Acceptance |
|---|---|---|---|
| P0 | Composer geometry (rank 1, F1) | see 10.1 item 5 | measured widths above |
| P0 | Stop dimming chrome while typing (rank 2, F2): trigger and Trace stay at opacity 1.0; Trace fades out only after the first character as one cause | `Home/HomeStage.swift:57,80` | screenshot: trigger at full contrast while typing; contrast check (`scripts/check-contrast.py`) >= 3:1 |
| P0 | Menu trigger rest frame and Sh component (rank 3, F9, F6): exact Lucide at progress 0/1, `ShButton(.ghost, .iconSm)` with `MorphIconFrame` size 20, pressed state `accent`, 44 pt hit; sidebar rows get pressed `sidebarAccent` | `HiDesign/Icons/MorphIcon.swift` (`MorphPlan.aligned` unmatched-subpath rule, `MorphIconFrame` honours rest frames and weight), `HiDesign/Components/ShSidebar.swift:156-170,196-224` | `MorphAlignmentTests` rest-frame test for every pair of 10.3.4 (pixel-equal to static icon at 0 and 1); screenshot has no stray dot |
| P0 | Approval shows one thing (rank 4, F3, F4): Trace hidden while an approval is the occupant and returns on resolve (no double animation, spec 5.5 arbiter rules); Approve/Deny as an equal-width pair (`default` + `outline`, both `lg`, 2 x 50 % minus 12 gap); Send/Edit same; Trace Undo -> `outline sm` | `Home/StageViews.swift:317-319,445-447`, `Home/HomeStage.swift:68,80` | screenshot `approval-low.en.light.png` shows one sentence, one badge, two equal buttons |
| P0 | One gutter (rank 5, F5): content 24 everywhere, chrome (top bar, composer) 16, trigger glyph edge at 24 on Home and every page, drawers 24; single `HomeMetrics.contentInset` / `chromeInset` used by `PageScaffold`, Drawers, Home | `Pages/PageHost.swift:59`, `Home/HomeStage.swift:55`, `Pages/Drawers.swift:27,184,231`, `Pages/AgentsPage.swift:137`, `Pages/TasksPage.swift:158`, `Home/HomeComposer.swift:68`, `Home/HomeMetrics.swift` | trigger glyph x identical on Home and page screenshots (pixel compare of the crop) |
| P0 | Trace parity (rank 6, F7): leading 16 pt kind glyph, no glyph for `ask` (or leading `circle-help`), `.note` stays `pen-line`, `check` only during `keptPulse` | `Home/HomeStage.swift:88-103`, `Home/TraceMaker.swift`, HiCore `StageOccupant.swift:40` (`TraceGlyph.ask` is frozen contract: one-line change, allowed here because WP0 of ux-v4 is long done; record in `16-track-ui-notes.md`) | screenshots `ask-done`, `ask-sources-open` |
| P0 | Icon standard rollout (rank 7) | section 10.3 | `lint-icons.sh` passes |
| P0 | Menu parity (rank 15, F13): Calendar row (`calendar-days`) opens `ShDrawer(ShCalendar)`; Approvals count badge only when > 0; menu header mark monochrome template + one `ShDot(size: 6)` (or no mark), `opacity(0.5)` -> `mutedForeground` | `Menu/MenuSidebar.swift:22,34-60,99-100`, `scripts/check-red.py` expectation | `menu-open` screenshot |
| P1 | Kill faux controls (rank 8, F10, F19): Memory search entry = full-width `ShButton(.outline)` with leading `search`; attachment chip = `ShBadge` inside a `Button` with `x` icon and 44 pt hit; "What was sent" badge inside `ShButton(.ghost)` | `Pages/MemoryPage.swift:50-61`, `Home/HomeComposer.swift:260`, `Home/CitationViews.swift:96` | no `onTapGesture` on non-button views (lint rule added to `lint-ui.sh`) |
| P1 | Recording: one timer, visible level (rank 10, F8): timer only in composer, Stage keeps dot + "Listening"; level ticks 2 pt, `foreground` 0.5; stop uses filled `square` | `Home/StageViews.swift:110`, `HiDesign/Charts/HiBarcodeLevel*`, `Home/HomeComposer.swift:114-124` | `recording-live` screenshot |
| P1 | Source line (rank 11, F14, F15): text + chevron only; kind icons in the opened list; "What was sent" `ghost sm` with `mutedForeground` | `Home/CitationViews.swift:50-60,100`, `HiDesign/Components/ShCard.swift:181` | `ask-done` screenshot |
| P1 | Motion cleanup (rank 13, F17): remaining raw curves and legacy `Motion.smoothOut` -> `Motion.td.*`; lint rule: no `withAnimation(.` / `.animation(.` literal curves outside `Motion/` | files of Doc15 F17 | `lint-ui.sh` rule green; `MotionTokensTests` green |
| P1 | Dead v3 removal (rank 14, F18) | delete `Note/HiAskParts.swift`, `Note/HiSlip.swift`, `Note/HiLiveSlipView.swift`, `Note/HiStamp.swift` (after reference check), `NoteSupport.swift` chip, `ShScreen` struct, `ShRow`, `Assets/Icons.xcassets/lucide-*` and `panel-right.imageset` | build green; `lint-ui.sh` allow-list shrinks |
| P2 | Settings density (rank 12, F12): one `ShItem(xs)` row height 56, no nested hairline box, groups separated by label only | `Pages/AppSettingsPage.swift`, `Pages/SettingsControls.swift` | `page-settings` screenshot; if risky defer and note |
| P2 | Memory page opens on the list (rank 9, F11) | `Pages/MemoryPage.swift`, `Pages/PageParts.swift:142` | owner decision: chart to Insights; defer if disputed |

`ShDrawer` stays a native `.sheet` (accepted exception F17a).

### 10.3 ICON-STD v1 (Doc15 s3; `16-track-ui-notes.md` carries the final text, this is the build list)

1. Sizes: 12 (inline/badge), 16 (rows, menus, buttons with label, chevrons, `iconSm` buttons, `ShItemMedia`), 20 (menu trigger, plus, primary round, `iconLg`), 24 (empty-state media), 28 max (hero). Forbidden: 10, 11, 14.
2. Stroke is absolute: 12 and 16 -> 1.5 pt, 20 -> 1.75 pt, 24 and above -> 2.0 pt, via new `IconStroke.forSize(_:)`; `weight` becomes an override. Files: `HiDesign/Icons/LucideShape.swift` (`Icon`), `HiDesign/Icons/MorphIcon.swift` (`MorphIcon.body`, `MorphIconFrame`). DEBUG assert on sizes 10/11/14.
3. Colours: default inline/meta `mutedForeground`; control icons inherit the variant `fg`; primary button `primaryForeground`; active row `foreground` (sidebar `sidebarForeground`); pressed = container `accent`, icon unchanged; disabled = whole control 0.5; `destructive` only for Forget/Delete rows and AlertDialog actions (never a toast icon); `brand` only in `ShDot` and the ANet mark; no `opacity` on icons. Call sites: `ShItem.swift:71` list media -> `mutedForeground`; table-2 toggle `mutedForeground` at `PageParts.swift:142`, `AgentsPage.swift:96`, `HiChartCard.swift:76`; `ShOverlay.swift:86` error toast -> `mutedForeground`.
4. Allowed morph pairs (closed list, rest-frame test for each): plus<->x, mic<->arrow-up<->square, mic<->mic-off, arrow-up<->square, panel-left<->panel-left-close, chevron-down<->chevron-up, chevron-right<->chevron-down, search<->x, copy->check, shield-check<->shield-alert, play<->pause, lock<->lock-open, wifi<->wifi-off, eye<->eye-off, table-2<->chart-no-axes-column, circle-dashed->loader-circle->circle-check/circle-alert, pen-line->check. Anything else uses the `Icon swap` transition.
5. Labels: alone only (with accessibility label and 44 pt hit) menu trigger, plus, primary round, collapsible chevron, row disclosure chevron, copy/play/pause/refresh/external-link/trash in an `iconSm` ghost inside a titled row, new-note in the sidebar header, calendar-days on Memory. Everything that triggers a decision carries a label. Decorative glyphs removed: Trace `check` after "Kept", `quote` after "You asked", shield next to "3 sources".
6. Size replacements: `ShItem.swift:71` xs 14 -> 12 in a 24 box (or 16 in 28), `ShToggleGroup.swift:53` and `ShInput.swift:131` 14 -> 16, `HomeStage.swift:95` 14 -> 16 and leading, `CitationViews.swift:59` delete (or 16), `ShCard.swift:181` `ShAvatarGroup` default avatar 24 with icon 16 (remove `size * 0.55`) and one `muted` fill, `ShEmpty` default icon 20 -> 24 in its 40 box.
7. Raster: only the ANet mark and the app icon. `MenuSidebar.swift:22` `Image("AnetSmile")` becomes a template image (`foreground`) + one `ShDot(size: 6)`, or is removed; `scripts/check-red.py` then allows brand red only in `ShDot`.
8. Tooling: `scripts/lint-icons.sh` (extends `lint-ui.sh`): fails on `Icon(`/`MorphIcon(` literal size not in {12,16,20,24,28}, on `foregroundStyle(...opacity` applied to an icon, on `Image("` outside an allow-list (AnetSmile template, wordmark, AppIcon), on `Image(systemName:`; `--self-test` like `lint-ui.sh`. `IconGallery.swift`: standards page (rows by role, three sizes, light/dark, rest-frames of every morph pair), scene `gallery-icons`, screenshot for review.
9. Tests: `HiDesignTests/IconStrokeTests` (size -> stroke table), `MorphAlignmentTests` rest-frame per allowed pair, `IconGalleryTests` (no icon outside the allowed sizes in the gallery).
10. Gaps closed by the critique (C45), because the standard as first written fixed size, colour and labels but left these open:
    - Pixel snap: stroke is device-pixel aligned, `IconStroke.forSize(_:displayScale:)` returns `round(w * scale) / scale` (1.5 pt is 4.5 px at @3x and renders soft; 5 px after snapping). Frames use whole-point sizes; the gallery shows 1x, 2x and 3x renders.
    - Dynamic Type: 12 and 16 pt glyphs beside text scale with `@ScaledMetric(relativeTo: .body)` capped at 1.5x; stroke follows the BASE size token, not the scaled size, so weight does not drift; hit areas stay at least 44 pt. Icon-only controls set a localised `accessibilityLabel` and `.accessibilityShowsLargeContentViewer`; decorative icons are `accessibilityHidden(true)`.
    - Reduced motion: under `accessibilityReduceMotion` every morph and `Icon swap` degrades to an instant swap or a 150 ms cross-fade, no spring and no rotation; `MorphAlignmentTests` has a reduce-motion case. The standard had no rule.
    - Selected versus pressed: pressed is the `accent` container (item 3); the on state of an icon toggle is `accent` container + `accentForeground` icon + `.accessibilityAddTraits(.isSelected)`, never a colour change of the icon alone.
    - Contrast: 3:1 non-text contrast (WCAG 1.4.11) for `mutedForeground` icons on `background`, `card`, `muted` and glass, light and dark; `scripts/check-contrast.py` gains an icons mode.
    - Catalogue integrity: `lint-icons.sh` resolves every literal icon name against the generated Lucide set (`scripts/gen_icons.py`, lucide-static 1.85.0; ISC text in `THIRD-PARTY-NOTICES.md`), fails on unknown names, and fails when a used icon is missing from the notices list (the notices say "only icons actually used"). Adding an icon is a script run, never a hand-drawn path. The morph pairs of item 4 become data (`MorphPairs.swift`) read by the gallery, the lint and the tests.

### 10.4 Track UI exit gate (before cutting `harness/resident-node`)

`scripts/mac.sh test design` and `kit` green; `lint-ui.sh`, `lint-copy.sh`, `lint-icons.sh`, `check-red.py`, `check-contrast.py` pass; `ime-selftest` prints `PASS`; screenshot set (Home idle, typing zh 3 lines, approval, ask-done, recording, menu open, pages, gallery-icons) at 428 and 375 pt reviewed and saved; the P0 rows done; P1/P2 rows done or listed in `16-track-ui-notes.md` as deferred with reason; the owner's Pinyin test on the 13 Pro Max (10.1 item 8) is handed over as a device checklist item and does NOT block cutting `harness/resident-node` (lead's ruling 2026-12-02: the owner asked for continuous delivery).

---

## 11. Critique log

Review by a staff engineer (iOS background networking, cross-language crypto). Each entry: what was missing, wrong or unverifiable, and where it was fixed. Source checks used `CORE:`, `NODE:`, `HUB:` (read only) and the Mac (`xcrun devicectl`).

Protocol and mailbox
- C1 Ack on `decided` could lose a task: node.sqlite and harness.sqlite cannot share a transaction, so a crash between the node's decision and the kernel's commit with the row already acked drops the task. Fixed: new `handed` state, order harness commit -> node mark -> ack, re-offer of undelivered tasks on every wake, `InboundTaskSink.accept` is now throwing and durable, `HarnessEngine.outcome(for:)` plus `node.unrespondedInbound()` close the result direction, deterministic response `mid` (2.6 item 1, 1.4, 4.2 rule 1, 1.5).
- C2 `approve` hold stored the sealed envelope and said "process the held envelope": ties the hold to epoch-key retention and skips re-verification. Go holds the verified item, acks tok(1) at hold, re-verifies against the current KEL on approve, sends `pending_expired` / `pending_full` (`inbound.go:14,115-122,450-452`, `pending.go:15-25`). Fixed: `held` stores verified inner + `ack_key`; rules and cites in 2.6 item 2; interop I12.
- C3 Persisting `after_id` can hide new mail after a hub data restore; page size could pull 48 MiB in a BG wake. Fixed: head poll every wake, bounded cursor use, `limit` 20 in BG, capped buffer (2.6 items 3-4).
- C4 Missing rules: unbounded T rows, undecryptable rows (no `ack_key`, no token, `receive.go:24-37`), oversize, `ix` collision between peers, inbound `canceled`, follow-up messages. Fixed in 2.6 items 5-9.
- C5 `HubClient` had no session-configuration contract (cache, cookies, redirects, request target, per-request timeout vs `Deadline`). Fixed in 2.5 and 2.6 item 7.
- C6 "Retry same bytes" is wrong for `kid_stale`, `redelivery_limited` (3 per 24 h, `limits.go:293-296`), `session_invalid`, stale notice. Fixed: full send-outcome table and re-seal rule (2.4); notice freshness applies to replies (2.5; `CORE:identity/notice.go:29-31,215`).
- C7 `.needsInput` -> `input-required` would hang a task because follow-ups are not routed in v1. Fixed: not emitted, `ask` removed from peer-origin runs (2.3).
- C46 D4 allowed cleartext http to RFC 1918 in Release with TOFU hub pin. Fixed: https only in Release, cleartext compiled only in DEBUG; ATS claim marked to verify (D4).

Key storage, CryptoKit
- C8 Existing `Keychain.set` is delete-then-add (`App/Sources/Settings.swift:92-102`); copying it risks losing a seed on a kill. Fixed: add-or-update, read-back, order (1.5a item 1).
- C9 `-25308` (locked) must not be read as "missing": it would mint a new AID. Fixed: error taxonomy, no creation from errors (1.5a item 2).
- C10 Keychain survives app deletion, the databases do not. Fixed: identity consistency table and `node.install` marker, I11 (1.5a item 4).
- C11 Backup and restore semantics were unstated. Fixed: intended new identity, no clone, copy and follow-up (1.5a item 5).
- C12 Data-protection class was asserted without a mechanism (default class, `-wal`/`-shm`, capability trap). Fixed (1.5a item 3).
- C13 Key hygiene and the fact that `swift test` on the host cannot test the Keychain. Fixed (1.5a items 6-7, 7.8).
- C14 CryptoKit all-zero DH check. C15 `extract`/`expand` versus `deriveKey`. C16 Ed25519 acceptance differences, both directions. C17 `Data` slice indices. C18 randomness and `systemUptime` (privacy manifest). C19 22-bit PoW in debug builds. All in 1.7.

Pairing
- C20 The invite is the trust root for `owner` and `chk` is only a typo check. Fixed: confirmation step, AID comparison, device auth, host and pin display (3.2a, keys in 5.3).
- C21 `anethi://` is a hijackable custom scheme. Fixed: prefill only (3.2a item 2).
- C22 The hello probe is a real task on a trusting Go node; "Check again" creates another. Fixed: wording, once per pairing, copy `pair.probe.note` (3.3).

Background and lifecycle
- C23 Concurrent wake sources (refresh, intent, foreground) could double-drain: single-flight coordinator (4.1a 1).
- C24 `grace` on `.inactive` would quiesce the engine during the Face ID approval prompt; 25 s was a constant, not `backgroundTimeRemaining` (4.1 table).
- C25 The expiration handler "calls `engine.quiesce()` synchronously" contradicts an `async` protocol method; `setTaskCompleted` once-only rule added (4.1).
- C26 PoW and registration in a BG task: forbidden by Doc10 s13, not stated in the spec (4.1a 2).
- C27 BackgroundTasks does not run on the simulator and the lldb recipe needs an attached debugger: replaced by `-HiSimulateWake` and an honest device-only list (4.1a 4, 7.4).
- C28 Scheduling and failure handling, notification privacy on the lock screen (4.1a 3, 5). C29 protected-data check first, registration in `App.init` also on intent cold launch (4.1a 6-7).
- C48 Wildcard BG identifier [unverified]: SelfTest matches globs, fallback identifier, device check (4.3); intent time tagged [unverified].

Ownership and tooling
- C30 One shared `requests.md`: per-WP files. C31 `pr-body.md` had two authors. C32 No owner for `CommandHub.swift` edits: `ApprovalHooks.swift` added to WP0. C33 `Package.swift` "stanzas only" is not checkable: whole file to WP-B. C34 Pages/MenuSidebar ownership contradiction and drift of a long-lived branch: exception list, `main` freeze for those files, rebase at each merge. C35 `mac.sh`, `project.yml`, `V4Node.xcstrings` parallel edits. C36 `tools/anetvec` untracked with an out-of-repo `replace`; `refs/` absent in worktrees. See 8.0-8.7.
- C37 No statement of where each test can run. Fixed: 7.8. C38 Keychain tests app-hosted (1.5a 7). C39 "kill between decided and ack" cannot be done deterministically from Linux: `NodeFaults` seam (7.5). C40 `RegPow` timing, interop I11 and I12 added (7.5, 7.8).

IME, device, icons, review
- C41 Device model: the connected phone is an iPhone 13 Pro Max (428 pt), not a 375 pt phone; acceptance widths, checklist and 0.3 corrected.
- C42 The send glyph lit on `isComposing` would act on an empty draft; publish rules for commit and end-editing; send-while-composing handled (10.1 item 3).
- C43 The new two-row composer could recreate the `UITextView` and reintroduce the focus loss; identity assertion across expansion; the width arithmetic ties F1 to the owner's symptom (10.1 item 5).
- C44 The fix is only proven at the synthetic UITextInput layer: on-glass exit criterion, DEBUG instrumentation, ordered fallback suspects, lint for the bug class (10.1 items 7-8, 10.4).
- C45 ICON-STD gaps: pixel snapping, Dynamic Type, reduced motion, selected state, non-text contrast, catalogue integrity and attribution (10.3 items 10).
- C47 App Review and compliance gaps: 2.5.4 and 2.3.1 notes, 5.1.2(i) AI data sharing, 1.2 stranger content and a block action, export compliance, missing `PrivacyInfo.xcprivacy`, camera usage string for QR scan, reviewer without a hub (9.1 rows 14-19, 4.3, 9.3 items 6-7).
