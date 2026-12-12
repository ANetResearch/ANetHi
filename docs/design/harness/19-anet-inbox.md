# 19 - ANet Inbox: the phone as a pull device

Status: phase 4 items 4.0, 4.1 and 4.2 of the ANet task routing design are implemented and tested against fakes; no real Inbox, node or hub
has been contacted. Items 4.3 (one QR code) and 4.4 (content-free push wake) are not implemented; their seams are described in section 6.

## 1. What the phone is

The phone is a device of an ANet Inbox with feature `pull` (contract 1.1). The Inbox never calls it. On every wake the phone fetches what the
Inbox queued for it with `inbox.query/1` op `sync`, applies it to the Vault, and answers with `message.send/1`. The Inbox remains the only
arbiter: the phone checks every answer with the same rules first (`InboxPolicy.judge`, a port of the contract's `Judge`, tested against the
Inbox's own `contract/vectors/answer.json`) and sends nothing a surface may not decide.

## 2. Components

| Layer | File | Role |
|---|---|---|
| ANetNode | `CapabilityCall.swift` | Requester-side capability calls (item 4.0): `call`, `callOutcome`, `forgetCall`, `ensureCallPeer`, `isCallPeer`. The TaskDoc follows the Go daemon (`requires[0]` type `capability`, context `args` as JSON); the result's receipt is verified as for tasks. |
| ANetHiBridge | `NodeInboxTransport.swift` | `InboxTransport` over the node: one call per operation, drained until its answer arrives or the deadline; the call is forgotten once read. |
| HiCore | `Inbox/InboxWire.swift` | Contract 1.1 types, pairing text and proof (HMAC-SHA256 over `anet-inbox-pair/1`, base64url), identifiers. |
| HiCore | `Inbox/InboxPolicy.swift` | `judge` and what each surface may offer (`actions`). |
| HiCore | `Inbox/InboxMapping.swift` | Messages to `TaskRecord` steps, `ApprovalRecord`s, questions, conversation lines (pure). |
| HiCore | `Inbox/InboxVault.swift` | Additive tables `inbox_peers`, `inbox_requests`, `inbox_log`, `inbox_seen`; 30-day pruning. |
| HiCore | `Inbox/InboxClient.swift` | `InboxANetClient` actor: pair, adopt, hello, sync, answer, say, cancel, refresh. |
| HiCore | `Inbox/InboxCenter.swift` | Main-actor face for the UI and `CommandHub` (`InboxDeciding`). |
| HiCore | `Inbox/FakeInbox.swift` | An Inbox in memory for tests and scenes; also an `InboxTransport`. |
| App | `Harness/InboxWiring.swift` | Attaches the client to the hub; notifications, categories and their actions. |
| App | `Pages/InboxDrawers.swift` | Question row and drawer, task drawer with conversation and composer, Settings group. |

Local identifiers: tasks `inbt_<key>_<task id>`, approvals `inba_<key>_<ask id>`, questions `inbq_<key>_<ask id>`, where `<key>` is
8 hex characters of SHA-256 of the Inbox AID. An Inbox's node is in the node's peer book with role `allow` and the call-only mark: it is not
an agent for tasks and is not listed among peers, until it is paired for tasks (the mark is lifted).

## 3. Contract use

- Pairing: the text `anet-inbox:1;aid=…;code=…;name=…;exp=…` (Pair drawer, pasted or scanned), then `inbox.pair/1`
  `{proof, devices:[{aid, kind:"phone", name, features, contract:"1.1"}]}`. The code never travels.
- `hello`: `{op:"hello", contract:"1.1", features:["ask","result","status","task","question","multi","pull"], name}`.
- After pairing, `tasks` (state `open`) and `pending` seed what was open before the phone joined.
- `sync`: `{op:"sync", since:<cursor>}` until `more` is false; the cursor is stored only after the messages are applied, and messages are
  applied once by id (`inbox_seen`), so a lost answer costs nothing.
- Answers: `message.send/1` kind `answer`, `reply_to` the ask id, `answer {choice | choices | values | text, scope, until, hold, auth, via}`.
  `via` is `app` in the app and `notification` for notification actions and other remote surfaces. Acknowledgements: `accepted`; a refusal
  `closed` or `expired` records what decided it (`by`, `choice`); any other refusal is shown; a transport failure records nothing.
- The owner's text to a task: kind `text`, `reply_to` the task id; `ack.task` `input` (queued for the agent) or `accepted` (a follow-up).
  Cancellation: kind `task`, `task {op:"cancel"}`.

## 4. Policy on the phone

1. In the app, high risk (risk 2 or `p0raw`) is allowed only with the press and hold, scope `once`.
2. A remote surface may allow at most medium risk, `once`; it may always decline. Three layers enforce it: the high-risk notification
   category has no Allow action; `InboxANetClient.answer` refuses an allowing answer from a remote surface for high risk before anything
   is sent; the Inbox refuses it again (`remote_surface`).
3. `CommandHub` routes an Inbox approval to `InboxCenter.decide` after its own checks (Lock Hi, hold, scopes, Face ID for `timed`). No
   ANetHi trust level or autopilot grant is written for an Inbox's task. Without the Inbox side attached, its approvals are not listed and
   cannot be decided.

## 5. Background and notifications

Every wake of `HarnessRuntime` syncs when an Inbox is paired (`syncInbox`): a full wake up to 25 s of its budget, a foreground poll tick at
most every 6 s (12 s each); the scene leaving (grace) and a continued run do not sync. A paired Inbox counts as paired for scheduling and
makes the foreground poll active. Notifications follow `bg.remind` and are posted only while the app is not in front. Their text is generic
(no agent, computer, task or request text). Identifiers are `chat.anet.hi.inbox.<ref>`; a decided or expired request withdraws its own.
Categories: approval (Allow once, Deny), high-risk approval (Deny), question with free text (Reply, Skip), other question (Skip), task
(none). Every answering action requires the device to be unlocked.

## 6. Next

- 4.3 One QR code: ANet One adds the phone to the Inbox's device group itself; the phone then calls `InboxANetClient.adopt(aid:name:)`
  (ensure peer, `hello`, seed) instead of `pair`. A QR format carrying the Inbox AID and the node invite together is still to be defined;
  `PairDrawer.read()` is where it is recognised.
- 4.4 Content-free push wake, on by default: the relay's push already reaches `PushWakeHost` and `runtime.wake(.notification)`, which syncs
  the Inbox (tested in `InboxRuntimeTests`). Missing: the Inbox (or the relay on its behalf) sending the push when it queues a message for a
  pull device, and the phone registering for it by default.

## 7. Tests and scenes

HiCore `InboxTests.swift` (wire, pairing proof against the Go vector, all answer vectors, policy, mapping, the client against `FakeInbox`);
ANetKit `CapabilityCallTests.swift` and `InboxTransportTests.swift` (two nodes over the in-process hub); app `InboxAppTests.swift`
(runtime sync, notification categories). Scenes with `-HiInboxFake`: `inbox-tray`, `inbox-question`, `inbox-form` (two questions, answers
picked), `inbox-task`, `inbox-conversation`, `inbox-pair`; `-HiFocus 1` brings the keyboard up in the question and task drawers. Large text
sizes are checked with the simulator's own setting (`xcrun simctl ui <device> content_size accessibility-extra-large`): the app's
`-HiDynamicType` reaches pages, not sheets.

Question drawer: options use `ShToggleGroup` (single) and `ShToggleGroupMulti` (multiple), with a check mark in front of each selected answer;
the free-text field of a one-question form and the actions stay in the footer, above the keyboard; the drawer opens at the large detent.
Task drawer: opens at the top (title, what waits for the owner, steps, conversation); only the owner's own message scrolls it.
