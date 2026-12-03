# Resident harness (pi kernel) + native iOS ANet node

Base: `main` (2f58cbf, Track UI already landed). Branch: `harness/resident-node`. Spec: `docs/design/harness/00-spec.md` (background docs 10 to 15 in the same folder).
Size: 266 files, about +37.6k lines, about 46 commits on top of main. The harness is off by default in Release.

## Honest residency statement

The harness is resident in data and state, not in process. iOS does not let this app run continuously.

- The node's identity, mailbox cursor, outbox and the kernel's run journal live on the phone and survive a kill, a reboot and weeks of nothing happening.
- Code runs only when iOS gives it time: while the app is in the foreground, for a short grace period after it goes to the background, on a `BGAppRefreshTask` or `BGProcessingTask` when iOS decides to grant one (usually hours apart, never after a force-quit), through the "Check ANet mailbox" Shortcut, and for a user-started continued run.
- Messages sent to the phone wait on the hub for up to 14 days. A sender may give up earlier (the Go node's default `no_response_after` is 15 minutes), and the sender sees the phone as quiet after an hour without a check-in. The pairing card tells the owner to relax that setting.
- No UI copy promises timing and none uses the words "always running", "24/7", "instant", "real-time", "resident" or "live connection" (lint P9, `scripts/lint-copy.sh`).
- A green simulator run is not evidence that iOS will schedule anything. `BackgroundTasks` is unavailable on the simulator; the device checklist below is the only evidence for that.

## What ships

1. **Native Swift ANet node** (`Packages/ANetKit`: `ANetWire`, `ANetNode`, `ANetBridge`). No gomobile, no embedded Go, no JS. Strict CoreDet CBOR, AID/CID, KEL v2 with witness rot, hand-rolled RFC 9180 HPKE (suite 1) over CryptoKit, seal/open layer 1 with Padme, relayauth v2, session MAC, enc-key sets with epoch ring, hub join, mailbox poll with persist-then-ack, delivery tokens and `/relay/ack` and `/relay/status`, bodies `delegate/message/status/result`, receipts (produce and verify), inbound policy `closed` and `approve`, replay table. Verified against ANetCore golden vectors and against a locally built Go hub and node (interop matrix below).
2. **pi kernel in Swift** (`Packages/HiKit`: `HiAgentCore`, `HiAgent`). Faithful port of pi's agent loop, session journal (`harness.sqlite`), parks and resume, compaction, tool gate with trust cap and taint, approvals as hidden pseudo tasks `hrun_<runId>`, a redaction guard on every outbound model request (peer text is redacted before it reaches DeepSeek, answers are rehydrated), a DeepSeek provider with the existing key handling. Verified against pi goldens generated on Linux (`tools/pi-golden`).
3. **Resident runtime** (`App/Sources/Harness`): `HarnessRuntime` wake coordinator, foreground `PollLoop` (2 s / 20 s / error backoff), grace period on backgrounding, `BGAppRefreshTask` and `BGProcessingTask` handlers, user-started continued runs, `DrainMailboxIntent`, local notifications with counts only, `HarnessHost` assembly (real node and real kernel, built lazily on first use).
4. **UI surfaces**: Agents page "This phone" row; Node, Hub and Background drawers with the honest copy of spec 4.4; Settings > Network (hub address, "Ask me about new senders", Background, and the switch "Reach this phone from my computer"); the Pair drawer (the DEBUG `123456` flow is gone: paste or scan an invite, one confirmation step with the address grouped in fives and the hub identity state, first peer needs device authentication, then a waiting step with the two commands, the card QR and the not-accepted-yet states); Tasks "From <agent>" rows and delivery lines; approvals for real parked runs. Strings in `V4Node.xcstrings`, en and zh-Hans.
5. **Tooling**: `scripts/anet-rig.sh` (local hub 0.3.3 and node 0.3.9, offline build, never a public host), `scripts/interop.sh`, `scripts/lint-bg.sh`, `scripts/check-deps.sh`, `scripts/check-owners.sh`, `scripts/cross-check.sh`, `tools/anetvec` (Go vector generator), `tools/pi-golden` (Node pi goldens).

Default posture: `harness.enabled` is false in Release. Until the owner turns on "Reach this phone from my computer", nothing is built, registered or scheduled; the Agents page and Home are pixel-identical to main below the status bar (checked by screenshot diff on an empty fixture with the harness off). Unpaired devices schedule nothing. The default inbound policy is `closed`; `approve` shows a held item with Allow, Deny and Block, and no stranger text reaches the model before a decision. `trustCap` is 0 for every peer that is not `owner` (stricter than the spec 3.5 table, see decisions).

## Deferred (spec 2.2) and what the phone does instead

| Deferred | Behaviour in this PR |
|---|---|
| Payments (x402) | priced task refused with `not_accepting` |
| MCP serving, `anet.card.get/1`, AgentCard publish | card never published; a card request is dropped |
| Capabilities and grants, `/mailbox/revoke` | never issued; received grants ignored |
| Interaction keys, layer 2, stream previews, `rk` | never announced; preview frames refused |
| Recovery file (Argon2id), restore on a new phone | no UI; identity is lost on reinstall (see decision 7) |
| Federation, P2P, ANetLink, liability tree, reviews, org/blackboard | not ported |
| Hub push / APNs wake | follow-up PR; needs an ANetCore action `push` and a hub change |
| Planned key rotation UI, emergency rot | `Identity.rotate` implemented and tested, no UI |
| TaskDoc predicates, scope clauses, thresholds, floats | delegate carrying them refused `bad_request` |
| Second hub / multi-hub | one hub per node |
| Background URLSession transport | not in this PR |

## Also not done (implementation gaps, not spec deferrals)

- New-sender holds (`approve` policy) do not reach the Approvals page live: `EventMapper` drops `.held` and the frozen contract has no list or decide call for held items. The held approval row would also lack the "wants to send this phone a task" line.
- "Check again" in the Pair drawer removes and re-adds the peer to send a new hello, because the frozen `ANetNodeControl` has no `recheck(aid:)`. It is correct only while that peer is the only one, and a failed re-pair leaves the peer removed.
- `HarnessKernel.deliverAnswer` (answers to `ask`) is not wired: no UI asks the owner a question for a local run. Peer-origin runs have no `ask` tool (spec 2.3).
- The continued-run controller (`BGContinuedProcessingTask`) is built and unit tested but not wired to a Run action in the task UI; where Run lives is a UI decision.
- Background tasks register at launch only, so turning the switch on gives background checks after the next relaunch (the copy says so).
- Scheduled wake rows run with trust cap 1 and `tainted = true` (anything with a side effect asks the owner); the cap at scheduling time is not stored in `h_wake`.
- `NodeBackedANetClient.sendTaskReplaySafe` stays off by default (interop I6 is green, which is the gate; flipping it is decision 8).
- Interop I12 checks that Allow re-verifies the delegate against the hub's KEL, but `anet identity rotate` cannot run without a terminal on the rig, so a real Go-side key rotation is not exercised.
- Mid-conversation system messages are folded, lock-based classes are used instead of actors in places, and `context_edit` is not applied (WP-B deviations, see decisions).
- The Release build's default harness assembly is the real one; the DEBUG-only faux model and the E2E driver are compiled out.

## Test evidence

All commands were run on the integration branch at the commit this file is committed on top of (`00e0076` plus this file). Swift runs on the Mac through `scripts/mac.sh` with its own directory and simulator (`ANETHI_REMOTE_DIR=work/anethi-int`, `ANETHI_SIM="ANetHi INT"`, iPhone 13 Pro Max). Raw logs of this run: `/tmp/m2/*.log`, `/tmp/interop-m2.out`, `/tmp/interop-m2.log` (not committed).

| Command | Result |
|---|---|
| `scripts/mac.sh test kit` | `RESULT kit PASS`. HiCore: `Test run with 228 tests in 36 suites passed`. HiAgent: `Test run with 82 tests in 15 suites passed`. HiAgentCore: `Test run with 2 tests in 1 suite passed`. Fourth target: `Test run with 3 tests in 3 suites passed` |
| `scripts/mac.sh test anet` | `RESULT anet PASS`. ANetWire: `56 tests in 15 suites passed`. ANetNode: `23 tests in 6 suites passed`. Interop target: `1 test in 1 suite passed` (skipped without a rig URL). ANetBridge: `8 tests in 1 suite passed` |
| `scripts/mac.sh test app` | first run: `Test run with 49 tests in 4 suites failed`, one failure `HarnessRuntimeTests.inactiveDoesNothingBackgroundStartsOneGrace` (a test race: the poll loop's first foreground wake against the grace drain; it failed the same way on the earlier base 45da29f). After the test-only fix in `00e0076`: `Test run with 49 tests in 4 suites passed`, `** TEST SUCCEEDED **`, `RESULT app PASS`. One further passing run only; no repeated-run stability check |
| `scripts/mac.sh test design` | `Test run with 79 tests in 11 suites passed`, `** TEST SUCCEEDED **` |
| `scripts/mac.sh build-sim` | `** BUILD SUCCEEDED **` |
| `scripts/mac.sh check-device` (Debug, device SDK, unsigned) | `** BUILD SUCCEEDED **` (Sendable import warnings only) |
| Release simulator build | `** BUILD SUCCEEDED **` (run by the C2/C3 worker on `fe5c009`; not re-run on the final tip) |
| `scripts/lint-ui.sh` | `lint-ui: ok` |
| `scripts/lint-copy.sh` | `lint-copy: ok (619 keys, 127 files)` |
| `scripts/lint-icons.sh` | `lint-icons: ok` (31 unused-icon catalogue warnings) |
| `scripts/lint-bg.sh` | `lint-bg: ok (260 files)` |
| `scripts/check-deps.sh` | `check-deps: ok` |
| `scripts/check-owners.sh <wp> main` | not meaningful on the merged diff (it is per work package, and flags every other package's files); each package ran it on its own branch before merge. Two Menu files and `DebugScenes.swift` were touched by C2 outside its list, logged in `requests-c.md` |
| Secrets scan of `git diff main...harness/resident-node` (`sk-`, `PRIVATE KEY`, `DEEPSEEK_API_KEY =`, `AKIA`, `ghp_`, file names with secret/.env/credential/.p8/.pem) | only hits: the fake redaction fixtures an `sk-` plus alphabet test string in tests, and a comment that names `DEEPSEEK_API_KEY` for the opt-in live test (reads the environment, never prints). No secret file in the diff. File names containing "Key" are the key-ring code and public test vectors |
| Emoji scan of added lines | none; two check marks in `scripts/cross-check.sh` match the Swift test runner's own output glyph |
| External host scan of added lines | no `agentnetwork.org.cn` |
| Main at its tip (077aa6b, from its own clean checkout, Mac dir `work/anethi-mainchk`): `scripts/mac.sh test` and `build-sim` | `Test run with 202 tests in 29 suites passed`, `Test run with 79 tests in 11 suites passed`, `** TEST SUCCEEDED **`, `** BUILD SUCCEEDED **`. The branch already contains main's tip (`git log HEAD..main` is empty) |

### Interop matrix (spec 7.5), fresh rig on port 18089

`scripts/interop.sh twice` with `ANET_RIG_DIR=/tmp/anet-rig-int` (rebuilt offline, `clean` before each round), hub 0.3.3, Go node 0.3.9, loopback only through one ssh tunnel to the Mac:

```
######## ROUND 1: 36 pass, 0 fail
######## ROUND 2: 36 pass, 0 fail
interop twice: both rounds green
```

I1 to I9, I11, I12 green in both rounds; I10 recorded, not asserted: A's task to the stopped phone ended `failed` with `anet.delivery: unconfirmed` after `no_response_after = 1m`. Notes: the I4 sub-case `afterHandedBeforeAck` prints "Go thread did not say confirmed" (not an assertion, the mailbox row count and no-duplicate checks pass); I12 note as above. The rig and the tunnel were shut down afterwards.

### Other runs

- Pairing and a task in each direction against the local rig from the simulator app (C2/C3 worker, earlier tip): pairing `invited` to `active`, Go node A task answered by the phone's real kernel with the faux model, a phone task visible in node A's inbox with "Delivered" on the phone. Evidence under `artifacts/harness/e2e/` (untracked folder).
- `harness-selftest` and `-HiSimulateWake` on the real kernel passed at `fe5c009` (17 earlier checks plus `kernel.real.*`, final line `HARNESSTEST PASS`). On the final tip I could not capture their console output through `simctl launch` (no output reached the log), so they were NOT re-run on this tip. Their logic is also covered by `HarnessRuntimeTests`, which passes.
- Screenshots of every spec 5.5 scene, en and zh, light and dark, at 428 pt and 375 pt: `artifacts/harness/428/` and `artifacts/harness/375/` (64 files each; untracked folder). Contact sheets were viewed by the C2/C3 worker; not every file was opened individually.
- Code review pass: the fix worker reviewed the whole diff against the 8.6 step 3 list (ack-after-persist, no unredacted outbound text, Keychain attributes, no secret in logs, BG identifier sync, trust never raised by a wake, `send_task` replay default, no emoji, no external host) and raised 15 findings, 12 fixed, 1 rejected as designed, 2 partly fixed (see requests files). I did not repeat that review.

## Lead's verification on the final tip

Re-run by the lead on the final tip (`67f3251` + this file), Mac dir `work/anethi-int`:

- Repeated `scripts/mac.sh test app` exposed two intermittent failures, both real races, now fixed in `67f3251`:
  - `NodeSurfaceTests.policySwitchReachesTheNode`: the attach-time status snapshot could overwrite a newer refresh (the "Ask me about new senders" switch could flip back). Fixed with a status generation counter in `NodeModel`.
  - `HarnessRuntimeTests.graceExpirationQuiescesOnceAndEndsTheTaskOnce`: a grace period beginning right after activation could stop the poll before the activation started it, so the foreground poll kept running in the background and a second quiesce was possible. `WakeHost` now waits for the pending activation before stopping the poll.
- After the fix: `test app` 8 runs in a row, `RESULT app PASS` every time (49 tests).
- `test anet`: `RESULT anet PASS` (ANetWire 56, ANetNode 23, interop target 1, ANetBridge 8). `test kit`: `RESULT kit PASS` (HiAgent 82, HiAgentCore 2, plus HiCore).
- `build-sim` and `check-device`: `** BUILD SUCCEEDED **`. `lint-ui`, `lint-icons`, `lint-copy` (619 keys), `lint-bg`: ok.
- UI: the red dot next to "Hi" in the menu header and on a healthy "This phone" row are gone; red now only means something waits for the owner.
- Interop was not re-run by the lead; the matrix above is from the merge owner's fresh-rig run on this branch before these UI and race fixes (no protocol code changed since).

## Device checklist (spec 9.2), all unchecked

The device is the owner's iPhone 13 Pro Max (428 pt). Nothing below has been run.

Track UI:
- [ ] Pinyin: type one full line of at least 17 characters with candidate-bar taps, then 9-key, Zhuyin or handwriting if used; keyboard never drops; the send glyph lights as soon as there is text or a composition.
- [ ] Composer: zh line holds at least 20 characters at 428 pt (this phone) and 17 at 375 pt (simulator); plus and send buttons reachable; no layout jump when the first line wraps; the keyboard does not drop when the composer expands on focus.
- [ ] Trigger icon has no dot; pressed state visible; chrome does not dim while typing.
- [ ] Icons: gallery page `gallery-icons` on glass at 1x look (stroke weights 1.5/1.75/2.0 read evenly), dark mode, Dynamic Type large.
- [ ] Approval screen: Approve/Deny equal pair; hold-to-confirm still works with VoiceOver.

This PR:
- [ ] Release/TestFlight build with `harness.enabled` default off behaves as today; Agents page unchanged when unpaired.
- [ ] Pair with the owner's own computer through the owner's own hub (https): invite scan and paste, `anet peers trust`, hello probe goes `awaitingTrust` then `active`; unpair.
- [ ] Task both ways: phone to computer, computer to phone; receipt verified; Approvals shows a real parked approval with Face ID.
- [ ] Background App Refresh on/off wording; lock state: reboot without unlock, then unlock once, first refresh succeeds (`bg.locked` copy).
- [ ] Real `BGAppRefreshTask` over a night on power: log `os_log` category `harness`, read with Console; record how often it ran.
- [ ] `BGContinuedProcessingTask`: start a long run, press Home, confirm system progress UI, progress moves, Cancel gives "Paused", force-quit cancels silently; screen locked with 10 sequential DeepSeek requests. (The Run action is not wired yet, see gaps; this item needs it or a debug trigger.)
- [ ] Shortcuts: "Check ANet mailbox" run by hand and as a "charger connected" automation. (`DrainMailboxIntent` is not yet in `appShortcuts`, see requests-c.md.)
- [ ] Force-quit then wait: confirm nothing runs (and the copy says so). Low Power Mode and Background App Refresh off: status line text.
- [ ] Clock skew: set the phone clock +10 min; status shows skew; fix and recover.
- [ ] Notifications: permission requested only when `bg.remind` is turned on; no emoji in notification text.
- [ ] Airplane mode mid-run: run parks and resumes (sleep 60 s) rather than failing.
- [ ] A 2-week offline claim is not tested; only the copy is reviewed.
- [ ] Identity: reinstall the app and confirm the new-address notice and that the old AID is not reused; with the phone locked after a reboot, a refresh wake must not create a key or schema (check the `harness` log for `protectedDataUnavailable`).
- [ ] Pairing: a pasted invite and an `anethi://pair` link opened from Safari both stop at the confirmation step and never pair by themselves.
- [ ] Notifications: lock screen text shows a count only (no peer name, no task text).
- [ ] `BGContinuedProcessingTask` with the wildcard identifier: submit once, record whether the system accepts `chat.anet.hi.run.*`.

## Open decisions for the owner, with the lead's defaults (2026-12-02)

Spec 9.3 (the PR ships the defaults; overrule any of them):

1. DeepSeek key: default is that it stays where it is today (Info.plist via `Config/Secrets.xcconfig`). The provider takes a `GatewayAuth` closure, so moving it behind a gateway later is a swap, not a rewrite.
2. Hub push (APNs wake): follow-up PR; needs a hub change and an ANetCore signed action, and someone to operate the push gateway and hold the `.p8`. No default is needed for this PR.
3. Keychain and database protection class `AfterFirstUnlock`: accepted for the node and journal (the minimum for background wakes). Check it against `ANetHi-privacy.md`.
4. Marked-text publishing policy: decided in Track UI; revisit only if the send glyph feels wrong on the device.
5. Ownership of the first paired peer: becomes `owner` only after the on-phone confirmation with device authentication; `trust` peers never drive write tools (their trust cap is 0).
6. Compliance declarations ship as drafts and need the owner's answers: `ITSAppUsesNonExemptEncryption` and the annual self-classification, the App Store privacy-label answers for user content shared with a third-party AI provider (draft value `OtherUserContent`), and whether a reviewer demo hub is provided. Also: the Share and Widgets extensions do not have privacy manifests yet.
7. Loss of identity on reinstall or a new phone: accepted for v1. Say if the owner wants the `rs` phrase export before release.

Raised by the work packages (lead's suggested default in brackets):

8. When `sendTaskReplaySafe` may be turned on [keep it off; I6 passes, turn it on after the device test of two-way tasks].
9. Accept `trustCap` 0 for non-owner peers, stricter than the spec 3.5 table [accept].
10. Accept WP-B's deviations: system-message folding, lock-based classes instead of actors, `context_edit` not applied [accept for this PR].
11. Rename the `ANetNode` types that collide with HiCore (`NodeState`, `HubURLPolicy`) [not in this PR].
12. Add `recheck(aid:)` and a held-item list and decide call to the frozen node contract, so "Check again" and live new-sender approvals work [follow-up PR].
13. Where the Run action for continued runs lives in the Tasks UI [follow-up PR].
14. Unattended wake runs capped at trust 1 with `tainted = true`, or store the cap at scheduling time in `h_wake` (a schema change) [keep the fixed cap for now].
15. Bless the three files C2 edited outside its list (`MenuState.swift`, `V4Root.swift`, `DebugScenes.swift`) [bless].
16. Whether `requests-ui.md` items 1 to 3 go to WP0 or WP-C [follow-up].
17. Whether I12 should be re-run with a real Go-side key rotation on a rig with a terminal [follow-up].

## For reviewers

- Start with `docs/design/harness/00-spec.md`; the ownership map is `docs/design/harness/owners.txt` and open requests are in `docs/design/harness/requests-*.md`.
- The PR is large by construction (three disjoint packages merged into one branch); the merge commits show the seams.
