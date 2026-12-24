# 19 - ANet Inbox: the phone as a pull device

Status: phase 4 items 4.0 to 4.3 of the ANet task routing design and the phone side of 4.4 (the Inbox's wake, push wake on by default,
paired computers in Settings) are implemented and tested against fakes; no real Inbox, node, hub, push relay or ANet Local has been
contacted. Deploying the hub's push relay is the owner's decision and outside this note (section 7). The phone side of contract 1.2
(Claude Code sessions, their turns, the compact transcript, resume, scope `session`) is implemented and tested against `FakeInbox`
(section 9); the Inbox side is built separately.

## 1. What the phone is

The phone is a device of an ANet Inbox with feature `pull` (contract 1.1). The Inbox never calls it with messages; it may wake it (section 7).
On every wake the phone fetches what the Inbox queued for it with `inbox.query/1` op `sync`, applies it to the Vault, and answers with `message.send/1`. The Inbox remains the only
arbiter: the phone checks every answer with the same rules first (`InboxPolicy.judge`, a port of the contract's `Judge`, tested against the
Inbox's own `contract/vectors/answer.json`) and sends nothing a surface may not decide.

## 2. Components

| Layer | File | Role |
|---|---|---|
| ANetWire | `InboxWake.swift` | An Inbox's wake (item 4.4): what makes a capability call a wake, read the same way by the node and the notification extension. |
| ANetNode | `CapabilityCall.swift` | Requester-side capability calls (item 4.0): `call`, `callOutcome`, `forgetCall`, `ensureCallPeer`, `isCallPeer`. The TaskDoc follows the Go daemon (`requires[0]` type `capability`, context `args` as JSON); the result's receipt is verified as for tasks. Item 4.4: `takeInboxWakes`, `pruneWakes`, the wake's answer (`doneResult`). |
| ANetNode | `ReceivePipeline.swift` | Item 4.4: an Inbox's wake is answered and kept only as the Inbox's AID and counter; a call-only peer hands the phone no other capability call. |
| ANetHiBridge | `NodeInboxTransport.swift` | `InboxTransport` over the node: one call per operation, drained until its answer arrives or the deadline; the call is forgotten once read. |
| HiCore | `Inbox/InboxWire.swift` | Contract 1.1 types, pairing text and proof (HMAC-SHA256 over `anet-inbox-pair/1`, base64url), identifiers. |
| HiCore | `Inbox/InboxPolicy.swift` | `judge` and what each surface may offer (`actions`). |
| HiCore | `Inbox/InboxMapping.swift` | Messages to `TaskRecord` steps, `ApprovalRecord`s, questions, conversation lines (pure). |
| HiCore | `Inbox/InboxVault.swift` | Additive tables `inbox_peers`, `inbox_requests`, `inbox_log`, `inbox_seen`; 30-day pruning. |
| HiCore | `Inbox/InboxClient.swift` | `InboxANetClient` actor: pair, adopt, hello, sync, answer, say, cancel, refresh. |
| HiCore | `Inbox/InboxSessionClient.swift` | Contract 1.2: `sessions`, `session`, `transcript`, `entry`, the watched conversation's poll, resume (section 9). |
| HiCore | `Inbox/InboxTranscriptLayout.swift` | The compact transcript's rows: turn headers, subagent work folded under its Task or Agent call (pure). |
| HiCore | `Inbox/InboxCenter.swift` | Main-actor face for the UI and `CommandHub` (`InboxDeciding`). |
| HiCore | `Inbox/FakeInbox.swift` | An Inbox in memory for tests and scenes; also an `InboxTransport`. |
| App | `Harness/InboxWiring.swift` | Attaches the client to the hub; notifications, categories and their actions. |
| App | `Pages/InboxDrawers.swift` | Question row and drawer, task drawer with conversation and composer, Settings group. |
| App | `Pages/InboxSessionDrawers.swift` | Session row, session drawer (turns, composer, "Continue on"), conversation drawer (section 9). |
| App | `Harness/LocalPairing.swift`, `Pages/LocalComputersGroup.swift` | Pairing with ANet Local (4.3); the paired computers in Settings (`LocalComputers`, 4.4). |

Local identifiers: tasks `inbt_<key>_<task id>`, approvals `inba_<key>_<ask id>`, questions `inbq_<key>_<ask id>`, where `<key>` is
8 hex characters of SHA-256 of the Inbox AID. An Inbox's node is in the node's peer book with role `allow` and the call-only mark: it is not
an agent for tasks and is not listed among peers, until it is paired for tasks (the mark is lifted).

## 3. Contract use

- Pairing: the text `anet-inbox:1;aid=…;code=…;name=…;exp=…` (Pair drawer, pasted or scanned), then `inbox.pair/1`
  `{proof, devices:[{aid, kind:"phone", name, features, contract:"1.1"}]}`. The code never travels.
- `hello`: `{op:"hello", contract:"1.2", features:["ask","result","status","task","question","multi","pull","session","transcript","resume"], name}`.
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
most every 6 s (12 s each); the scene leaving (grace) and a continued run do not sync. An Inbox's wake asks for exactly this sync
(section 7). A paired Inbox counts as paired for scheduling and
makes the foreground poll active. Notifications follow `bg.remind` and are posted only while the app is not in front. Their text is generic
(no agent, computer, task or request text). Identifiers are `chat.anet.hi.inbox.<ref>`; a decided or expired request withdraws its own.
Categories: approval (Allow once, Deny), high-risk approval (Deny), question with free text (Reply, Skip), other question (Skip), task
(none). Every answering action requires the device to be unlocked.

ANet Hi 0.3.1 (rings, section 10): before posting its own notice the client checks the ring ledger and posts nothing for an item a ring
already announced. The app's notices follow the previews switch (`RingPrefs`, on by default): with previews on, the agent and the request
or result text are shown, folded to one line without control or format characters; with previews off, the words name the kind only.
An approval offers Allow only when previews are on, the whole request is shown (`InboxNotice.complete`: no `detail`, no preview, not a
plan, unchanged by the folding) and its risk is below 2; otherwise Deny only, as on a ring's banner. Each notice carries `anet.ref`
in `userInfo`. A withdrawal also removes delivered rings whose verified reference matches. Opening a task withdraws its result
notices.

## 6. One QR code (4.3)

ANet Local 0.3.2 (local-core-api, "同一配对码加入 ANet Inbox") adds `ia`, `in` and `ic` to its pairing code
`anet-local://pair?v=1&k=phone&…&e=<e>` and `inbox {aid, name, contract, member}` to the `/v1/pair/confirm` answer; ANet Local adds the
phone to the Inbox's device group (kind `phone`, contract 1.1, `pull`) before it answers.

- `Packages/ANetLocalClient` is the ANetCard package (`apps/anet-local-client` at e0767a6), vendored, with the 0.3.2 additions:
  `PairingOffer.inbox` (all three parameters, a valid AID, contract 1.x with x >= 1; otherwise nil, and the offer stays valid),
  `PairedComputer.inbox` (`PairedInbox.confirmed`: a missing `member` reads as false), `PairingOffer.isValidAID`.
- The Pair drawer recognises the code (`PairDrawer.read()`), shows one confirm step naming the computer and, when the code names one,
  its Inbox, and runs `LocalPairingFlow`: the pairing sends this phone's node AID as `card_aid` when it is a valid AID; the Inbox is
  adopted (`InboxANetClient.adopt`: `hello` and the first fetch, never `inbox.pair/1`) only when `member` is true and the AID was sent,
  under the confirmation's AID and name. Otherwise the computer is paired and the Inbox is shown as not joined, with "Pair the Inbox"
  leading to the Inbox's own pairing text (`anet-inbox pair`).
- `adopt` gives the adoption up when `hello` is refused (`not_owner`) and keeps it when `hello` gets no answer (ANet Local registered
  the phone with `pull`, so the next sync works).
- An old code (no `ia`, `in`, `ic`) pairs with ANet Local only, as 0.3.1 does. The pairing lives in the Keychain (this device only).
  Info.plist: `NSBonjourServices` `_anet-gw._tcp`; the local network text names ANet Local.

## 7. Push wake (4.4, phone side)

ANet Inbox 0.3.0-dev (contract 1.1, "Waking a phone that fetches"; `internal/core/wake.go`) wakes a pull phone with one `message.send/1`
call whose arguments are `{"kind":"wake","n":<n>}` (no id, text, thread or file), at most once per `phone_wake_every_s` (120 s by default)
while the owner's `phone_wake` switch is on. The call lands in the phone's hub mailbox like any mail; the hub's push relay, where it is
deployed, turns that mail into a content-free APNs wake (`PushWakeHost`, `runtime.wake(.notification)`).

- Recognition (`InboxWake.read`): the capability `message.send/1` and `kind == "wake"`. Every other member is ignored, as the contract asks
  of receivers, and never read as content; `n` is read only as a positive integer and is logged only in debug builds (category `inbox`).
- The node (`ReceivePipeline`) admits a wake from a peer whose role accepts tasks (an adopted Inbox is in the book with role `allow`);
  a stranger's wake is refused with `not_accepting` and never held, a denied peer's with `denied`. An admitted wake produces no task,
  no node event, no stored message and no notification. It is answered at once with a completed call whose answer is `{}` and a signed
  receipt (the Inbox does not read the answer, does not repeat the call, and logs a failure only); the answer and its interaction row
  are removed once delivered, refused or given up, and after a day in any case (`pruneWakes`). Only the Inbox's AID and the last counter
  stay in memory until the app takes them (`takeInboxWakes`). A call-only peer (an Inbox) hands the phone no other capability call: it is
  refused with `capability_not_public`, so it can never become a task.
- The runtime (`syncInbox`): a sync answers every wake taken before it. A wake that arrives while a background wake's sync runs (the
  sync's own calls drain the mailbox) gets one more pass of that Inbox only (`sync(only:)`), within the same window and only when 6 s are
  left (`inboxPassMinimum`). In the foreground a wake waits for the next tick after the 6 s spacing; in grace and in a continued run it
  waits for the next sync. A wake is no mail: `DrainReport.inboxWakes` is subtracted before "mail found", so it neither posts the
  "messages waiting" reminder nor resets the refresh backoff; reminders come only from what the sync applies.
- Registration (owner decision 2026-12-12; since ANet Hi 0.3.1 it governs mailbox pushes, while Inbox alerts are rings, section 10):
  while at least one ANet Inbox is paired the phone registers with the push relay for silent
  wakes only (`PushCenter.topics`: `wake`, never `alert`), so the relay never shows a generic banner for Inbox traffic (an extension
  cannot suppress an alert without Apple's filtering entitlement), and the extension holds no key copy. After the wake's sync the app
  posts its own Inbox notice under the existing rules (`bg.remind`, not in front, content-free text). Without an Inbox the registration
  is as before (`wake`, plus `alert` with reminders on). `InboxCenter.onPairedChange` (the first Inbox paired or adopted, the last one
  removed) and the reminder switch re-register; `InboxWiring.pushFollows` also checks once when the client is attached. The Background
  drawer says, with an Inbox paired, that reminders come from the app after it fetches and may arrive later than a direct alert, because
  iOS limits silent wakes (`bg.remind.inbox`; the relay sends silent wakes at most every 15 minutes per device, design 18).
  The drawer's wording of `bg.remind.inbox` now says that these silent reminders cover the other fetched messages, while the computer
  announces results and requests itself (section 10).
- The notification extension (`MailPeek`) never announces a wake as a task (`.other`), for a phone that still receives alerts.
- Push wake is on by default (owner decisions 2026-12-04 and 2026-12-12): `HarnessSettings.pushWake` is true unless the owner set it, and
  only the owner's own choice in the Background drawer is stored, so an earlier explicit choice is kept. `bg.push.d` says that the wake
  carries no content and that Apple and the hub's operator see only that the phone was woken.
- Settings lists the computers paired through ANet Local (`LocalComputersGroup`, after the ANet Inbox group, shown while one is paired):
  name, host, paired date and the Inbox adopted with it while the phone still has that Inbox. Remove opens a confirmation in place; it
  forgets the pairing (`unpair(notifyComputer: true)` tells the computer when it can be reached) and removes the adopted Inbox only when
  the owner turns that on in the same confirmation (off by default). The client keeps one pairing per phone, so the list has one row at
  most today.

Not yet exercised against a running relay or a real Inbox; the tests use the registrar's scripted HTTP and fakes.

## 8. Tests and scenes

HiCore `InboxTests.swift` (wire, pairing proof against the Go vector, all answer vectors, policy, mapping, the client against `FakeInbox`);
ANetKit `CapabilityCallTests.swift` and `InboxTransportTests.swift` (two nodes over the in-process hub), `InboxWakeTests.swift` (4.4: what
reads as a wake, the answer and what is kept, other members, other calls of an Inbox, a stranger's wake), `NotifyTests.swift` (a wake is
never announced as a task); app `InboxAppTests.swift` (runtime sync, notification categories; 4.4: a wake asks for the sync and nothing
else, a late wake's pass in the same window, no pass without time, the foreground spacing, grace, the budget), `InboxWakeSettingsTests.swift`
(4.4: push wake on by default with an earlier explicit choice kept; paired computers, their Inbox, removal with and without it, a failed
removal), `PushCenterTests.swift` `PushInboxTopicsTests` (the topics for every combination of Inbox, reminders and push wake; re-registration
at the first pairing, the last removal and the reminder switch), `InboxAppTests` (no generic notice beside the Inbox's own), `LocalPairingTests.swift` (4.3: old and new codes, member true, false or missing, an older
answer without `inbox`, no own AID, refused and unreachable adoption, adoption exactly once); `ANetLocalClientTests` `InboxOfferTests`
(parsing, percent-encoded Chinese names, confirmation answers, credentials stored before 0.3.2); `scripts/mac.sh test local`. Scenes with `-HiInboxFake`: `inbox-tray`, `inbox-question`, `inbox-form` (two questions, answers
picked), `inbox-task`, `inbox-conversation`, `inbox-pair`, and for 4.3 `local-pair`, `local-pair-old`, `local-pair-notjoined`, `local-pair-hint` (no `-HiInboxFake` needed), and for 4.4 `settings-computers`, `settings-computers-confirm`
(with `-HiInboxFake -HiScrollTo settings-inbox`), `bg-drawer` and `bg-drawer-inbox` (with `-HiInboxFake`); `-HiFocus 1` brings the keyboard up in the question and task drawers. Large text
sizes are checked with the simulator's own setting (`xcrun simctl ui <device> content_size accessibility-extra-large`): the app's
`-HiDynamicType` reaches pages, not sheets.

Question drawer: options use `ShToggleGroup` (single) and `ShToggleGroupMulti` (multiple), with a check mark in front of each selected answer;
the free-text field of a one-question form and the actions stay in the footer, above the keyboard; the drawer opens at the large detent.
Task drawer: opens at the top (title, what waits for the owner, steps, conversation); only the owner's own message scrolls it.

## 9. Contract 1.2: sessions, turns, transcript, resume

The phone groups an Inbox's Claude Code work by session. A session is the agent's conversation on one computer and directory; each turn
is a task (`task.session`, `task.turn`), so answers, texts, cancellation and notifications of a turn work as in contract 1.1.

The contract in effect is the lower of the phone's (1.2) and the one the Inbox reports as its own in the `hello` answer
(`inbox.contract`). Queries (`inbox.query/1`) of 1.2 are sent only while it is 1.2 or later (`InboxWire.servesSessions`):

| Operation | Arguments | When |
|---|---|---|
| `sessions` | `state:"recent"`, `limit:50` | After pairing (before `tasks` and `pending`) and on every refresh of the Tasks page. |
| `session` | `id`, `before` (the lowest turn number held), `limit:20` | When a session is opened; older turns on request. |
| `transcript` | `session`, `before` or `after` (never both), `limit` at most 100 | Newest page when the conversation opens; `before=<first>` when the owner scrolls to the top; `after=<last>` at the foreground tick. |
| `entry` | `session`, `seq` | When a tool row is opened and the entry is not cached (or its tool still runs). The answer is flat: the entry's members with `input` (a string), `diff`, `output` and `input_cut`, `diff_cut`, `output_cut`; each part that was shortened says so under it. |

Storage (Vault, additive): `inbox_sessions`, `inbox_turns`, `inbox_transcript` (one row per entry), `inbox_transcript_state` (first, last,
older pages available, fetch time, gone), `inbox_entries`. Sessions and turns are pruned 30 days after their last change, transcript
entries and opened entries 30 days after they were fetched. A refusal `transcript_off` or `sessions_off` purges every cached transcript
of that Inbox and marks its sessions as not shared (`sessions_off` also as not resumable); `transcript_gone` keeps what was fetched and
marks it; `unknown_session` forgets the session's cache; `bad_op` (a feature not declared, or an older Inbox) and `unknown_request` (no
such entry) leave the cache as it is. Removing the Inbox removes all of it.

The stored messages that `tasks`, `pending` and `get` return carry no session members in their task object: session, turn, prompt and
origin are read from the sync's deliveries and from `sessions` and `session`. After pairing, `sessions` runs before `tasks` and
`pending`, so a request seeded from `pending` joins its session through the turn that `sessions` named.

Fetch rules: transcripts and entries are fetched only in the foreground (`background: true` returns `skipped` before any call). A
background wake (refresh, push, the Inbox's wake) syncs messages only. The foreground tick (every 6 s, section 5) fetches `after=<last>`
for the conversation on screen (`watch`) while its session works, and once more after it stops working, so the last reply is shown. A failed fetch leaves the cache as it was and the session screen shows "<computer> not reachable since <time>" with the time
of what is shown.

Messages move sessions without a query: a turn's `started` status makes the session work, an `ask` makes it wait, its `close` (or the
phone's own accepted answer) returns it to work, a `result` or `done` makes it idle (an ended session stays ended), a `step` status sets the
tool line, a milestone the step line.

Screens:

- Tasks page: one row per session (title, computer and directory, state, the last reply or tool line, time); a turn's task row is not
  listed separately. Working and waiting sessions are under Active; idle and ended sessions of the last 7 days under Done.
- Session drawer: title, status line, "Show conversation" (or, when the Inbox does not share transcripts, one line stating that the owner
  of that computer can turn sharing on in ANet Inbox), then the turns (prompt or system event, steps, lines, the tool line while working,
  result), then what waits for the owner. The composer sends to the latest turn; for an idle or ended session that is `resumable` it reads
  "Continue on <computer>" and sends `resume: true`. An ended session that is not resumable shows a note instead of the composer.
- Conversation drawer: entries by role, newest at the bottom; earlier pages load at the top; tool rows are collapsed and open to the
  entry (input, diff, output when shared); subagent work is folded under its Task or Agent call; thinking never appears.
- Approvals: a request whose `scopes` include `session` offers "Allow for this session" in the app (never in a notification). The Inbox
  offers the scope only to a device that declared contract 1.2 with `session`, and only for medium risk or lower; the phone checks the
  same bound before it sends the answer.
- Each refusal has one formal line: `resume_off`, `session_busy`, `unknown_session`, `no_agent`, `sessions_off`, `transcript_off`,
  `transcript_gone`, `unknown_request`, and `bad_op` ("Not supported by this computer's ANet Inbox."). Where the app explains how to
  turn a switch on, it names the owner's command: `anet-inbox policy set transcripts compact`, `anet-inbox policy set resume true`.

Resume: kind `text`, `reply_to` the latest turn's task id (the Inbox resolves the session from it), `resume: true`; the call may wait
30 s. The phone writes nothing as sent until the acknowledgement. `ack.resumed: true` makes the session work again; `ack.task` stays a
state word (`accepted`) and the new turn's id is `ack.task_id`, which becomes the turn with the text as its prompt. When the turn did
not start within the Inbox's 10 s wait, `task_id` is absent and the turn arrives with the next sync (its `started` status carries the
session). Refusals `resume_off`, `session_busy`, `unknown_session`, `no_agent`, `sessions_off`, `bad_op` (from the capability call or
`ack.reason`) are shown in the composer. A text to a turn that is still open is ordinary input whatever the flag.

Tests: HiCore `InboxSessionTests.swift` (wire and lenient decoding, mapping, layout, scope `session`, pairing seeds sessions, a 1.1 Inbox
is not asked, turn and session paging, transcript paging, entries, purge, gone, unreachable, pruning, fetch rules, resume and its
refusals, removal); app `InboxSessionAppTests.swift` (the runtime's background wakes make no transcript call, the foreground tick does;
the screens' words). Scenes with `-HiInboxFake`: `inbox-sessions`, `inbox-session`, `inbox-session-resume`, `inbox-session-off`,
`inbox-transcript`, `inbox-transcript-edit`.

## 10. Rings: audible notifications of ANet Inbox 0.4.1 (contract 1.3, ANet Hi 0.3.1)

An Inbox with the feature `ring` sends the phone an alert push of its own for a finished task, a failure and every request (design
"Audible push", revision 2, 4.3). The relay side and the secrets are in design 18 section 10.5; this section covers the client and the app.

| Part | Where | What it does |
|---|---|---|
| Declaration | HiCore `InboxRingClient.swift` | `hello` carries `ring {key, url, seq}` per Inbox while `InboxRingSource.wantedTag` names a tag; the reports of `hello` and `sync` decide whether to declare again, to register again, or to warn. |
| Source | App `Harness/Push/RingCenter.swift` (`RingSource`) | Answers HiCore: the tag only after the relay holds the hash, a declaration with a rising `seq`, the reports (rotation end, retirement), and the ledger's record of a ring. |
| Extension | `Extensions/Notify`, ANetNotify `RingRun` | Opens the ring with the keys of the shared group, words it, sets sound, interruption level, category and a verified `userInfo` (`anet.ref`, `anet.inbox`, the request fields, a MAC). A ring it cannot open (device locked before first unlock, keys missing) shows generic words with sound and keeps the sealed body. |
| Taps and answers | App `Harness/InboxWiring.swift`, `Push/AppDelegate.swift` | Acts only on a reference from a `userInfo` whose MAC verifies with the shared collapse key; a forged reference opens the app and nothing else. An answer from a ring's banner is sent from the ring's fields at once (`answer(ring:)`), without waiting for a sync, inside a background-task assertion; the banner is removed only when the Inbox took the answer or the request had ended. |
| Failure banners | `RingCenter.reopenFailures`, `InboxANetClient.repost`, `InboxANetClient.ringItem` | After a wake whose sync of that Inbox answered and fetched everything waiting (`InboxSyncReport.synced`), a banner that could not be opened is opened again with the keys now readable. In the background the item is posted again as the app's own notice when it is still open. The generic banner is removed only when that notice was posted, the ring was a close, or the request or task is settled (the ledger's close record, or the Vault holds the request as answered, closed, cancelled or expired, or holds the task of a result). It stays for a request the Vault does not hold yet (4.3.8). |
| Shown in front | `AppDelegate.willPresent` | A ring shown while the app is in front made no sound; its sound record is cleared, so the burst rule does not silence the next one. |
| Cadence | `PollLoop` | While an Inbox is paired the live channel's tick waits at most 10 s for the doorbell (instead of 300 s), so tasks that start outside a session appear within about 10 s. |

Background drawer (with an Inbox paired): "Notify me when a task finishes, fails or needs me" (on by default) and the warnings of design
18 section 10.5, with a button that opens iOS Settings when a system setting is the cause; after the reminder switch, "Show previews" (on
by default; Lock Screen display follows Show Previews in iOS Settings), shown whenever an Inbox is paired because it governs the rings and
the app's own reminders alike. Strings are in `V4Node.xcstrings` (`bg.alerts`, `bg.previews`, `bg.ring.warn.*`), en and
zh-Hans.

Tests: HiCore `InboxRingTests` (declaration, reports, ledger check, answer from a ring, closes of unknown requests, failure banners,
completeness of a notice); ANetKit `RingTests` (vectors, opening, words, categories, ledger, reopening a failure banner); app
`RingCenterTests`, `RingResponseTests`, `InboxNoticeRingRuleTests`, `PushRingTests`, `PushRegistrarRingTests`, and the PollLoop cadence in
`HarnessRuntimeTests`.
