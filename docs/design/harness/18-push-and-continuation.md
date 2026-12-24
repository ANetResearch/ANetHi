# 18 - Push and continuation: keeping a local run going until it finishes

Status: design plus a working relay (`server/push/`), not deployed. Scope: iOS 26 deployment target (`project.yml:5-6`), iOS 27.2 SDK checked.
Owner goal (2026-12-03): the user's task keeps running locally on the phone, as far as iOS allows, until it finishes. A push server is allowed on `emax.anet.chat`; the default hub is `https://hub.agentnetwork.org.cn` (open source ANetHub).

Every claim is marked. `[verified: X]` means I read X (a header in the Xcode 27.2 iPhoneOS27.2 SDK on the Mac, an Apple documentation page fetched 2026-12-03, the ANetHub 0.3.3 / ANetCore 0.16.1 source, or a command I ran). `[unverified]` means memory, a secondary source, or something only a device can show. Apple pages are cited by title; they were fetched from `developer.apple.com/tutorials/data/documentation/...` (the Mac's proxy at 127.0.0.1:1089 was not up, the Linux box reached Apple directly).

Companion docs: `10-anet-protocol.md`, `11-anet-hub.md`, `12-pi-kernel.md`, `13-ios-residency.md` (section 6 of that doc sketched a hub-side push; this doc replaces it with a relay that needs no hub change).

## 0. Verdict

1. Nothing on iOS runs a third-party agent indefinitely. The honest goal is "the run reaches the end if the user does not force-quit the app and the phone is not dead", with a clear fallback when it cannot. [verified: Apple docs, below]
2. The strongest local mechanism is `BGContinuedProcessingTask`, for a run the user starts. The background URLSession chain, which looked attractive, is much weaker than it seems: Apple documents a rate limiter whose delay grows with every relaunch, and a transfer started from the background is treated as discretionary. Use it to carry one in-flight model call across a suspension, not as the engine of a long run. [verified: Apple doc "Downloading files in the background"]
3. Push is a hint channel, not a runtime. A silent push gives about 30 s, at most two or three an hour, none after a force-quit. An alert push with a Notification Service Extension (NSE) gives about 30 s even when the app is not running, and can show real text after decrypting on the phone. Live Activity pushes change what the lock screen shows; they do not run our code. [verified: Apple docs]
4. The relay is built and tested: `server/push/` (Go, 2 direct dependencies, 7 packages with tests, one end-to-end test against a real local hub 0.3.3 and a fake APNs). It learns of new mail by reading `hub.db` read-only through a tiny helper, so no hub change is needed. It cannot be proven against real APNs until the owner creates the key (section 7).
5. Recommended combination: foreground, then `BGContinuedProcessingTask`, then a single-hop background URLSession bridge, with APNs nudges for mail and approvals, park-and-resume on network loss, and delegation to the user's own computer agent as the only path that survives a force-quit (section 3.3).

## 1. What pushes can and cannot do on iOS 26/27

### 1.1 Background (silent) push

| Fact | Source |
|---|---|
| Payload `aps` has only `content-available: 1`; `apns-push-type: background`; `apns-priority: 5`; priority 10 is an error | [verified: Apple docs "Pushing background updates to your app", "Sending notification requests to APNs"] |
| Needs Background Modes "Remote notification" (`UIBackgroundModes` `remote-notification`) | [verified: same] |
| Low priority, delivery not guaranteed, may be throttled "if the total number becomes excessive"; "don't try to send more than two or three per hour" | [verified: same] |
| The system may hold one and deliver the newest only; a force-quit discards the held one; launching the app delivers it | [verified: same] |
| The app has 30 s to work and call the completion handler; entry point `application(_:didReceiveRemoteNotification:fetchCompletionHandler:)` | [verified: same; SDK `UIApplication.h:443-446`] |
| APNs keeps one stored notification per bundle id, usually the latest; payload at most 4096 bytes; `apns-collapse-id` at most 64 bytes | [verified: Apple doc "Sending notification requests to APNs"] |
| A user who disables Background App Refresh or Low Power Mode makes wakes rarer | [unverified] |

Consequence: a silent wake is a hint that "there may be mail"; the app must treat it as optional and drain the mailbox on every other opportunity too. The relay sends at most one per device per 15 minutes by default (section 6.4), within Apple's guidance.

### 1.2 Alert push with `mutable-content` and a Notification Service Extension

| Fact | Source |
|---|---|
| The extension runs only if the payload has `mutable-content: 1` and an `alert` with title, subtitle or body; silent, sound-only and badge-only pushes do not run it | [verified: Apple doc "Modifying content in newly delivered notifications"] |
| It has "only about 30 seconds" to call the content handler; then `serviceExtensionTimeWillExpire` is called; if the handler is never called the original notification is shown | [verified: same; SDK `UNNotificationServiceExtension.h`] |
| The extension may download media, decrypt, or merge data from the device; a decryption example is in the page | [verified: same] |
| It runs when the app is not running (it is a separate process) | [verified: same, by construction; behaviour after a user force-quit not shown on the page: [unverified]] |
| Memory limit around 24 MB | [unverified] |
| It can call the network (it downloads attachments) | [verified: same, "Download images or other media attachments"] |
| It can read secrets shared through a keychain access group of the same team, if the items are `kSecAttrAccessibleAfterFirstUnlock` (otherwise unreadable while the phone is locked after boot) | [unverified; standard Keychain behaviour] |
| Suppressing the banner needs the entitlement `com.apple.developer.usernotifications.filtering` (by application to Apple); the extension passes an empty `UNNotificationContent`; the push must be `apns-push-type: alert` | [verified: Apple doc "com.apple.developer.usernotifications.filtering"] |

What the NSE can do for this product, in tiers (each needs the previous):

- T0, no secrets in the extension. The relay sends generic localised text ("New activity"). The user sees a banner; tapping opens the app, which drains the mailbox. Works with no extension code at all; the extension is optional.
- T1, extension replaces the generic text. The extension asks the hub for the mailbox page (`POST /relay/poll`, signed relayauth v2), opens the sealed envelope with the phone's key, and shows "Reply from <agent>". It must NOT ack: the app owns the journal, and an ack from a process that cannot write the journal loses mail. It may stash the still-sealed envelopes in the App Group container so the app starts with them. This puts the Ed25519 signing key and the encryption keys into a shared keychain group. That is a real exposure increase and a decision for the owner (section 7.4). `scripts/check-deps.sh` rule 6 currently forbids extensions from importing ANetKit; T1 needs `ANetWire` (Foundation and CryptoKit only) allowed.
- T2, not recommended: running an agent step in the extension. 30 s, small memory, no journal.

Without the filtering entitlement every alert push shows a banner, including a wake for mail the app has already drained. That is why alert wakes are an option the user turns on (`topics:["alert"]`), rate-limited to one per minute per device, and why silent wakes are the default.

### 1.3 ActivityKit pushes (Live Activities)

| Fact | Source |
|---|---|
| Headers: `apns-push-type: liveactivity`, `apns-topic: <bundle id>.push-type.liveactivity`, `apns-priority: 5` or `10` | [verified: Apple doc "Starting and updating Live Activities with ActivityKit push notifications"] |
| Priority 5 does not count against the hourly update budget; 10 does and may be throttled; frequent updates need `NSSupportsLiveActivitiesFrequentUpdates` and the user can switch them off (`ActivityAuthorizationInfo.frequentPushesEnabled`) | [verified: same; SDK `ActivityKit.swiftinterface` line 539] |
| Update push token: `Activity.request(..., pushType: .token)`, then observe `activity.pushTokenUpdates`; the token can change; the old one must be invalidated on the server | [verified: same; swiftinterface line 124] |
| Push-to-start (iOS 17.2+): `Activity<A>.pushToStartTokenUpdates` / `pushToStartToken`; payload `event: "start"` needs `attributes-type`, `attributes`, and an `alert`; iOS 18 adds `input-push-token: 1` so the new activity reports its own update token | [verified: same; swiftinterface lines 132, 140] |
| On a push-to-start the system "wakes up your app and grants it background runtime"; a new update token also gives the app background runtime. Plain update pushes "wake the widget extension to render", not the app | [verified: same] |
| `content-state` must decode with the default JSON decoder; payload at most 4 KB | [verified: same; APNs doc] |
| An activity lives at most 8 hours, then up to 4 more on the lock screen (12 in all) | [verified: Apple doc "Displaying live data with Live Activities"] |
| The system ignores a push that arrives after the activity ended | [verified: same ActivityKit doc] |

So a Live Activity push is a display surface: "Waiting for your phone to continue", "Done". It cannot advance a run. Its payload (`content-state`) is visible to the relay and to Apple, so it carries a state name and a counter, never task text (section 4).

### 1.4 What cannot be done

- No indefinite execution, no socket kept alive, no VoIP/PushKit/audio/location trick (App Review, `13-ios-residency.md` section 3).
- A silent push cannot be relied on after a force-quit [verified: section 1.1]. A continued-processing task is cancelled, without notice to the app, when the user closes the app in the app switcher [verified: Apple doc "Performing long-running tasks on iOS and iPadOS"]. Background URLSession after a user force-quit: transfers are not continued [unverified here; widely reported].
- No push content can be trusted to arrive (APNs is best effort, section 1.1), so no state transition may depend on one.
- iOS 27: the 27.2 SDK headers show the same `BGContinuedProcessingTask*`, `BGTaskScheduler` and `NSURLSession` surface as documented for 26 (`BGTaskRequest.h`, `BGTask.h`, `NSURLSession.h` read on the Mac). Runtime differences between 26 and 27 cannot be seen without a device. [verified: SDK headers; runtime [unverified]]

## 2. How the relay fits (one picture)

```
phone (ANet Hi)                      emax                                      Apple
 node key (Ed25519)  --signed-->  nginx /push/ -> anet-push 127.0.0.1:8099
   register token, topics                |  reads hub.db read-only via
   live-activity token                   |  anet-push hubtap (user anet-hub, no network)
                                         |  new relay_message row for a registered AID
 <-- silent or alert push -------------- anet-push --HTTP/2, JWT ES256--> api.push.apple.com
 wake: poll the hub as today  <------------------------------------------ APNs
```

The hub is unchanged and remains the only store of mail. The relay is a hint generator.

## 3. Continuing a local run to the end

A run is a loop of steps; each step is one model call plus tool calls (`12-pi-kernel.md`). Everything below assumes the durable journal and checkpoint after every effect from doc 12: a run can be killed at any point and resumed from the last checkpoint. Without that none of this matters.

### 3.1 The mechanisms, evaluated

**A. Foreground.** Screen on, scene active; set `isIdleTimerDisabled` while a run is active [unverified: standard UIKit]. Most reliable, streaming works, nothing is scheduled. Limit: the user must stay.

**B. `BGContinuedProcessingTask` (iOS 26+).** [verified: SDK `BGTaskRequest.h`, `BGTask.h`; Apple docs "Performing long-running tasks...", `BGContinuedProcessingTaskRequest`]
- Starts in the foreground, only in response to a user action (a button). The framework starts it at once if it can; `earliestBeginDate` is ignored.
- Continues after the app is backgrounded, with network and CPU; GPU only with the `com.apple.developer.background-tasks.continued-processing.gpu` entitlement (not needed).
- The system shows a Live Activity with the title, subtitle and progress; the user can cancel it. The task must report progress (`Progress`); "tasks that appear stalled may be forcibly expired", and tasks with minimal progress are terminated first under pressure.
- Identifier `<bundle id>.<context>.*` wildcard; the project already permits `chat.anet.hi.run.*` (`project.yml:84`).
- `strategy`: `.queue` (default; queued requests are cancelled when the user removes the app from the switcher) or `.fail`.
- Cancelled without notice if the user closes the app in the switcher.
- Maximum duration: not documented. Expect minutes, not hours [unverified]. This must be measured on a device before the product promises anything.
Fit: exactly "the user started a task and walked away". It carries the normal streaming model path.

**C. Background URLSession, one model call per request.** [verified: SDK `NSURLSession.h`; Apple doc "Downloading files in the background"]
What works: `URLSessionConfiguration.background(withIdentifier:)`; the system performs the transfer in another process; data tasks are not supported, upload tasks from a file are (the body must be a file; "the system copies that file to a temporary location and streams data from there"); on completion the system suspends/relaunches the app and calls `application(_:handleEventsForBackgroundURLSession:completionHandler:)`; the response body of an upload task arrives through the data-delegate callbacks and finally `didCompleteWithError`; background sessions always wait for connectivity (`waitsForConnectivity` is ignored), so a network loss parks the in-flight call and resumes it with no code of ours; `sessionSendsLaunchEvents` defaults to true.
What limits it, in Apple's own words:
- "When the system resumes or relaunches your app, it uses a rate limiter... When your app starts a new download task while in the background, the task doesn't begin until the delay expires. The delay increases each time the system resumes or relaunches your app. As a result, if your app starts a single background download, gets resumed when the download completes, and then starts a new download, it will greatly increase the delay." The delay resets when the user brings the app to the foreground, or when the delay period passes without a relaunch. The page's advice is the opposite of a step-per-request chain.
- "In cases where the transfer is initiated while the app is in the background, `isDiscretionary` is treated as true": the system then picks the time (typically power and Wi-Fi permitting) [first half verified; "typically" unverified].
- Redirects always followed; only HTTP(S).
- Streaming is impossible: the model call must be non-streaming (`stream:false`). Provider keep-alive and timeout behaviour for a non-streaming request that thinks for minutes is not known [unverified; `12a-deepseek-probe.md` probed only tiny requests].
- The relaunch gives a short window (about 30 s [unverified]) in which the app must read the response, run the guard and policy checks, journal the step, run quick tools, write the next request file and enqueue it. A tool that needs longer must park the run for a processing task.
- Redaction guard: the outbound body must be redacted and `verifyOutbound` must pass BEFORE the request file is written; the file is the redacted request, never the plain one. The response (with placeholders) is de-redacted only in the app after relaunch, so the placeholder table must be persisted (finding 5 of doc 12 already requires it). The file must have protection class `completeUntilFirstUserAuthentication`, or a relaunch while the phone is locked cannot read it. Delete request and response files when the step is journaled.
Verdict: sound for bridging one call across a suspension (the in-flight request survives the app being suspended or even terminated by the system, and its completion relaunches the app). Poor as the engine of a many-step run: each hop is a relaunch, each relaunch raises the delay, and a hop started from the background is discretionary. The size of the delay is not published [unverified]; measure it.

**D. Push-driven wakes.** Section 1. Silent: hint, 30 s, few per hour, none after force-quit. Alert + NSE: 30 s with real text, no app required, but visible. Both are best used for mail and approvals arriving from OTHER parties (a delegated agent finished, an approval is needed), which is when the phone is waiting rather than working. A relay-driven periodic "heartbeat" wake while a run is parked is possible (the relay would hold a timer per registered run); it is subject to the same two-or-three-per-hour guidance and is not built.

**E. Network loss.** In the foreground, `NWPathMonitor` (or `waitsForConnectivity` on a default session) parks the step at its checkpoint and resumes on connectivity; the journal makes this safe. Inside a background URLSession the system does it. A park is a normal run state shown to the user ("Waiting for network"), not an error.

**F. Delegation to an authorized ANet computer agent.** When the phone cannot continue (continued task expired, user force-quit risk, low battery, step needs more than 30 s), offer to hand the REMAINING eligible steps to a computer agent the user already paired and authorized: the plan state travels as a sealed ANet task through the hub (`anet delegate` exists today: `scripts/anet-rig.sh send`), the agent finishes, the result returns to the phone's mailbox, and a wake push says so. Preconditions: the user's explicit consent per run or standing grant (CommandHub grants, T-levels from agent-core A5), only steps whose data the user allowed off the phone (redacted context), tools that do not need the phone (camera, vault, Face ID). This is the only path that completes while the phone is off, force-quit or out of power, and it ends the "local" promise for those steps; the UI must say so.

### 3.2 Reliability ranking (for a run the user is not watching)

| Rank | Mechanism | Why | What ends it |
|---|---|---|---|
| 1 | F delegation | Runs on another machine; no iOS limits | Agent offline, user declines, steps needing the phone |
| 2 | B continued task | Real background runtime with network, system-blessed, normal streaming | Duration cap (undocumented), stall detection, user cancel, force-quit, memory pressure |
| 3 | C background URLSession, single hop | Survives suspension and system termination; waits for network | Force-quit; rate limiter and discretionary scheduling grow with each hop |
| 4 | D wakes | Cheap, no user action | Throttling, force-quit, Low Power Mode; 30 s |
| 5 | A foreground | Perfect but attended | The user leaving |

(A is the most reliable while the user is present; the ranking is for the unattended case.)

### 3.3 Recommendation

Build a `ModelTransport` boundary in the kernel with two implementations, and let the harness pick:

1. Journal and checkpoint after every effect (prerequisite, doc 12).
2. User starts a run: foreground streaming transport; immediately submit a `BGContinuedProcessingTask` for the run so backgrounding does not stop it. Report real progress (step k of an estimated n; never fake it, the system uses it to kill stalled tasks).
3. When the scene is not active and no continued task is alive (it expired, was refused, or the run was started by a wake), use the background-URLSession transport for the CURRENT step only, and journal the run as parked-at-step. On relaunch finish that step; if the next step is long, either start a processing task or park and tell the user. Do not chain more than a few hops; count relaunches per run and stop chaining at a low budget (a constant, to be set from device measurements).
4. Always register for push wakes (silent by default) so mail and approvals reach a parked run; wakes drain the mailbox within 25 s and complete the handler.
5. Network loss: park and resume as in E.
6. Fallback F with consent when 2 and 3 have run out, and always offered up front for long runs.
7. UI states and copy (doc 13 section 9 applies): "Running", "Running in the background (can be stopped)", "Waiting for network", "Paused: ANet Hi was closed" , "Continue on your computer?". Never imply the run continues after the user closes the app.

Device experiments that must precede promises (none could be run here): (a) chain of 30 non-streaming model calls via background URLSession with the phone locked, measure per-hop delay growth; (b) continued-task duration under load with steady progress, on battery and charging; (c) NSE after a user force-quit; (d) silent push count actually delivered per hour on a normal day.

## 4. End-to-end privacy

| Party | Sees | Never sees |
|---|---|---|
| Hub | AIDs, that an envelope arrived and when, size; already true today | Content (sealed to the recipient) |
| Relay (anet-push) | AID, APNs token, environment, chosen topics, Live Activity token and run id, the time mail arrived for the AID (from the mailbox row id and AID only), rare KEL lookups. Rings (0.3.0, section 11): the hashes `hex(SHA-256(T))` of the device's ring tokens (so how many Inboxes are armed per phone), and per ring call the ring token T while the call is handled, its time, a ciphertext of fixed size and an opaque collapse value | Content, sender, the envelope (the watcher selects `id` and `to_aid`; `payload`, digest and capability columns are never read; a test fails if a query names `payload`), the phone's IP (no forwarded headers, no access log). Rings: the ring secret and the keys derived from it, titles, results, request texts, steps, agent and computer names, the kind of a ring, the calling computer's address (nginx blanks it) |
| Apple (APNs) | Device token, topic, timing, push type, payload | Content: wake payload is exactly `{"aps":{"content-available":1}}`; alert payload is two localisation keys and `mutable-content`. A ring push is the same for every kind: the generic keys, the default sound, time-sensitive, `mutable-content`, `content-available`, the thread, a ciphertext of 1564 bytes and the collapse value; expiry 4 h for every ring |
| Phone | Everything, after decrypting | |

Rules this design enforces:
- Wake pushes carry no content, no counter, no sender, no AID. [verified: ran `e2e` and unit tests asserting the exact payload and that neither the AID nor the token appears in it]
- User-visible text is produced on the phone: by the app after it drains, or by the NSE after it decrypts (T1). The alert push carries only `ANET_PUSH_TITLE` / `ANET_PUSH_BODY` keys that the app bundle localises (en and zh-Hans), so Apple and the relay see no words.
- Live Activity `content-state` travels in the clear through the relay and Apple. Callers of the internal sender send state names and counters only ("waiting", "step 3 of 7"), never task text, never a title the user typed.
- Logs: AIDs and tokens appear only as the first 4 bytes of a SHA-256 (8 hex characters); a test greps the log for the full values. nginx keeps no access log on this path (snippet states it) and passes no `X-Forwarded-For`.
- The new fact the relay creates is the link AID to device token to Apple. It exists only while registered, is deleted on unregister, on `410`, and on `BadDeviceToken`. The user-facing text must say that "a wake signal goes through Apple" (as doc 13 section 2.5 already requires) and that the relay is run by the hub operator.
- The relay runs on the same host as the hub, so it adds no new operator who can see mailbox timing.
- Rings (section 11) let the relay and Apple learn when announced events happen and, from patterns, more than a silent wake shows: every ring means the owner was away from that computer; a second ring with the same collapse value marks a request and its close (or a retry); a sealed answer through the hub seconds after a ring marks a request answered from the phone; the relay links ring token hashes to devices. The host's operator sees the TLS connection of the Inbox's computer for each ring; the relay process does not (nginx blanks the address). A TLS-intercepting proxy on the computer's network sees T, the ciphertext and the collapse value; a replay is a duplicate on the phone (no sound) and a ring released late is shown as earlier, without sound, after its freshness window.
- The public `GET /push/healthz` answers only `{"ok":bool}` since 0.3.0: counters on a route anyone can read gave a timeline of push activity, and with rings would time the owner's announced events. The counters are on the admin socket (`GET /internal/v1/health`).

## 5. The wake signal from the hub to the relay

### 5.1 v1, no hub change: a read-only watcher

What the hub stores [verified: ANetHub `internal/aghub/relay.go:680-705` (table), `:311` (insert), `:499-560` (poll), `aghub.go:305` (`SchemaVersion = 3`)]:

```
relay_message(id INTEGER PRIMARY KEY AUTOINCREMENT, rid BLOB UNIQUE, to_aid TEXT, env_digest BLOB, class INTEGER,
              cap_id BLOB, size INTEGER, created_at INTEGER /*ms*/, exp INTEGER /*ms, NULL = none*/, payload BLOB)
```
Ack deletes the row (`relay.go:587`); ids are never reused. The hub database is WAL with `busy_timeout(15000)` (`aghub.go:256`) and the janitor runs `wal_checkpoint(TRUNCATE)` (`janitor.go:133`).

The watcher (`internal/server/watch.go`, `internal/hubdb`):
- Opens `hub.db` with `mode=ro` and `query_only`, not `immutable` (immutable would ignore the WAL and show a stale mailbox).
- Refuses to run unless `PRAGMA user_version` is 3 or 4 (hub 0.4.0, connectivity v2 7.3; the relay checks the same `relay_message` shape for both) and `relay_message` has `id INTEGER` primary key, `to_aid TEXT`, `created_at INTEGER`, `exp INTEGER` and is AUTOINCREMENT. At start an unknown schema exits with status 3; while running it is re-checked every minute and the watcher stops and reports `schema-refused` on `/push/healthz` (HTTP 503).
- Every second (configurable): `SELECT seq FROM sqlite_sequence WHERE name='relay_message'` (the largest id ever issued, O(1)); if it grew, `SELECT id, to_aid FROM relay_message WHERE id>? AND (exp IS NULL OR exp>?) ORDER BY id LIMIT 500`. Rows for AIDs with a registered device trigger `Notify`.
- The cursor is saved in `push.db` after every page, so a restart catches up with mail that arrived while the relay was down. A first start begins at the hub's current end: mail already waiting gets no wake. If the hub's id goes backwards (restore from an older backup), the cursor follows it.
- A row acked before the watcher looked is not reported. That is correct: an acking client is awake.
- Cost while idle: one `sqlite_sequence` read per second (no table scan), one schema check a minute.

Permission problem [verified: read on emax 2026-12-03]: `/data/projs/anet-hub/data` is `drwx------ anet-hub`, `hub.db`, `-wal`, `-shm` are `-rw-------`, and the unit has `UMask=0077`. User `anet-push` cannot read them. Options:

| Option | Change to the hub | Exposure |
|---|---|---|
| A. Group-read: add group, `UMask=0027`, `chmod g+rx` the directory and `g+r` the files, restart the hub | Edits the production hub unit, restarts it, and WAL files are recreated by the hub with its umask | Everything in the data directory (`federation.db`, `hub_identity.kel`, backups) becomes group-readable; `keys/` stays 0700 |
| B. Helper as the hub's user (chosen): `anet-push hubtap`, `User=anet-hub Group=anet-push`, `ProtectSystem=strict` with no writable path, `PrivateNetwork=yes`, `InaccessiblePaths=` for `keys/` and `admin/`, no capabilities; serves ids and AIDs over a Unix socket (`/run/anet-push-tap/tap.sock`, mode 0660) | None. Hub unit and files untouched | The helper holds hub-user rights but can write nothing and reach no network; the relay (with network and the APNs key) holds none |
| C. Relay as `anet-hub` | None | Network-facing code with the hub's write rights: rejected |

B read-only behaviour, run here [verified: ran]: with the directory `0555`, the hub's `-wal` and `-shm` `0444`, and the hub's writer connection open, the reader opened and read (`TestReadsWithReadOnlyWalIndex`, `TestReaderRecoversWhenHubRestarts`). It was NOT run on a real read-only mount or under systemd (no root here). One more caveat [unverified]: with no `-wal`/`-shm` on disk (hub stopped cleanly) a read-only open of a WAL database on a read-only file system may fail; the watcher then reports `error` and recovers on its own when the hub is back.

The hub schema on production was checked read-only with `file:...?mode=ro&immutable=1` (no lock, no new file): `user_version 3`, the ten columns above in that order, `sqlite_sequence` present. So the check passes there. [verified: ran, 2026-12-03]

### 5.2 v2, proposal for an ANetHub PR: a hub-side event sink

A small, upstreamable change: after the commit in `RelayEnqueue` (`relay.go:311`), the hub writes one line `{"aid":"<to>"}` to an optional sink given by a flag, e.g. `--mailbox-events unix:///run/anet-hub/events.sock` (datagram, non-blocking, dropped if nobody listens). No payload, no sender, no digest; never blocks or fails a send. A registry for tokens is NOT put in the hub (that would be the design of doc 13 section 6, and would mean a hub that holds Apple credentials).

| | v1 watcher (built) | v2 hook (proposal) |
|---|---|---|
| Latency | up to the poll interval (1 s) | immediate |
| Hub change | none | ~60 lines in ANetHub, a flag, review by its maintainers |
| Coupling | to the table layout, guarded by the schema check (exit 3) | to a documented event line |
| Missed events | none: the cursor catches up after any outage | possible on relay downtime, unless the relay also keeps the cursor |
| Permissions | needs the helper (5.1 B) | the hub writes a socket the relay can reach; no read of `hub.db` |
| Federation | sees forwarded mail too (it lands in the same table) | same, if the hook sits in the common enqueue path |
| Upgrade risk | hub schema bump stops wakes until the relay is updated (visible on healthz) | hook line is stable by contract |
| Third-party hubs | works for any hub whose `hub.db` we can read, i.e. ours only | a standard that other hubs could implement |

Recommendation: ship v1 now; propose v2; when v2 lands keep the watcher as the reconciliation that fills any gap.

Status (2026-12-12, connectivity v2 phase K1): v2 landed in ANetHub (H1, `--mailbox-events unix:///path`). The hub sends one datagram
of exactly `{"aid":"<AID>"}` per enqueue, non-blocking, and never creates the socket: the listener owns it. anet-push takes it with
`-mailbox-events unix:///run/anet-push-events/events.sock` (socket mode `-mailbox-events-mode`, default 0660). The socket has a
directory and a group of its own: `/run/anet-push-events`, group `anet-events`, setgid (`deploy/anet-push.tmpfiles`), so the hub
unit gets `SupplementaryGroups=anet-events` and never `anet-push`, whose group opens the unauthenticated `admin.sock` in
`/run/anet-push` (security review F2); `-mailbox-events-group anet-events` makes the relay check the socket's group at start, and a
socket directory shared with `-admin-socket`, not owned by the relay's user or writable by anyone else is refused. Behaviour as
built (`internal/events`, `internal/server/events.go`):

- A datagram that is not exactly that form, or names an AID without a registered device, is counted and ignored
  (`/push/healthz` `events.taken` and `events.refused`); nothing in it reaches a log line.
- A socket file at the path is replaced only when it is the relay user's own and refuses connections (left by a crash). A socket
  another process holds, of another type, not writable by the relay or owned by another user, and any regular file, is refused
  (security review F1); an exclusive lock on `<path>.lock` keeps a second relay from starting, and on exit the relay removes the
  socket only if it is still the file it bound.
- The watcher stays as reconciliation (default interval 15 s while the sink is set): it skips an AID the sink woke since the start of
  its previous step, so a datagram that arrived is not answered twice, and a row whose datagram was lost is still found.
- Verified by running: `server/push/e2e` `TestWakeThroughEventSink` against a hub built from ANetHub main with the sink, two anet
  nodes and a fake APNs (never Apple's servers): a wake about 100 ms after the send, exactly one wake with sink and watcher together.

## 6. The relay (`server/push/`)

### 6.1 Layout

```
server/push/
  cmd/anet-push/        serve | hubtap | check | sendtest | version
  internal/auth/        signature scheme, KEL cache, replay guard
  internal/store/       SQLite (modernc): devices, live activities, cursor
  internal/apns/        HTTP/2 client, ES256 provider token, payloads
  internal/hubdb/       read-only reader + schema check
  internal/tap/         hubdb.Source over a Unix socket
  internal/server/      handlers, dispatcher (coalescing), watcher, internal LA sender
  e2e/, scripts/e2e.sh  end to end with a real hub
  deploy/               systemd units, nginx location, install.sh
```
Dependencies: `github.com/ANetResearch/ANetCore` v0.16.1 (identity and relayauth: KEL replay and signature check, so the relay and the hub can never disagree on who may sign) and `modernc.org/sqlite` v1.56.0 (the version the hub uses). Everything else is the standard library, including HTTP/2. Static binary, `CGO_ENABLED=0`, 11.8 MB for linux/amd64. Third-party licence notices for the Go dependencies are not yet added to `THIRD-PARTY-NOTICES.md` (the binary is not shipped to users).

### 6.2 API (phone-facing, mounted at `https://hub.agentnetwork.org.cn/push/`)

Authentication mirrors relayauth v2. Headers `X-ANet-AID`, `X-ANet-TS` (unix ms), `X-ANet-Seq` (key_state_seq), `X-ANet-Sig` (unpadded base64url Ed25519, 86 characters), each once. The signed preimage:

```
"anet-push/v1/" + action + "/" + aid + "/" + service + "/" + decimal(ts) + "/" + base64url_nopad(SHA-256(method 0x00 target 0x00 body))
```
`action` is `push-register`, `push-unregister` or `push-live-activity`; `service` is `hub.agentnetwork.org.cn/push`; `target` is the origin-form request target as sent (`/push/v1/register`); `/` and `%` in the three text fields are percent-escaped, so the service id appears as `hub.agentnetwork.org.cn%2Fpush`. Golden vector (also `TestPreimageGolden`), computed independently with python hashlib:

```
action  push-register
aid     bafyreib2rxk3rybk3aobmv5cjuql3bw2b2xhl5hrdkqmp4oqkuvdd3rkzq
service hub.agentnetwork.org.cn/push
ts      1796292000123
POST /push/v1/register
body    {"aid":"bafyreib2rxk3rybk3aobmv5cjuql3bw2b2xhl5hrdkqmp4oqkuvdd3rkzq","apns_token":"00","env":"sandbox"}
preimage  anet-push/v1/push-register/bafyreib2rxk3rybk3aobmv5cjuql3bw2b2xhl5hrdkqmp4oqkuvdd3rkzq/hub.agentnetwork.org.cn%2Fpush/1796292000123/w_Bnkeu-FqNnhUOI1TGHpwNJNDEaT0E5s1acIowY78M
```
Why not literally relayauth: a different prefix, so a push signature is never valid at a hub and a hub signature never at the relay (a test checks the second); the audience is the relay's service id, not a hub AID. Only the AID's CURRENT key state is accepted (no rotation grace): the relay refetches the KEL (`GET /agents/{aid}/kel` at `127.0.0.1:8088`, cached 5 minutes, unknown AIDs 20 s) once when a signature fails against an entry older than 2 s, so a rotation is picked up at once. The AID must be registered at that hub now (not a tombstone). Replay: the hub's rule reduced (time within 5 minutes of the relay's clock, accepted once, floor trailing the largest accepted time by 30 s, nothing signed before the relay started), judged only after the signature verified so forged requests cannot burn an AID's times; memory only. Bodies are capped at 8 KiB and decoded strictly (unknown fields refused).

| Endpoint | Body | Effect |
|---|---|---|
| `POST /push/v1/register` | `{aid, apns_token, env: "sandbox"\|"production", topics?: ["wake","alert"], la_start_token?, rings?: ["<64 hex>", ...]}` | Upserts the device and makes `rings` its ring hashes exactly (section 11.2); answers `{"ok":true,"features":["ring"]}` plus `rings_taken` when another AID holds one of them. `topics` defaults to `["wake"]`; with `alert` the relay sends alert pushes, and with both topics that alert also carries `content-available` (section 10.3). A token registered under another AID moves (one install, one owner). At most 5 devices per AID (oldest dropped). Tokens are lower-case hex, 64-512 chars (200 before 2026-12-03: a simulator's push-to-start token is 256) |
| `POST /push/v1/unregister` | `{aid, apns_token?}` | Removes that token, or all devices and Live Activity tokens of the AID; cancels pending wakes |
| `POST /push/v1/live-activity` | `{aid, run_id, update_token, ttl, env?}` | Stores the update token of a run for `ttl` seconds (capped at 12 h); `ttl: 0` deletes; `env` defaults to the AID's newest device |
| `POST /push/v1/ring` | `{v: 1, token, body, collapse}`, unsigned, at most 4 KiB | One ring push (section 11.3); 202, 400 (also `apns_refused`), 404 `unknown_ring`, 429 with `Retry-After`, 502 `apns_failed` |
| `GET /push/healthz` | none | `{"ok":bool}` only (0.3.0; before, the counters too); 503 when the watcher is stopped or erroring, or APNs rejected the provider token. The full object is `GET /internal/v1/health` on the admin socket, with `version`, `features` and the ring counters. No counts of devices or AIDs |

All answer JSON; refusals are `{error, reason}` with reasons such as `ts_stale`, `replayed`, `bad_signature`, `unknown_aid`, `aid_mismatch`, `bad_token`. A global limiter (50 requests/s, burst 100) bounds the signed endpoints; per-client limits are impossible because the relay never sees an address.

Internal sender and health: `Server.SendLiveActivity` and, on a Unix socket given by `--admin-socket` (file mode 0660, no other authentication), `GET /internal/v1/health` (section 11.5) and `POST /internal/v1/live-activity` with `{aid, run_id, event: update|end|start, content_state, stale_in_s, dismiss_in_s, priority: 5|10, alert_title, alert_body, attributes_type, attributes, input_push_token}`. Default priority 5 (outside the update budget). `start` goes to the push-to-start token of each device that gave one and must carry an alert. A `410` deletes the token. Who calls it is the integration phase (a delegated computer agent's status, or the harness's own reconciliation); nothing calls it today.

### 6.3 APNs client

HTTP/2 through `net/http` (`ForceAttemptHTTP2`), hosts `api.sandbox.push.apple.com` / `api.push.apple.com` by device environment, provider token ES256 from the `.p8` (PKCS #8, P-256), `kid` and `iss` set, signature as 64 bytes `r||s`, reused 40 minutes (Apple: refresh no more often than 20 and no less often than 60; a new token on the same connection more than once in 20 minutes is an error) and renewed once, at most once a minute, on `403 ExpiredProviderToken`. [verified: Apple doc "Establishing a token-based connection to APNs"; the signature format and reuse logic by unit test]. Wake: `apns-push-type: background`, priority 5, collapse id `anet-wake`, expiration now+1 h. Alert: `alert`, priority 10, collapse id `anet-new`, payload `{"aps":{"alert":{"title-loc-key":"ANET_PUSH_TITLE","loc-key":"ANET_PUSH_BODY"},"mutable-content":1,"thread-id":"anet"}}`, plus `"content-available":1` when the device is registered for both topics (`AlertWakePayload`, 141 bytes). Responses [verified: Apple doc "Handling notification responses from APNs"]: `410` and `400 BadDeviceToken`/`DeviceTokenNotForTopic` delete the token; `429` and `5xx` and network errors retry 1 s, 4 s, then drop (the next event sends again); other `4xx` are dropped and logged by status and reason. Per device: first event sends at once, further events inside the interval become ONE trailing push at the interval's end; default 15 min for silent wakes (Apple's two-or-three per hour), 60 s for alerts.

### 6.4 Configuration

Flags or `ANET_PUSH_<FLAG>` environment variables. `--listen` must be loopback (default `127.0.0.1:8099`; anything else is refused at start). `--apns-key-file` (`$CREDENTIALS_DIRECTORY` expanded), `--apns-key-id`, `--apns-team-id`, optional separate sandbox/production keys, `--apns-topic chat.anet.hi`, `--service`, `--hub-url`, `--hub-db` (direct read) or `--tap-socket`, `--data-dir`, `--wake-interval`, `--alert-interval`, `--apns-dry-run` (no key: pushes logged, hashed, not sent; for staging). Rings (0.3.0, section 11): `--ring-db` (default `<data-dir>/ring.db`), `--ring-ttl 4h`, `--ring-rate 20`, `--ring-burst 40`, `--ring-hash-burst 10`, `--ring-hash-every 10s`, `--ring-device-hour 60`. `anet-push sendtest --token HEX --env sandbox --type wake` sends one push with the key, to prove the key and key id before any app code exists; `--ring` sends a ring push with random bytes as its body.

### 6.5 Deployment artifacts (`server/push/deploy/`, not deployed)

`anet-push.service` (user `anet-push`, `ProtectSystem=strict`, `ReadWritePaths=/var/lib/anet-push`, `LoadCredential=apns.p8:/etc/anet-push/AuthKey.p8` so the key stays root-only and the service gets a private in-memory copy, `MemoryDenyWriteExecute`, empty capability set, syscall filter; an optional commented `IPAddressAllow=localhost 17.0.0.0/8` for later), `anet-push-tap.service` (section 5.1 B), `nginx-push.locations` (a `location ^~ /push/` for the hub vhost: `access_log off`, `client_max_body_size 16k`, `proxy_pass http://127.0.0.1:8099` with no URI part so the signed path is not rewritten, `X-Real-IP` and `X-Forwarded-For` blanked), `anet-push.env`, `install.sh` (`check`, `install BINARY`, `start`, `nginx`, `reload`, `status`, `rollback [--purge]`; `DRY_RUN=1` prints instead of running). The installer inserts one line, `include snippets/anet-push.conf;`, before the 443 block's `location / {`, keeps a backup, restores it if `nginx -t` fails, and never reloads nginx by itself. Rollback removes that line, the units and the snippet and leaves the hub untouched; data and the user stay unless `--purge`.

## 7. Owner setup

### 7.1 What the owner does (about 10 minutes)

1. Sign in at https://developer.apple.com/account with the account that owns team `JDE8LX3UR4` (an Account Holder or Admin). Open Certificates, Identifiers & Profiles, then Keys, then the blue "+" button.
2. Key Name: `ANet Hi APNs`. Tick Apple Push Notifications service (APNs). Click Configure. Environment: pick Sandbox & Production if the page offers it; Apple now recommends one environment per key and each environment allows at most two team-scoped keys [verified: Apple doc "Establishing a token-based connection to APNs"], so if it forces a choice make two keys (one Sandbox, one Production) and send both Key IDs. Key Restriction: Team Scoped (All Topics) (covers `chat.anet.hi` and `chat.anet.hi.push-type.liveactivity`, and any later extension topic, without a second key; whether a Topic Specific key must list the Live Activity topic separately is [unverified]). Continue, Register.
3. Download the `.p8` NOW. Apple lets you download it once. The file is named `AuthKey_<KEYID>.p8`; the 10 characters after the underscore are the Key ID, also shown on the key's page. Store a copy in the password manager. Never commit it, never paste it into a chat.
4. Copy it to the server and lock it down (the file is a secret; this command line prints nothing sensitive):
   ```
   scp ~/Downloads/AuthKey_ABC123DEFG.p8 emax:/root/AuthKey_ABC123DEFG.p8
   ssh emax 'chmod 600 /root/AuthKey_ABC123DEFG.p8 && ls -l /root/AuthKey_ABC123DEFG.p8'
   ```
   (`/root` because `/etc/anet-push` does not exist before the lead installs; the lead moves it.)
5. Tell the lead: the Key ID (10 characters; two if two keys) and which environments each covers. The Team ID `JDE8LX3UR4` is already in `anet-push.env`.
6. Optional, for T1 (section 1.2): decide whether the notification extension may hold the node's signing and decryption keys in a shared keychain group (section 7.4). Optional: apply to Apple for the notification-filtering entitlement ("Apply for Notification Filtering"): it needs a stated reason; without it alert wakes always show a banner.

Nothing else is needed from the owner on emax: no DNS (the relay lives under `hub.agentnetwork.org.cn/push/`), no certificate, no firewall change (outbound HTTPS to Apple only; APNs also accepts port 2197 [verified: Apple doc "Sending notification requests to APNs"]).

### 7.2 What the lead does

1. Capabilities. In `scripts/asc_provision.py` add `PUSH_NOTIFICATIONS` as a second `ensure_capability` call next to `APP_GROUPS` for `chat.anet.hi` (App Store Connect API capability type `PUSH_NOTIFICATIONS` [unverified]; the script already shows the call at line 70), add the notification extension's bundle id (`chat.anet.hi.notify`) to `TARGETS` if T1 is chosen (it needs App Groups, not Push), re-run on the Mac so the profiles are regenerated and installed (`PROFILE_DIR` in the script), and make sure `PROVISIONING_PROFILE_SPECIFIER` names in `project.yml` exist for the new target. Live Activities need no capability beyond `NSSupportsLiveActivities` (already set, `project.yml:81`).
2. Build: `cd server/push && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags "-s -w -X main.Version=<v>" -o anet-push ./cmd/anet-push`; `go test -race ./...`; `scripts/e2e.sh`. Copy binary and `deploy/` to emax (`scp`; the root disk is 90 % full with about 3.9 GB free, the binary is 12 MB).
3. On emax, as root: `deploy/install.sh check` (read-only), `install BINARY`, move the key to `/etc/anet-push/AuthKey.p8` (root:root 0600), set `ANET_PUSH_APNS_KEY_ID` and remove `ANET_PUSH_APNS_DRY_RUN`, `install.sh start`, `curl http://127.0.0.1:8099/push/healthz`, then `install.sh nginx`, review the diff it prints, `install.sh reload`, and `curl https://hub.agentnetwork.org.cn/push/healthz`.
4. Prove the key before the app exists: `anet-push sendtest --apns-key-file ... --apns-key-id ... --token <hex from a debug build> --env sandbox`. Expected: `APNs accepted the wake push`.
5. Watch `journalctl -u anet-push` (lines carry hashed ids only) and `/push/healthz` for a day. Rollback is `install.sh rollback`.

### 7.3 iOS integration work list

1. `project.yml`: entitlement `aps-environment` (`development` for debug profiles, `production` for distribution); `UIBackgroundModes` += `remote-notification`; keep `processing`, `fetch`. Info.plist for the extension target; App Group `group.chat.anet.hi` (already on the three targets) and, for T1, a keychain access group.
2. Registration: after the user opts in (doc 13 section 7), `UNUserNotificationCenter.requestAuthorization` then `UIApplication.registerForRemoteNotifications()`; `didRegisterForRemoteNotificationsWithDeviceToken` converts to lower-case hex and calls the harness. A `PushRegistrar` in `App/Sources/Harness` (not in ANetNode: `scripts/check-deps.sh` rule 2 and 5 keep UIKit and UserNotifications out of it) signs `POST /push/v1/register` with the node key through a new ANetNode call (`signPush(action:body:)` returning the four headers), using the preimage above and the golden vector as a unit test. Environment from the build: debug and development profiles `sandbox`, TestFlight and App Store `production`. Re-register on token change, on key rotation (the signature uses the current key state), on hub change; unregister on deregister and when the user turns the feature off. Registration failure is not an error the user sees; the app works without it.
3. Wake handler: `application(_:didReceiveRemoteNotification:fetchCompletionHandler:)` runs `drainMailbox(budget: 25 s)` and calls the handler with `.newData`/`.noData`/`.failed`. It must also run when the app is launched by a wake. Idempotent against the foreground poller.
4. Notification Service Extension target (T0: none; T1: new xcodegen target `ANetHiNotify`, `chat.anet.hi.notify`): `didReceive` polls (never acks), opens envelopes, sets the title/body, stashes sealed envelopes in the App Group; `serviceExtensionTimeWillExpire` returns the generic content; `ANET_PUSH_TITLE`/`ANET_PUSH_BODY` strings in en and zh-Hans in the app and the extension. Relax `scripts/check-deps.sh` rule 6 for `ANetWire` only, with a test that the extension imports nothing else from ANetKit.
5. Live Activity: request with `pushType: .token`; observe `pushTokenUpdates` and POST `/push/v1/live-activity` (`ttl` up to the activity's remaining life, `0` on end); observe `Activity<AgentActivityAttributes>.pushToStartTokenUpdates` and include `la_start_token` in the next register; the `ContentState` fields must match what the sender sends and must decode with default `JSONDecoder`. `AgentActivityAttributes` lives in `Shared/HiActivityViews.swift`/`HiShared.swift` and is used by `App/Sources/LiveActivityBridge.swift` today with local updates only. Handle `ActivityAuthorizationInfo().frequentPushesEnabled`.
6. Background URLSession transport for the kernel (`ModelTransport`, section 3.3): one session identifier `chat.anet.hi.model`, `sessionSendsLaunchEvents = true`; recreate it at every launch before anything else (Apple doc, "Recreate the session if the app was terminated"); app delegate adaptor stores the `handleEventsForBackgroundURLSession` completion handler and calls it from `urlSessionDidFinishEvents`; `taskDescription` = `run_id:step`; request and response files in Application Support with `.completeUntilFirstUserAuthentication`; redaction guard and `verifyOutbound` before the file is written; persisted placeholder table; non-streaming request; per-run relaunch counter.
7. `BGContinuedProcessingTask` for user-started runs (doc 13 section 4.3): identifier `chat.anet.hi.run.<id>`, real progress, expiry handler parks the run and hands the next step to item 6.
8. Delegation (section 3.1 F): the CommandHub grant, the "Continue on your computer?" sheet, and the run-state export. Separate work item; needs the computer agent side.
9. Privacy: update `PrivacyInfo.xcprivacy` and the App Store privacy answers for the push token (whether a push token counts as "Device ID" collection is [unverified]; ask App Review's guidance), the in-app disclosure from section 4, and the Settings toggle "Wake this phone when mail arrives (through Apple)". Add the relay to doc 13's list of third parties.
10. Tests: preimage golden vector; `PushRegistrar` against `anet-push` started by `scripts/anet-rig.sh`-style script on the Mac (the relay builds for darwin: `GOOS=darwin GOARCH=arm64`); simulator cannot receive real APNs (doc 13 section 8): device test with `anet-push sendtest`.

### 7.4 Decisions the owner should make before integration

- T0 or T1 for the notification extension (keys in a shared keychain group, section 1.2).
- Whether to apply for the notification-filtering entitlement.
- Default wake interval (15 min silent, 60 s alert) and whether alert wakes are offered in Settings at all.
- Whether delegation (3.1 F) is in the first release.

## 8. What was verified by running, and what was not

Run on this Linux box (Go 1.26.7), 2026-12-03:

- `go vet ./...` and `go test -race -count=1 -cover ./...`: all 7 packages pass. Coverage: apns 93 %, server 90 %, auth 90 %, tap 85 %, hubdb 83 %, store 82 %, cmd 31 % (flag plumbing and `serve` start-up are covered by the end-to-end test instead). Every handler has tests: registration (valid, replace, defaults, 7 validation refusals, stranger, replay, wrong action), unregister (one, all, bad, pending timer cancelled), live-activity registration, healthz, rate limit; the dispatcher (content-free payloads, alert payload, coalescing of a burst of 20 into 2, per-device limits, `410` and `BadDeviceToken` delete, retries on 429/503/network, give-up after 3, no retry on a permanent error, logs carry no tokens or AIDs); the watcher (registered AIDs only, resume from cursor, restored hub, acked-before-read rows, schema refusal and recovery, read errors); the internal sender (update, end, start, dead token, validation).
- Signature scheme: acceptance; 15 refusal cases (headers, a repeated header, AID, canonical numbers, clock skew both ways, signed before start, body, path, action, audience, hub-domain signature, unknown AID, departed AID, hub down, oversize body); replay and out-of-order window; forged requests do not burn times; KEL rotation picked up with one refetch; the old key state refused; cache TTL; sweep; golden preimage.
- APNs client against a local HTTP/2 TLS server (HTTP/2 confirmed by `r.Proto`): headers, payloads, ES256 signature verified with the public key, 64-byte `r||s`, token reuse and renewal, `ExpiredProviderToken` retry, nine status/reason classifications, network error, unknown environment, bad key files.
- End to end (`server/push/scripts/e2e.sh`, 15.9 s): `anet-rig.sh` built and started a hub and two nodes from `/data/projs/anet-ref` (hub 0.3.3, own directory `/tmp/anet-rig-push`, port 18188); node B's real identity registered with the real `anet-push` binary (node A's attempt to register B's AID was refused); B's daemon was stopped; node A sent B a task; the fake APNs received `POST /3/device/5e5e...` with `apns-push-type: background`, priority 5, collapse id `anet-wake`, a bearer token, and body exactly `{"aps":{"content-available":1}}`, containing neither AID, the token nor the message text; a burst of 3 more messages produced one trailing wake (not 3); after re-registering with `alert` the next message produced an alert push with `mutable-content:1` and no text; after unregister, no further pushes; the relay's log contained none of the AIDs, token or text.
- `anet-push hubtap` against that live rig hub: `/v1/check` 204, `/v1/max` and `/v1/since` answered over the socket with only ids and AIDs; a copy of the rig's `hub.db` set to `user_version 4` made `anet-push check` exit 3.
- `deploy/install.sh`: `bash -n`; `check`, `install` (twice: second run keeps the env file and the old binary as `.prev`), `start`, `nginx` (diff shown, idempotent), `rollback` and `rollback --purge` against a sandbox root with a fake `systemctl` and `nginx` and a copy of the production vhost: the vhost after rollback is byte-identical to the original. `systemd-analyze verify` on both units: only complaint is the binary not existing here.
- Read-only on emax: unit file, directory modes, vhost, `hub.db` schema (above). Nothing was changed there.

Not verified (and why):
- Any real APNs behaviour: no key. The client follows Apple's documentation but has only been run against a fake. First proof is `sendtest`.
- Any iOS behaviour (NSE after force-quit, continued-task duration, relaunch delay growth, silent-push rate): no device in this session.
- The systemd sandboxing of both units (no root here); the tap on a real read-only mount; `IPAddressAllow` ranges.
- `install.sh` on emax itself, and `nginx -t` with the real binary.
- Load: the watcher's cost against a busy production mailbox (production had 90 rows for 8 AIDs at 2026-12-03 13:42, so it is small today).

## 9. Risks and open questions, ranked

1. The background-URLSession hop delay is unpublished and may make multi-step unattended runs impractical. Mitigation: continued task first, few hops, delegation fallback, measure on a device before promising.
2. Continued-task duration is unpublished; may be shorter than typical runs.
3. A visible alert is the only wake that runs code without the app; without the filtering entitlement it always shows a banner. Silent pushes stay optional hints.
4. T1 puts key material in a shared keychain group; compromise of the extension exposes the node's keys.
5. The relay adds an AID-to-token link at the hub operator. It is deleted on unregister and on `410`; there is no backup of `push.db` by design (losing it means phones re-register at next launch).
6. v1 depends on the hub's table layout. Guarded by the schema check, visible on healthz, and the v2 hook (5.2) removes it.
7. `apns-push-type: background` with priority 5 for a wake the user did not expect may be dropped by iOS under Low Power Mode [unverified]; the foreground poller and `BGAppRefreshTask` remain the baseline.
8. App Review: remote-notification plus processing plus continued task for an agent app is the riskiest declaration set (doc 13 section 10 item 3).


## Deployment log

- **2026-12-03, lead.** Deployed on emax:
  - Relay `anet-push` (dev build of branch harness/resident-node) and `anet-push-tap`, installed with `install.sh install` then `start`.
  - APNs key `978FU6A8JH` at `/etc/anet-push/AuthKey.p8` (root, 0600). The uploaded copy in /root was shredded.
  - Dry run is off.
- **Key check.** `anet-push sendtest` with a random device token got `400 BadDeviceToken` from both sandbox and production. The key authenticates in both environments (one key, Sandbox & Production).
- **nginx.** `include snippets/anet-push.conf` was added before `location /` in the 443 block of the hub vhost, followed by `nginx -t` and a reload.
  - Hub `/healthz` was unchanged before and after.
  - `/push/healthz` returns ok with watcher ok.
  - An unsigned register returns 401 (auth_headers), both locally and from outside.
- **Incident caught before the reload.** `install.sh nginx` had written its backup as `sites-enabled/hub.agentnetwork.org.cn.anet-push.bak`. Because nginx loads every file in sites-enabled, `nginx -t` warned about a duplicate `server_name hub.agentnetwork.org.cn`.
  - The backup was moved to `/var/lib/anet-push-deploy/hub.agentnetwork.org.cn.bak` before the reload, so production never loaded the duplicate.
  - The script now writes backups there.
- **Network note.** From the Linux dev box (Ink93), about 40% of HTTPS POSTs to hub.agentnetwork.org.cn time out, to the hub's own endpoints as well as /push/. This is the same path loss that breaks SSH key exchange from that box. Requests from emax itself are instant. This is not a relay fault.
- **Rollback.** `bash /root/anet-push-deploy/install.sh rollback` (add `--purge` to remove the state and the user).
- **2026-12-04, lead. Redeployed from harness/resident-node `a53a102`** (p2b/push merged: 512-character Live Activity token, `[wake, alert]` with `content-available`, refusals held).
  - Built locally: `go test -race ./...` and `scripts/e2e.sh` pass.
  - `install.sh install /root/anet-push-deploy/anet-push.p2b`: the env file was kept, and the previous binary is at `/opt/anet-push/bin/anet-push.prev`. Deploy files and units are unchanged since the first deploy.
  - `systemctl restart anet-push-tap anet-push`: both active, log line `anet-push p2b-a53a102 listening`.
  - `/push/healthz` ok (watcher ok) locally and from outside; hub `/healthz` 200; unsigned register 401.
  - Rollback: `install -m 0755 /opt/anet-push/bin/anet-push.prev /opt/anet-push/bin/anet-push && systemctl restart anet-push`.

## 10. iOS client as built (phase 2, branch p2/pushc)

Owner decisions applied: the relay is `https://hub.agentnetwork.org.cn/push/`; the default hub of the app is `https://hub.agentnetwork.org.cn` (`HubDefaults`); T1 is built (Notification Service Extension, keys through a shared keychain access group); the notification-filtering entitlement is not assumed.

### 10.1 Pieces

| Piece | Where | What it does |
|---|---|---|
| `PushAuth` | `Packages/ANetKit/Sources/ANetWire/PushAuth.swift` | the `anet-push/v1/...` preimage and the four headers; `defaultService(origin:)` = host (+ non-default port) + `/push` |
| `ANetNode.signPush` | `ANetNode.swift` | signs with the CURRENT key state, never creates the identity, strictly increasing time per relay (`MonoClock`) |
| `PushRegistrar` | `App/Sources/Harness/Push/PushRegistrar.swift` | register / unregister / live-activity; back-off 1, 4, 16, 64, 256 s (a wake: 2 attempts); `ts_stale` / `replayed` re-sign at once (twice); `unknown_aid`, 404, clock errors are "not now", not errors; re-register when anything changed or after 24 h; logs carry the first 4 bytes of a SHA-256 only |
| `PushCenter` | `.../Push/PushCenter.swift` | when: launch, token, settings, node `.ready`, after a wake. Wanted = node on AND `pushWake`; topics `wake`, plus `alert` when `remind` and no ANet Inbox is paired (19 section 7); withdraws on switch-off, node-off and before `forgetHub` |
| `PushWake` + `ANetHiAppDelegate` | `.../Push/PushWake.swift`, `AppDelegate.swift` | `didReceiveRemoteNotification` -> `HarnessRuntime.wake(.notification)` (drain, route to `InboundTaskRouter`/mirror, engine turns) inside 25 s (work stops 3 s earlier), `engine.quiesce()` when in the background, the completion handler answered exactly once (`.newData` / `.noData` / `.failed`); expiration handler and own timer (budget + 2 s) both end through one gate |
| Live Activity tokens | `LiveActivityBridge.swift` | `Activity.request(..., pushType: .token)` when push is wanted; `pushTokenUpdates` -> `/push/v1/live-activity` (ttl 12 h, ttl 0 when it ends); `pushToStartTokenUpdates` -> `la_start_token` of the next registration |
| Extension (T1) | `Extensions/Notify`, `Packages/ANetKit/Sources/ANetNotify` | alert push -> poll the hub (signed, never acks) -> open envelopes with the epoch keys -> "<computer name>" + "Sent you a result / task / message" in the app's language; any failure or 20 s -> the generic text |
| Key mirror | `NotifyMirror` | only while `remind` is on AND iOS allows notifications: copies `sign.current` and `epoch.*` into the shared access group (`AfterFirstUnlockThisDeviceOnly`) and writes a snapshot (AID, hub, key state, computer names) in the App Group; removed when either is turned off, on switch-off and on forgetting the hub |

### 10.2 Things that are decisions, not facts

- The extension does not verify the sender's signature (it has no KEL): a name in a banner is "who the message says it is from". Tapping opens the app, which verifies. An unknown sender is never named.
- ~~Alert-only devices (`remind` on) get no silent wake.~~ Fixed in 10.3: with `remind` on the phone registers `[wake, alert]` and the relay's alert carries `content-available`, so reminders never cost the wake.
- `pushWake` is **on by default since 2026-12-04** (lead decision, owner informed, no objection): the owner goal is that a task keeps running until it is done. It only acts while the node switch is on, and the drawer text under it (`bg.push.d`) says what Apple and the relay learn. It is the one switch that tells them mail arrived; the user can turn it off there.
- The extension's `Info.plist` has the same `NSAllowsLocalNetworking` as the app; plain http can only ever be configured by DEBUG builds (`HubURLPolicy`).
- Provisioning: `scripts/asc_provision.py` (not run here) enables `PUSH_NOTIFICATIONS` on `chat.anet.hi`, adds `chat.anet.hi.notify` and rebuilds the four development profiles. The App Group must also be associated with the new App ID in the portal. Keychain sharing needs no capability (the development profile carries `<Team>.*`). Distribution profiles are not covered.

### 10.3 Phase 2b review (2026-12-03, branch p2b/push)

The code of 10.1 had been compiled only in parts and none of its app tests had run. Review, fixes and what was run:

**Wrong, now fixed**

1. The notification-centre delegate (new in 10.1) answered every foreground notification with "do not show" and started a push wake for each one: the person's own reminders (`chat.anet.hi.reminder.*`) never showed while the app was open, local harness notices and any tap started a wake. `ForegroundNotice` classifies by trigger and identifier: a relay push (`UNPushNotificationTrigger`) wakes and is not shown; a reminder is shown (banner, list, sound); the harness's own notices stay hidden; a tap starts a wake only for a relay push.
2. Turning "Remind me" on replaced the silent wake by visible alerts that do not run the app (topics `alert` only): the opposite of the owner's goal. The phone now registers `[wake, alert]`; the relay (`server/push`, `AlertWakePayload`) adds `content-available` to the alert for such a device. The deployed relay accepts both topics today and sends the plain alert until it is redeployed.
3. The simulator's Live Activity push-to-start token is 256 hex characters and its update token too; the relay accepted 200 at most and answered `bad_token`, which took the WHOLE registration down: no wake at all. Seen in the first simulator run. Relay: tokens up to 512 hex characters. App: a registration refused with `bad_token` while it carried `la_start_token` is sent again at once without it; a token of a shape the relay cannot take is never sent.
4. A refused registration was sent again after every wake (the e2e log showed it every 3 s). The registrar now holds a refusal for 6 hours unless something changed or the caller forces it (token change, switch change).
5. The extension's key copy stayed while iOS notifications were off (no banner can show then). Now it exists only while reminders are on AND notifications are allowed.
6. `scripts/push-e2e.sh` had no alert or deliver phase, shared Mac temp files with other streams, missed the app's output (stdout buffered) and grepped a log line that did not exist. Rewritten: `perm`, `app`, `admit`, `bg`, `wake`, `deliver-wake`, `deliver-alert`, per-simulator files, `NSUnbufferedIO`.
7. `scripts/asc_provision.py` deleted old profiles on the server but left them installed: the Mac has three copies of each "ANetHi Dev ..." profile and Xcode picks by name. It now removes stale local copies; `scripts/check-profiles.sh` reports what each installed profile carries. `mac.sh`'s `ANETHI_NO_APPGROUP` escape hatch now also blanks the extension's entitlements.
8. Copy: `node.enable.d` now says which hub is used by default; `bg.push.d` says messages, not mail, and what reminders do (the phone opens the message itself to say who wrote).

**Security review**

- Mirrored to the extension: `sign.current` (the node's current Ed25519 signing seed) and every `epoch.*` X25519 private key, nothing else (no recovery seed, no LLM key, no vault). Group `<Team>.chat.anet.hi.shared`, service `chat.anet.hi.notify`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not synchronizable: the same class as the node's own store (`Keystore.swift:127`), so no downgrade. Seen on the simulator: every mirrored item reports class `cku` and the shared group (`E2E probe on: mirror ...`).
- Written: at each `PushCenter.reconcile` (launch, token, node ready, foreground, after a non-poll wake) while push is wanted, reminders are on and notifications are allowed. Wiped: reminders off, notifications refused, push switch off, node off, before forgetting the hub. Not wiped: on app deletion (iOS keeps keychain items; the node's own keys survive too) and on `resetIdentity` (no UI calls it today; a future caller must call `PushCenter.withdrawNow()` first).
- Exposure: the signing seed lets whoever controls the extension process act as the node (poll, register, send). relayauth v2 has no narrower credential for "may poll"; a poll-only subkey would need a hub change. This is the cost of T1 the owner accepted.
- The extension never acks, never writes the journal, does not verify the sender's signature (no KEL): a name shown is "who the message says it is from", and only names of the owner's paired computers are shown, never task text.
- The relay learns: AID, device token, environment, topics, Live Activity tokens with run ids (the app's task ids, e.g. `task_...`), and the time mail arrived for the AID. Its log carries 8-hex-character hashes only (checked: `artifacts/push-client/relay.log`). App logs: `PushLog.tag` hashes, lengths, outcomes; the extension logs a reason code or a count. DEBUG e2e lines print the phone's AID (DEBUG only).
- Cross-language signature check: `server/push/internal/auth TestSwiftSignedRequests` verifies 8 requests signed by `ANetWire.PushAuth` (passes); the simulator run adds the real thing: the app's `ANetNode.signPush` registration, unregistration and Live Activity requests were accepted by the Go relay (`push registered ... topics=wake,alert`, `live-activity ... -> registered`).

**Default of "Wake this phone"**: off (no spec rule says otherwise). Proposal for the owner: on by default when the node is switched on, with `bg.push.d` shown under the node switch. Reason: the owner's goal is tasks that keep running; the ping is content-free and the hub operator who runs the relay already sees when mail arrives; the one new fact is the link AID to Apple device token. Not changed here.

**Default hub**: Release: switching the node on configures `https://hub.agentnetwork.org.cn` when no hub is set (`HarnessHost.enable`); a configured hub or an invite wins; "Forget hub" stays forgotten. DEBUG: only with `-HiDefaultHub`/`HI_DEFAULT_HUB`, so tests never register at the production hub. The Hub drawer pre-fills the production address in every build (one tap on Save); that is a person's action. `HubDefaultsTests` cover the three rules.

**Simulator end to end** (rig hub 0.3.3 at 127.0.0.1:18388, relay built from this branch with `--apns-dry-run` at 19199, both tunnelled to the Mac; iPhone 13 Pro Max simulator, iOS 27.2; evidence in `artifacts/push-client/`, index there):

| Step | Result |
|---|---|
| Notification permission | granted by tapping Allow (`PushPermissionUITests`); `simctl privacy` has no notifications service |
| Registration with the simulator's real APNs token (160 hex) | first run refused (`bad_token`, the 256-character push-to-start token, item 3); after the fix `push register retry without la_start_token la_len=256` then `push registered token=8887a997 env=sandbox topics=wake`; with reminders `topics=wake,alert` |
| Rig node A sends the phone a task | relay: `dry-run push type=background prio=5 ... token=8887a997 bytes=31` (wake only) and `type=alert prio=10 ... bytes=141` (wake+alert) |
| `simctl push` of the exact wake payload | refused by simctl: "Notification has no user visible content" (UNErrorDomain 1401); a badge-only variant too (2002). The relay's exact wake cannot be delivered to a simulator |
| `simctl push` of the alert+wake payload, app in background | banner with the generic text ("ANet Hi / 有新动态": the loc keys resolve in the SYSTEM language, zh here, not the app's); SpringBoard turns `content-available` into a background-fetch action answered in 3 ms without calling `didReceiveRemoteNotification`; the extension was not launched (no `notify start` line) |
| Same, app in the foreground, mail waiting | `notification in the foreground kind=push` -> push wake -> `wake answered newData` 3.2 s later; rig node A saw its task COMPLETED at that moment (the phone ran it with the faux model and replied) |
| Extension logic (`-HiE2EProbe`: the app runs `NotifyRun` with the App Group snapshot and the shared keychain group, never draining) | nothing waiting: `ANet Hi / You have new activity` (`generic(nothing_opened)`); after a task from the rig: `Rig computer / Sent you a task` and `[zh-Hans] Rig computer / 发来一个任务` (`opened(1)`) |
| UIKit reaches the wake handler through SwiftUI's adaptor | `WakeHandlerReachabilityTests` (the process delegate answers `application:didReceiveRemoteNotification:fetchCompletionHandler:`) |

Not shown on the simulator, and why: the background wake entry point (`didReceiveRemoteNotification` in the background) and the extension process itself. `simctl push` does not exercise them on Xcode 27.2; only a real APNs push does (a simulator on Apple silicon receives real sandbox pushes, which needs the APNs key on emax: not allowed in this phase), or a device. First device check: section 10.4 step 6.

### 10.4 Device signing: what the lead does (exact checklist)

State on 2026-12-03 (`scripts/check-profiles.sh` on the Mac, `artifacts/push-client/profiles-before.txt`): the installed "ANetHi Dev chat.anet.hi" profile has NO `aps-environment`; "ANetHi Dev chat.anet.hi.notify" does not exist; each of the other three names is installed three times. The App IDs are ready: `chat.anet.hi` has Push Notifications and App Groups, `chat.anet.hi.notify` exists with App Groups (`group.chat.anet.hi`) and Push Notifications (the owner, 2026-12-03).

What each target must be signed with (from `project.yml`):

| Target | Bundle id | Profile name (`PROVISIONING_PROFILE_SPECIFIER`) | Entitlements the profile must allow |
|---|---|---|---|
| ANetHi | `chat.anet.hi` | ANetHi Dev chat.anet.hi | `aps-environment` development (Release: production), `com.apple.security.application-groups` [group.chat.anet.hi], `keychain-access-groups` [JDE8LX3UR4.chat.anet.hi, JDE8LX3UR4.chat.anet.hi.shared] (covered by `JDE8LX3UR4.*`) |
| HiWidgets | `chat.anet.hi.widgets` | ANetHi Dev chat.anet.hi.widgets | application-groups |
| HiShare | `chat.anet.hi.share` | ANetHi Dev chat.anet.hi.share | application-groups |
| ANetHiNotify | `chat.anet.hi.notify` | ANetHi Dev chat.anet.hi.notify | application-groups, `keychain-access-groups` [JDE8LX3UR4.chat.anet.hi.shared] (covered by `JDE8LX3UR4.*`); no `aps-environment` (an extension does not need it) |

Steps (on Ink93; the Mac does the work):

1. In the developer portal, check once that `group.chat.anet.hi` is ticked under App Groups for all four App IDs (the API cannot associate groups; widgets and share were done 2026-12-01, notify by the owner today). Keychain sharing is not a portal capability: development profiles of explicit App IDs carry `JDE8LX3UR4.*`.
2. `ANETHI_REMOTE_DIR=work/anethi scripts/mac.sh provision --app-groups` (runs `scripts/asc_provision.py` on the Mac: ensures the four bundle ids, `APP_GROUPS` on all four, `PUSH_NOTIFICATIONS` on `chat.anet.hi` (already on: "already enabled"), deletes and recreates the four "ANetHi Dev ..." profiles with every enabled device and development certificate, and now removes the stale installed copies before installing the new ones).
3. **Done 2026-12-04**: provision regenerated all four profiles; `check-profiles.sh` ends with `profiles: ok` (app and notify `aps-environment development`). The script had read a plain-string entitlement as JSON, which `plutil` refuses, so it printed `-`: the "NO aps-environment" of 2026-12-03 was most likely this misread, not the profile. Fixed (raw fallback). `scripts/mac.sh sh 'bash scripts/check-profiles.sh'` must end with `profiles: ok`: app profile `aps-environment "development"`, all four with `group.chat.anet.hi`, app and notify with `JDE8LX3UR4.*`. If the app profile still lacks `aps-environment`, Push was not on the App ID when the profile was generated: enable it in the portal and repeat step 2.
4. `scripts/mac.sh build-device` (Debug: `APS_ENVIRONMENT=development`). Then on the Mac: `codesign -d --entitlements :- build/DD/Build/Products/Debug-iphoneos/ANetHi.app` shows `aps-environment development` and both keychain groups, and the same command on `.../PlugIns/ANetHiNotify.appex` shows the shared group and the App Group.
5. `scripts/mac.sh run-device`. On the phone: Settings > Network > switch the node on (Release-like builds join the default hub; a DEBUG build needs the hub typed or an invite), Background > "Wake this phone when messages arrive" on. `scripts/mac.sh log-device 60` shows `PUSH push registered token=xxxxxxxx env=sandbox topics=wake`; `curl https://hub.agentnetwork.org.cn/push/healthz` keeps `ok`.
6. First device proof of the two things the simulator cannot show: from a paired computer send the phone a task with the app in the background: the relay's `sent` count on healthz rises and `log-device` (a DEBUG build's console) shows `PUSH remote notification received wake=true state=2` then `PUSH wake answered newData background=true`. Turn "Remind me" on, background the app, send again: the banner names the computer ("Office computer / Sent you a task"); the extension's own line `notify result opened 1` is in Console.app (device, subsystem `chat.anet.hi`, category `notify`), not in `log-device`, which follows the app process only. Repeat once with the phone locked (after first unlock).
7. Do not build Release with these development profiles: Release sets `aps-environment production` and the signature fails against a development profile. TestFlight / App Store use four App Store profiles (same entitlements, `aps-environment production`), "ANetHi AppStore <bundle id>", made by `scripts/asc_provision.py --distribution` with an Apple Distribution certificate; the Release configuration signs with them (`scripts/mac.sh archive`, `testflight`). No APNs certificate is needed anywhere: the relay uses the token key 978FU6A8JH for both environments.
8. **Done 2026-12-04** (deployment log). Redeploy the relay from this branch (section 7.2 step 2-3) to get items 2 and 3 of 10.3 on production: until then a phone with reminders on gets alerts without `content-available`, and a push-to-start token above 200 characters is dropped by the app's fallback (the wake still registers).

### 10.5 Rings on the phone (ANet Hi 0.3.1, build 4)

ANet Inbox 0.4.1 announces a finished task, a failure and every request with its own push, a ring (design "Audible push", revision 2,
section 4.3). The relay keeps the silent wake of section 6 unchanged: a ring is a separate alert push that the relay sends only for a
registered ring hash. The phone's side:

- Secrets. One ring secret S (32 random bytes) per paired Inbox that offers `ring`. S stays in the app's own keychain group (service
  `chat.anet.hi.ring`, account `ring.<inbox key>`, with its sequence number, the previous secret and the retirement marks). The extension
  receives only the seal and collapse keys derived from S, in the shared group (`RingKeyStore`, accounts `seal.<key>` and `col.<key>`,
  `.prev` for the previous ones). The relay stores only the hash of the ring token, never S.
- Registration. `PushRegistrar` adds `rings` (sorted, at most 8 hashes, 64 lower-case hex characters each) to the body; `topics` stay
  `wake` while an Inbox is paired. The answer of anet-push 0.3.0 (`features`, `rings_taken`) is recorded with the hashes the relay holds.
  A relay that refuses the member (0.2, `400 bad_body`) is registered again at once without it; the phone does not offer rings to that
  relay again for 24 hours (`push.ringsRefusedAt`). A hash that another AID holds gives that Inbox a new secret, at most once an hour.
- Order. The relay first: the phone declares a secret to the Inbox (`hello` with `ring`) only after the relay holds its hash. To stop
  (the switch, notifications denied), the phone first sends `hello` without `ring`, then registers without the hash, and deletes the
  keys after the ring lifetime and the skew (4 h 5 min), so rings sealed earlier can still be opened. An Inbox that is never reached
  loses the hash after 24 hours in any case. Push wake off or the harness off withdraws the whole registration at once
  (`PushCenter.featureOff`) and retires every secret (`PushCenter.retireRings`); the keys still go 4 h 5 min after the Inbox was told,
  or 24 h plus 4 h 5 min after the retirement, checked at launch, on every foreground and after every wake while push is not wanted.
  A removed Inbox loses its keys at once (with the harness on; with it off the paired Inboxes are not known and every secret retires).
- Rotation. Every 30 days, and after three unreadable rings, a new secret is made; both hashes stay registered, the old keys stay readable
  until the Inbox reports the new tag plus 4 h 5 min.
- Wanted only when it can be heard: push wake on, the Background switch "Notify me when a task finishes, fails or needs me" on (default),
  notifications authorized (not provisional) with alerts, a push token, the relay's ring endpoint, and an Inbox that offers `ring`.
- The Background drawer shows, with an Inbox paired, the switch, the previews switch (on by default; read by the extension from the App
  Group) and what currently stops rings: notifications, sounds or time-sensitive delivery off, no Lock Screen or Notification Center,
  the Scheduled Summary, a computer whose rings are not armed for 10 minutes or that turned them off, and unreadable rings.
- Entitlement. The app requests `com.apple.developer.usernotifications.time-sensitive` (`project.yml`). The App ID `chat.anet.hi` needs
  the Time Sensitive Notifications capability and the development and App Store profiles of the app must be generated again
  (`scripts/mac.sh provision`, section 10.4); not done in this change.

Tests: `PushRegistrarTests` `PushRegistrarRingTests`, `PushCenterTests` `PushRingTests`, `RingCenterTests` (secrets and keys, order,
stopping, rotation, `rings_taken`, unreadable rings, warnings, failure banners), `RingResponseTests` (taps and answers by verified
`userInfo`, the background-task assertion, withdrawal, the sound record of a ring shown in front). `RingE2ETests` (ANetNotifyTests,
`swift test --filter RingE2E`) runs the extension's logic on the 16 ring pushes that the relay's rig `server/push/scripts/e2e-ring.sh`
captured from a real ANet Inbox 0.4.1 and anet-push 0.3.0 (`Packages/ANetKit/Tests/RingE2E/ring-e2e.json`, with the rig's own
throwaway secret; `RING_E2E_DIR` points it at another capture): the fixed payload, opening and the collapse binding, the words of
every kind with previews on and off in both languages, categories, references and their MAC, closes replacing their requests in
order, duplicates, staleness, and foreign keys. Not exercised on a device: the
extension with a real ring push, sound and time-sensitive delivery (device checks T-D of the design, announced rounds).

## Owner decision 2026-12-04: join the default hub on first launch

- The node switch is on by default, and the first launch configures the default hub (`HubDefaults.productionURL`) in the background when no hub is set. This applies to every phone, Debug builds included.
- Simulators with the production default, and test or fixture launches (XCTest environment, `-HiFixture`, `-HiScene`, `-HiHarness*`), stay off. They never register an identity at the production hub.
- A stored owner choice (switch turned off) always wins.
- Code:
  - `HubDefaults.configuresOnEnable` / `nodeOnByDefault`
  - `HarnessSettings.defaultEnabled`
  - `HarnessHost.joinDefaultHubIfNeeded`, called from `enable` and from `attach(hub:)` at launch
- Tests: `HubDefaultsTests.firstLaunchJoinsOnADeviceOnly`.

## Owner decision 2026-12-05: an interrupted task continues when Hi is opened

Replaces D2's "no silent restart" for the case the owner raised. When the system takes the background time away from a run (the continued-processing task expires, or is cancelled from the system UI; iOS does not let us tell the two apart), the run is still paused at a checkpoint, and its id is recorded in `SystemPauses` (UserDefaults `hi.systemPausedRuns.v1`). The next time Hi is opened (launch, after the runs are read back from the journal, or return to the foreground), `LocalAgent.continueSystemPaused` resumes each such run through the presence controller, which also asks for continued processing again. A run the owner paused with Pause in Hi is never recorded there and stays paused; Pause and Resume in Hi clear the record. Runs that ended or are gone are forgotten. Crashes and plain kills need nothing new: the journal still says running and `recover` + the foreground wake carry on as before. Test: `LocalAgentTests.aTaskTheSystemPausedContinuesWhenHiOpensButTheOwnersPauseStays`.

## 11. The ring tier (anet-push 0.3.0, 2026-12-24)

Owner decisions of 2026-12-24: audible push for a task finished, a task failed and Needs you (approvals, questions, plans, attention), never for progress; no push while the owner is at that computer; the in-progress state live in the app only; content end-to-end encrypted, so that the hub, the relay and Apple see no titles, results or steps. The design is `anet-research/notes/anet-next/push-live-design.md` (revision 2); this section records the relay's part as built.

### 11.1 Why a tier of its own

The relay learns only the recipient AID of a mailbox row, so it cannot tell an Inbox's wake call from the answers to the phone's own calls; an audible alert per row would ring for rows the phone is collecting (section 1.2, no filtering entitlement). The ANet Inbox 0.4.1 therefore calls the relay directly for each event it wants heard, with a body sealed under a key only the phone and that Inbox hold (AES-256-GCM, fixed size), and the relay passes it on as one alert push. The phone's Notification Service Extension opens it locally, without a network call, and words the banner. The Inbox decides when to ring (owner away, quiet hours, the classes); the relay decides nothing about content.

### 11.2 Registration

`RegisterRequest.rings`: at most 8 distinct values of 64 lower-case hex characters, `hex(SHA-256(T))` of each ring token T (one per Inbox, two during a rotation of a ring secret); anything else is 400 `bad_ring`. After the device row is stored, the device's rings become exactly the given set; a hash another token of the same AID holds moves to this token (a new APNs token); a hash another AID holds stays with that AID and is listed in the answer's `rings_taken` (the phone makes a new secret for that Inbox); a registration without `rings` removes the device's rings. Unregister, a dead token (410, `BadDeviceToken`), a token that moves to another AID and a device dropped past the limit of 5 remove the rings concerned. The answer is `{"ok":true,"features":["ring"]}` (plus `rings_taken`), so a phone knows the relay offers rings; relay 0.2 refuses `rings` with `bad_body`, and the phone registers again without them.

Storage: `<data-dir>/ring.db` (`--ring-db`), apart from `push.db`, which stays at schema 1, so that 0.2 opens the data directory unchanged after a rollback:

```sql
CREATE TABLE ring (hash TEXT PRIMARY KEY, aid TEXT NOT NULL, token TEXT NOT NULL, registered_at INTEGER NOT NULL);
CREATE INDEX idx_ring_device ON ring(aid, token);   -- PRAGMA user_version = 1; another version is refused
```

### 11.3 The ring call

`POST /push/v1/ring`, `{"v":1,"token":"<43>","body":"<2086>","collapse":"<22>"}` (base64url without padding, canonical: 32, 1564 and 16 bytes), unsigned (the Inbox has no key of its own; the token, which only the phone and that Inbox can derive, admits the call). In order:

1. Its own limiter, `--ring-rate` 20 per second and `--ring-burst` 40, apart from the limiter of the signed endpoints: exhausting one leaves the other alone. 429 `rate_limited`, `Retry-After: 1`.
2. The body, at most 4096 bytes, decoded strictly (unknown members and trailing data refused): 400 `bad_body`; `v` other than 1: `bad_body`; then `bad_token`, `bad_ring_body`, `bad_collapse`.
3. The lookup of `hex(SHA-256(T))` in `ring.db`, then of its device in `push.db`; either missing: 404 `unknown_ring` (a ring whose device row is gone is removed). The phone registers and declares again when its Inbox reports this state.
4. Per ring token a burst of `--ring-hash-burst` 10, then one per `--ring-hash-every` 10 s; per device `--ring-device-hour` 60 an hour; a call takes from both or from neither. 429 `rate_limited` with `Retry-After` in seconds.
5. The push, then the answer: 202 `{"ok":true}` once APNs took it; 404 `unknown_ring` when APNs said the token is dead (the token and its rings are removed); 400 `apns_refused` when APNs refused it for good (a 4xx other than 429, such as `PayloadTooLarge`, `BadCollapseId` or `InvalidProviderToken`), which the Inbox drops at once, sending its hub wake; 502 `apns_failed` when APNs could not be reached, answered 429 or 5xx, or did not answer within 8 s, the relay's own retries (1 s, 4 s) included. The Inbox retries a 5xx on its own schedule; a relay restart therefore loses no ring that the Inbox has not seen accepted.

Logs carry `Hash()` values (first 4 bytes of SHA-256) of the ring hash, the AID and the APNs token; never the ring token, the body or the collapse value. Refused calls are counted, not logged. nginx needs no change: `location ^~ /push/` passes the path.

### 11.4 The ring push

Headers `apns-push-type: alert`, `apns-priority: 10`, `apns-topic: chat.anet.hi`, `apns-collapse-id: <collapse>`, `apns-expiration: now + 4 h` (`--ring-ttl`, the same for every ring). Payload (`apns.RingPayload`, about 2.3 KB):

```json
{"anet":{"c":"<22 characters>","s":"<2086 characters>","v":1},"aps":{"alert":{"loc-key":"ANET_PUSH_BODY","title-loc-key":"ANET_PUSH_TITLE"},"content-available":1,"interruption-level":"time-sensitive","mutable-content":1,"sound":"default","thread-id":"anet"}}
```

The same for every kind, close rings included; the extension lowers the interruption level and removes the sound where the kind asks for it. `anet.c` repeats the collapse header so that the extension can check that the body was sealed for it. A build without ring support (0.3.0 (3)) shows the generic words of the two keys with the sound.

Dispatch: rings are not coalesced (each is an event). Under the dispatcher's lock a ring stops the device's pending trailing silent push and becomes its latest push while it is on its way; once APNs accepted it, the next silent push comes at least the wake interval (15 min) later: APNs stores one notification per app for an offline phone, and a silent push must not take the place of a stored ring. A ring that APNs did not accept (the last of the device's rings in flight, none accepted, the token not dead) restores the device's previous latest push, unless a silent push went out meanwhile, and sends the wake that was due: the stopped trailing push, or mail that arrived during the ring, at once when the interval allows it, else at the interval's end. A message is therefore never left without a wake behind it. Silent wakes from mailbox rows are otherwise unchanged.

### 11.5 Health and operations

The public `GET /push/healthz` answers only `{"ok":bool}` with the status codes of before (503 when the watcher is stopped, stale or erroring, or APNs rejected the provider token or topic). `GET /internal/v1/health` on `--admin-socket` (`/run/anet-push/admin.sock`, mode 0660) answers the full object of before plus `version`, `features: ["ring"]` and the counters `rings_accepted`, `rings_unknown`, `rings_limited`, `rings_refused`, `rings_failed`; `install.sh start` and `status` read it with `curl --unix-socket`. `anet-push sendtest --ring` sends a ring push with random bytes as its body (build 3 shows "You have new activity" with sound; build 4 shows its silent "could not be read"). The version is 0.3.0 (`main.Version`, also set by `-ldflags "-X main.Version=0.3.0"`).

### 11.6 Verification

Unit tests (`go test -race ./...`): `internal/store/rings_test.go` (schema, replacement, move within an AID, refusal across AIDs, limits, deletions); `internal/server/ring_test.go` (registration with rings and every invalid form, `rings_taken`, rings following unregister, dead tokens, token moves and the device limit; the Inbox's contract vector call `contract/vectors/ring.json`, copied to `internal/server/testdata/ring-vectors.json`, answered 202 with the exact payload and headers; every 400 case; unknown and orphan rings; the ring limiter apart from the signed one; the limits per token and per device with `Retry-After`; the cancelled trailing wake and the delayed next silent push; the trailing wake and the next silent push kept after a refused or failing ring, and mail during a ring; APNs failures, permanent refusals as 400 `apns_refused`, transient ones as 502; logs without secrets, also for a network failure of the real APNs client); `TestRingPayload`; `TestSendTest` with `--ring`; the health tests on both routes. End to end without a real phone: `scripts/e2e-ring.sh` (`e2e/ring_test.go`) with a real local hub, anet-push 0.3.0 and 0.2, three nodes, ANet Inbox 0.4.1 (`ANET_INBOX_BIN`) and a fake APNs. The test acts as phone B (feature `ring`) and phone C (without it, the reference for 0.4.0), serves each phone's `message.send/1` itself to capture the wake bytes, and lets the Inbox reach `https://push.e2e.test/push/v1/ring` through a CONNECT proxy and a TLS front with a test CA. The crypto of the phone's side (keys, collapse, opening, tag) is checked against the contract vectors by `TestRingCryptoMatchesTheContractVectors`, which runs with the unit tests. The captured pushes and S go to `ring-e2e.json` for `swift test --filter RingE2E` (README).

- Dry run, 2026-12-24, on 10.2.2.93 (hub 0.4.0 release binary, anet 0.3.9, an unreleased build of the Inbox lane's working tree as `ANET_INBOX_BIN`): PASS in 18 min 8 s, 16 ring pushes. Task finished, task failed, request away, two requests of one task (distinct collapse values), their close rings (collapse equal to the request's; reasons `answered` and `cancelled`), a request made while present, rung at its check about one minute later, the request held in quiet hours (rung after the hold end), attention with and without a shown task: one ring each, every one opened with S to the expected body, the exact payload and headers, and no wake to B where C was woken. `finish` with `idle_s` 5, text, progress, the owner present: no ring, and B woken exactly as C. Answered by B: no close ring to B. Unregistered: the ring call got 404 `unknown_ring`, B received the hub wake, its `sync` and `GET /v1/devices` reported `unknown_ring`; after registering and declaring again it rang. Relay 0.2: 404 without a reason, state `unsupported`, hub wake. Relay stopped for 3 minutes: the front answered 502 to the retries and the ring arrived 7 min 40 s after the event (retry schedule 2 s, 8 s, 30 s, 2 min, 5 min). The run of record is the E2E stage's, with the released Inbox 0.4.1.
