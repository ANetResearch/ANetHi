# 11 - The ANet hub, as a sleeping phone node sees it, and the local interop rig

Status: research, verified against source and against a hub and two Go nodes I built and ran on Linux (rig in section 10). Scope: the hub-facing half of the native Swift ANet node (transport, endpoints, auth, mailbox, limits, presence, push), plus the rig the Swift tests run against. The envelope/KEL/key-set byte formats belong to the protocol doc and appear here only where the hub checks them.

Conventions. Paths are under `/data/projs/anet-ref/` unless stated: `Hub:` = `ANetHub/`, `Node:` = `ANet/`, `Core:` = `ANetCore/`. Every protocol claim carries `file:line`. "Rig-verified" means I ran it in the rig of section 10. "Source-derived" means read, not run. Hub = `anet-hub 0.3.3`, wire 3; node = `anet 0.3.9`; Core v0.16.x (`Hub: go.mod`, `Node: go.mod:5`).

---

## 0. Findings in one page

1. **Transport is plain HTTP/1.1 request/response. There is no WebSocket, SSE, long-poll, QUIC or streaming anywhere in the hub.** `grep -iE 'websocket|text/event-stream|long.?poll|apns|webhook|wake'` over `Hub: internal cmd` (non-test) matches nothing. TLS is not in the hub binary; the reference deploy puts nginx in front (`Hub: deploy/nginx-hub.conf.example`, README "Put TLS in front"). `Hub: cmd/anet-hub/main.go:354-361` builds a bare `http.Server` with only `ReadHeaderTimeout: 10s`.
2. **The mailbox is a short-poll queue.** The Go node polls `POST /relay/poll` every 1 s (`Node: internal/daemon/relay.go:38`). The hub answers immediately, empty or not. Collecting mail is the only liveness signal (`Hub: internal/aghub/server.go:1884`, `liveness.go:41`).
3. **Store-and-forward is exactly what a sleeping phone needs, and it is generous.** One SQLite row per sealed envelope in `relay_message`, kept until acked or 14 days (`Hub: limits.go:51`, `relay.go:680`). Per recipient: 5000 messages / 1 GiB queued (`limits.go:54-55`), of which non-contacts may use 500 messages / 64 MiB (`quota.go:31-32`). Ack deletes the row. Pagination is a cursor (`after_id`, ids only grow), page up to 1000 envelopes / 48 MiB. Rig-verified: node B stopped, 1 row queued (`class=2 size=3728`), B restarted, row delivered and deleted within seconds.
4. **Auth is a per-request Ed25519 signature (relayauth v2) over `method, request-target, body, hub AID, time`, plus replay protection.** There are no tokens, cookies or sessions on poll/ack. First contacts to a stranger use a separate 1-hour session with a MAC. The Swift node needs the hub's AID before its first signed call (`GET /hub/identity`).
5. **Two connection pools are mandatory.** The node keeps "signed" and "anonymous" hub requests on separate HTTP transports so a connection never links an anonymous send to the node's signed poll (`Node: internal/hubapi/sides.go:64`). On iOS that means two `URLSession`s with ephemeral configuration, `httpMaximumConnectionsPerHost` independent, no shared cookie or ticket store.
6. **There is no push or wake hook.** The cleanest place to add one is a single post-commit callback in `Store.RelayEnqueue` (`Hub: relay.go:343`), which both local sends (`server.go:1598`) and federated forwards (`fed_relay.go:462`) pass through. A device-token registration route needs a new signed action, which lives in ANetCore (`Core: relayauth/relayauth.go:33-88`). Section 7.
7. **Presence is poll-recency only**, published at hour resolution: `online_nodes` in `/stats`, `last_seen` (to the hour) and `quiet` (no poll for 1 h) in listings, and `recipient_quiet` in every `/relay/send` answer. Nothing is ever evicted for being quiet (`liveness.go:19-27`).
8. **The rig works.** Hub plus two Go nodes build with CGO off in about a minute or two, join in about 17 s, and exchange tasks both ways, including to a node that was stopped. Cross-compiled darwin/arm64 binaries run on the Mac; the Mac can also reach a Linux hub on its own `127.0.0.1` through `ssh -R` (rig-verified). Script draft in section 12.

**Two protocol facts that change the iOS design** (details in sections 5 and 8):

- **A Go requester gives up on a task 15 minutes after hand-over unless the phone confirms delivery.** `no_response_after` defaults to `15m` (`Node: internal/daemon/no_response.go:62`); an unconfirmed delegation then fails as `delivery_unconfirmed` and a cancel follows (`Node: internal/daemon/outbox_scan.go:5-9,29`). The confirmation is the phone's `dack`, sent in `/relay/ack`. A phone that wakes once an hour loses tasks from default Go senders even though the hub still holds the envelope. Source-derived; the rig showed the 15 min deadline in the sender's output (`delivery ... not delivered by 15:37, the task fails`) but I did not wait it out.
- **The node must republish its key set at least every 14 days.** It publishes epoch keys for the current UTC day plus 14 days ahead (`Core: seal/limits.go:22,28`); the hub refuses an envelope sealed to a key past `not_after + 1 h` with `409 kid_stale` (`Hub: relay.go:362-396`, `ErrKidStale` at `:76`). A phone that has not run for 14 days looks unreachable to senders even though its mailbox is fine.

---

## 1. What runs, and what a phone node talks to

`anet-hub` is one Go binary, pure-Go SQLite (`modernc.org/sqlite`), no CGO (`Hub: go.mod`; README "Single Go binary"). `main` (`Hub: cmd/anet-hub/main.go:238-345`):

- opens `<data>/hub.db` (schema version 3, `aghub.go:305`), creates the hub identity (`<data>/hub_identity.kel`) and review tag key on first start;
- starts janitors: relay TTL sweep every 10 min (`main.go:296`), outer-`exp` sweep every 1 min (`main.go:298`), inactive-account sweep hourly (`admission.go:76`), notice refresher, supply epochs;
- mounts `/hub/identity` and (when `<data>/federation.json` exists) `/fed/v3/*` beside the kernel handler (`cmd/anet-hub/mounts.go:23-30`, `wire_federation.go:38`). Federation is off in the rig.

The handler chain is `cors(wire3.Contract(limitBody(mux)))` (`Hub: server.go:433`). `wire3.Contract` stamps `X-ANet-Wire: 3` on every response and answers `426 wire_too_old` to a request with a missing or lower `X-ANet-Wire` on every non-GET/HEAD route and on all `/relay/*` and `/fed/*` (`Hub: internal/wire3/wire3.go:102-150`). Rig-verified:

```
$ curl -si -X POST $HUB/relay/poll
HTTP/1.1 426 Upgrade Required      X-Anet-Wire: 3
{"reason":"wire_too_old","error":"...","required_anet":"0.3.0","required_wire":3}
$ curl -si -X POST -H 'X-ANet-Wire: 3' $HUB/relay/poll
HTTP/1.1 401 Unauthorized
{"reason":"unauthorized","error":"Relay v2 authentication headers X-ANet-AID, X-ANet-TS, X-ANet-Seq, X-ANet-Sig are required; ..."}
```

CORS is wide open (`Access-Control-Allow-Origin: *`, `server.go:2017`); irrelevant for a native app.

The hub is not in the P2P data path and cannot read content. Each node dials out only (`Hub: README`, "Each agent runs an anet daemon that only dials out").

---

## 2. Transport and wire conventions

| Item | Value | Source |
|---|---|---|
| Protocol | HTTP/1.1 (Go `net/http`; HTTP/2 only if the TLS proxy offers it), JSON bodies, except `/relay/send` which is raw CBOR | `Hub: server.go:1261` (`EnvelopeContentType`) |
| Content types | `application/json` for everything but send; send is `application/vnd.anet.envelope+cbor`, exactly one value, no parameters | `Hub: server.go:1261,1742` (`envelopeContentType`) |
| Version header | `X-ANet-Wire: 3` on every request; hub answers with the same | `Hub: wire3.go:129`; `Node: internal/hubapi/hubapi.go:97-98` |
| Binary in JSON | base64url, no padding, strict: only `A-Za-z0-9-_`, no whitespace, no stray bits, one spelling per value. `DecodeB64` rejects everything else | `Node: internal/hubapi/hubapi.go:265-295`; `Hub: wire3/b64url.go` |
| Time | unix milliseconds, canonical decimal (no leading zeros, no `+`) in headers | `Hub: auth2.go:82-110` |
| Request decoding | JSON is decoded **strictly**: an unknown member is `400 bad_request`; a duplicate or missing required member too | `Hub: wire3/strict.go`; used at `server.go:677,1869,1910,1965` |
| Error body | `{"reason":"<code>","error":"<English sentence>", ...extra}`; clients branch on `reason` only. Code register: `Hub: internal/wire3/codes.txt` (about 50 codes); status mapping `reasons.go:100-212`; `Retry-After` on 429/502/503/507 | `Node: internal/hubapi/relay3.go:100-122` |
| Hub-side body caps | signed endpoints 1 MiB (`auth2.go:649`); `/register` 1 MiB (`server.go:627`); `/relay/session` 4 KiB (`session.go:~48`, `sessionBodyLimit`); `/relay/status` 16 KiB (`dack.go:59`); `/relay/send` = `MaxEnvelope` 96 MiB (`limits.go:53`) | |
| Timeouts | hub: `ReadHeaderTimeout` 10 s only; no body or idle timeout (long uploads are expected) | `Hub: main.go:348-361` |
| Node timeouts | background poll/send: 15 min; interactive poll: 12 s; short send-path hub calls: 10 s | `Node: relay.go:45,49`; `hub_client.go:940` |
| Redirects | the node refuses to follow any (`noHubRedirect`); do the same (`URLSessionTaskDelegate.willPerformHTTPRedirection` -> `completionHandler(nil)`) | `Node: hub_client.go:622` |
| Plain http | the node accepts `http://` and `https://` hub URLs, no userinfo/query/fragment (`hubjoin.go:340-351`). The rig uses `http://127.0.0.1:18088` | |
| Client address | the hub keys per-address limits on the socket peer, or on `X-Real-IP` only when the socket is loopback (nginx) | `Hub: limits.go:214-232` (`clientAddr`) |

Connection isolation (`Node: internal/hubapi/sides.go`). `Routes` (line 64) is the one table from route to side; a request whose route is not in it is refused locally before sending.

| Side | Routes | iOS |
|---|---|---|
| signed | `POST /relay/session`, `/relay/poll`, `/relay/ack`, `/register`, `/profile`, `/mailbox/revoke`, `/reviews`, `/x402/*`, `/agents/kel:push`, `GET|POST /agents/{self}/*` | `URLSession` A |
| anonymous | `POST /relay/status`, `POST /directory:bucket`, `GET /agents`, `GET /a2a/v1/agents`, `GET /hub/identity`, `GET /hub/kels`, `GET /agents/{hub}/kel`, `GET /x402/{supported,supply,issuance,issuance/head,witnesses}` | `URLSession` B |
| by access | `POST /relay/send`: access kind 0 (first contact, session MAC) goes signed; kind 1 (delivery credential) goes anonymous | choose per envelope |

---

## 3. Endpoints a phone node uses

All paths relative to the hub origin. "Auth" is section 4. All of it is Rig-verified for existence; shapes are from source.

### 3.1 Bootstrap

| Call | Auth | Request | Response | Notes |
|---|---|---|---|---|
| `GET /healthz` | none | - | `{"status":"ok","version","commit","built_at"}` + `X-Anet-Wire` | `server.go:306` |
| `GET /hub/identity` | none | - | `{"aid","kel","wire":3,"dir_max_bits":0}`; `kel` = base64url of the hub's key history | `Node: hubapi.go:500`; `Hub: internal/hubid/hubid.go:228-250`. Fetch first, pin the KEL; refuse a forked one (`Node: hub_client.go:896-945`) |
| `GET /stats` | none | - | `{"agents","federated_agents","tasks_completed","reviews","avg_rating","modules":[...],"online_nodes","version"}` | `aghub.go:1296`; the only hub-wide presence number |
| `POST /register` | v2 `register`, signed against the **submitted** KEL | `RegisterRequest` below | `RegisterResponse` | `server.go:537-720`, step order in the comment at `:629-655` |

`RegisterRequest` (`Hub: server.go:537`; `Node: hubapi.go:379`): `{"aid","name","caps":[],"summary","readme","kel":b64url,"enc_keys":b64url?,"prev_seq":n?,"a2a_card":{...}?,"pow":{"seed","nonce"}?,"check_only":bool?}`. `enc_keys` requires `prev_seq`. `RegisterResponse` (`server.go:582`): `{"aid","status":"registered","keys_status","keys_error?","card_status","card_error?","probation_until?","trial?","revocations":n,"key_state_notice?","key_state_notice_error?"}`.

Hub-side rules the Swift client must satisfy before `/register` can succeed (`server.go:851`, `:630-655`):

1. The KEL's tip must name **this hub as witness** (`tip.Toad == ToadAgent && tip.Witness == hubAID`), otherwise `400 witness_not_this_hub`. So the hub AID from `/hub/identity` is an input to KEL creation. `check_only:true` skips this and only asks "would you take me" -> `200 {"status":"admitted"|"open"}` or `403 admission_required`.
2. The KEL must replay, derive the claimed AID, not be deactivated, and (re-registration) only extend what the hub holds. Caps `seal.MaxKELEvents=256`, `MaxKELBytes=64 KiB` (`Core: seal/limits.go:65-66`).
3. Admission: a closed hub (the default) answers `403 admission_required {"aid"}` until the operator runs `anet-hub admit <AID>`. Open/window modes ask a 22-bit proof of work (`pow_required` with a `challenge`) and run a 72 h probation (README "Admission").
4. New-event timestamps within +-5 min of the hub clock (`kel_ts_out_of_window`).
5. A registered node re-registers on every start and whenever its capabilities change; this is never gated (`server.go:753-765`).

The Go node finishes joining by itself after the operator admits it: its join loop retries 15 s, 30 s, 1, 2, 5, 10 min, then every 10 min (`Node: hubjoin.go:359`). The Swift node should do the same with `URLSession`-compatible backoff, and treat `403 admission_required` as "show the admit line", not an error.

A newly registered account that **never collects its mail for 7 days** with no credit and no review is deregistered by the hub (admission stays; it can register again) (`Hub: admission.go:76,719-761`). Irrelevant once the node has polled once.

### 3.2 Keys and directory

| Call | Auth | Notes |
|---|---|---|
| `POST /agents/{aid}/keys` | v2 `keys`, `{aid}` must equal signer | body `{"keys":b64url(SignedEncKeySet),"prev_seq":n}`; `200 {"aid","keys_status":"ok"|"unchanged"}`; `409 keys_rollback {"stored_seq"}` when `prev_seq` is behind. `Hub: keys.go:428-470` |
| `GET /agents/{aid}/keys` | none | `{"aid","keys","kel"}`; own AID only on the node's side (`sides.go`), anyone's on the wire. `keys.go:394` |
| `POST /directory:bucket` | none | `{"prefix":b64url,"bits":n,"cursor"?}` -> `{"max_bits","entries":[{"h","box"}],"next"?,"partial"?}`. Each box is sealed under the target AID and opened client-side. `dir_max_bits` is 0 on a hub with fewer than 64 agents (whole directory returned: rig-verified). `directory.go:51-95` |

Delivery to an agent requires that agent to have published a key set (`kid_stale` otherwise, `relay.go:362`). The directory bucket is how a sender learns a recipient's KEL, key set, card and witness notice without naming it (`directory.go:23-40`); the Swift node needs `dirbox` open/seal to be reachable by Go senders. The key set carries the mailbox signing key (key 5) that signs delivery credentials (`Node: mbox.go:1-40`).

### 3.3 Relay

| Call | Auth | Request | Response |
|---|---|---|---|
| `POST /relay/session` | v2 `session` | `{"epk":b64url(32)}` | `{"sid","exp":ms,"enc","ct"}`; session key sealed to `epk`. `session.go:46-60,300` |
| `POST /relay/send` | by access kind | headers + body = the envelope bytes | `{"status":"queued"|"duplicate","rid":b64url(16),"via_hub"?,"recipient_quiet":bool}` |
| `POST /relay/poll` | v2 `poll` | `{"limit":n?,"after_id":n?}` (empty body allowed) | `{"messages":[{"id","envelope","accepted_at"}],"more":bool,"key_state_notice"?,"key_state_notice_error"?}` |
| `POST /relay/ack` | v2 `ack` | `{"items":[{"id":n,"handle"?:b64url(16),"dack"?:b64url(80)}]}` (1..1000; handle and dack together or neither) | `{"acked":n,"stored":n}` |
| `POST /relay/status` | none, anonymous, own connection | `{"items":[{"rid","handle","via_hub"?}]}` (1..64) | `{"items":[{"state":"queued"|"done"|"unknown","dack"?}]}` |
| `POST /mailbox/revoke` | v2 `revoke` | revocations of delivery credentials this node issued | `revoke.go:249`; `Node: hubapi.go:452` |

Send headers (`Hub: server.go:1384-1440,1480-1560`; `Node: relay3.go:27-60`):

- `Content-Type: application/vnd.anet.envelope+cbor`
- `X-ANet-Access`: base64url of outer key 7 of the envelope, byte for byte; at most 1024 chars; a CoreDet-encoded `seal.Access` of kind 0 (no cap, no proof) or kind 1 (cap + 64-byte sig + 64-byte proof).
- kind 0 only: `X-ANet-Session` (16 B), `X-ANet-MAC` (32 B), `X-ANet-TS` (decimal ms, within 5 min of hub clock). The MAC covers `ts, method, path, home, body` (`Core: relayauth/session.go`).
- optional `X-ANet-Home`: a hub AID hint.
- Must **not** carry `X-ANet-AID/TS/Seq/Sig` -> `400 identity_headers_not_allowed`. Kind 1 must not carry the session headers.

The send is checked in a fixed 11-step order (`server.go:1362-1384`); refusals cost no token before the step that refuses. The recipient reads `outer.to`, `kid`, `exp`, `access` from the envelope; the hub never opens it.

Poll response `id` is the recipient's cursor and what it acks; `rid` is what the sender is told and later asks `/relay/status` about; they cannot be derived from each other (`relay.go:23-26`).

### 3.4 Status codes a send can return

`400 bad_request|bad_envelope|expired|bad_exp|identity_headers_not_allowed`, `401 session_invalid|unauthorized`, `403 access_invalid` (one uniform body for every credential failure), `404 recipient_unknown`, `409 kid_stale`, `413 too_large|too_large_for_stranger`, `426 wire_too_old`, `429 rate_limited|strangers_busy|redelivery_limited` (+`Retry-After`), `502 home_unreachable`, `507 mailbox_full`. Table: `Hub: wire3/reasons.go:100-212`.

---

## 4. Authentication

### 4.1 Signed requests (relayauth v2)

Headers on every signed call (`Core: relayauth/relayauth.go:111-120`): `X-ANet-AID`, `X-ANet-TS`, `X-ANet-Seq`, `X-ANet-Sig`, plus `X-ANet-Wire: 3`. Signature = Ed25519 under the **tip** key of the node's KEL, over:

```
"anet-relay/v2/" + action + "/" + aid + "/" + hubAID + "/" + decimal(ts) + "/" +
base64url_nopad( SHA-256( method || 0x00 || requestURI || 0x00 || body ) )      // 43 chars
```

(`Core: relayauth/relayauth.go:122-160`.) `requestURI` is the origin-form target as sent (`r.URL.RequestURI()`, `Hub: auth2.go:499`): escaped path plus `?query` if any. A proxy that rewrites the path breaks verification. `body` is the exact bytes sent; for a bodyless request it is empty (the Go client sends `Content-Type` only when it has a body, `hub_client.go:322-376`). `X-ANet-Sig` is 86 chars of strict unpadded base64url (`DecodeSig`, `relayauth.go:194`). `X-ANet-Seq` is the KEL `key_state_seq` of the signing key; if it is not the current tip -> `401 key_retired` (no grace for a rotated-away key, `auth2.go:520-560`).

Actions (the `action` string): `poll`, `ack`, `register`, `profile`, `visibility`, `deregister`, `balance`, `ledger`, `redemptions`, `keys`, `session`, `revoke`, `review`, `liab_proof` (+ `fed_*` for peer hubs). A signature for one action fails for any other (`relayauth.go:33-99`). **Adding an action means changing ANetCore** (`validActions`).

Verification order (`Hub: auth2.go:490-520,596-640`): headers parse -> signer registered here (else `401 unauthorized` "not registered here; register first") -> body read under the cap -> `|ts - now| <= 5 min` (`MaxSkewMillis`, `relayauth.go:107`) -> signature under the stored KEL -> RC1 replay check. For `/register` the KEL used is the one in the body.

### 4.2 Timestamps and replay (RC1)

Each accepted `X-ANet-TS` of a signer is accepted **once**, and never at or below that signer's floor (`auth2.go:96-146`). The floor follows the largest accepted time minus `rc1W = 30 s`, so requests may arrive up to 30 s out of order. Consequences for the Swift client:

- Use a monotonic per-hub clock: `ts = max(nowMs, last+1)` (`Core: relayauth/monoclock.go:31`). A phone that backgrounds mid-request and retries must sign a **new** request with a new `ts`; reusing one is `401 replayed`.
- `401 ts_stale` carries `{"floor":N}` and header `X-ANet-TS-Floor`. Adopt it iff `floor <= now + 5min - 60s`, else treat the hub as unreachable (`monoclock.go:50-70`), and retry once (`Node: hub_client.go:322-376`).
- State is in hub memory only: after a hub restart a request signed before the restart is refused as outside the window or stale, so a phone resuming from sleep with a queued request signed hours ago must re-sign.
- K (number of remembered times) is 64 per registered agent, 16 for newcomers/probation (`auth2.go:150-152`); only matters for bursts >64 requests inside 30 s.
- Clock skew > 5 min: `401 unauthorized` "more than 5 minutes from this hub's clock". iOS wall clock is normally right; surface this error text to the user.

### 4.3 First contact and delivery credentials (send side)

- **Kind 0, first contact:** open a session with a signed `POST /relay/session` (`epk` = fresh X25519 public key). The hub returns `sid`, `exp` (1 h later), and `enc`/`ct` = the session key HPKE-sealed to `epk` for this hub AID and `sid` (`Core: relayauth.SealSessionKey/OpenSessionKey`, `session.go:300-390`). Limits: 4 live sessions per AID, 30 opens per hour (`session.go:39-48`), sessions live in hub memory (a hub restart ends them). Each send then carries the MAC.
- **Kind 1, delivery credential:** a capability the *recipient* signed with its mailbox key, class contact or stranger; the sender proves possession with `proof` over `env_digest`. No sender identity reaches the hub. The phone, as recipient, issues these and may revoke them with `/mailbox/revoke`; the hub holds the revocation list (31 days, `Hub: revoke.go:27,48`; `main.go:310`).

---

## 5. Mailbox semantics for a node that is asleep

### 5.1 Storage

`relay_message(id INTEGER PK AUTOINCREMENT, rid BLOB UNIQUE, to_aid, env_digest, class, cap_id, size, created_at, exp, payload, UNIQUE(to_aid, env_digest))`, plus `relay_redelivery` and the delivery-confirmation table (`Hub: relay.go:680-705`). `PRAGMA secure_delete=ON`. No sender, no kind, no interaction id, no kid (the kid is checked when queued and not stored, `relay.go:23-48`). `class`: 1 contact, 2 stranger (first contact is always 2; `seal.CapClass*`). Rig-verified row for a first contact: `class=2 size=3728 exp=NULL` for a 21-byte task text (the envelope is padded).

### 5.2 Enqueue (what happens while the phone sleeps)

`Store.RelayEnqueue` (`relay.go:208-345`), in one write transaction: duplicate `(to, env_digest)` -> answer `duplicate`, nothing written; redelivery count: the same digest at most 3 times per 24 h (`limits.go:293-296`); `kidAcceptable`: the envelope's kid must be in the recipient's registered key set and `acceptedAt <= not_after + 1 h` (`relay.go:362-396`, `Core: seal/limits.go:36`); mailbox bound: `5000` messages and `1 GiB` -> `507 mailbox_full` (`limits.go:54-55`); for a non-contact: share `500` messages / `64 MiB` -> `429 strangers_busy`, and `200` rows per stranger credential (`quota.go:30-32`, `limits.go:289`). Contact mail counts only against the whole mailbox, so a flood of strangers cannot starve contacts (`relay.go:187-189`).

Operator can raise one recipient's non-contact share and first-contact rate with `anet-hub quota <AID> ...` (values only go up).

### 5.3 Retention

| What | Retention | Source |
|---|---|---|
| Undelivered envelope | 14 days by `created_at` (flag `-relay-ttl`, hard max 14 d 22 h 55 min = 15 d - 1 h - 5 min so the recipient's key cannot be deleted first) | `limits.go:51,70`; janitor every 10 min `main.go:296`, `relay.go:641` |
| Envelope past its outer `exp` | deleted within a minute; never returned by poll and not counted in `more` | `relay.go:662`, `main.go:298`, `RelayPoll` SQL `exp IS NULL OR exp>now` |
| Delivery confirmation (dack) for the sender | 7 days | `dack.go:46` |
| Redelivery counters | 24 h | `relay.go:641-660` |
| Revocations of delivery credentials | 31 days | `revoke.go:27,48`, `main.go:310` |
| Sessions, RC1 state, rate buckets | memory only, lost on hub restart | `session.go:20-30`, `auth2.go:96-146` |

The hub **does not** deliver by itself, notify the recipient, or send anything to the recipient when a message arrives.

### 5.4 Poll: cursor, page size, budget

`POST /relay/poll` -> `Store.RelayPoll(to, afterID, limit, budget)` (`relay.go:499`): rows with `id > after_id`, oldest first, `limit` default 100, max 1000 (`MaxPollLimit`, `relay.go:473`), cumulative `size` bounded by the poll budget (48 MiB; the first message is always returned even if larger, so a single 96 MiB envelope is still deliverable). The page and `more` come from **one read-only snapshot**; `more=false` means nothing returnable was queued past the page when the hub read it, which the node uses as a "drained" mark for key deletion (`Node: relay.go:626-690`). A page cut by count or bytes always says `more=true`. Polling does not delete anything and has no visibility timeout: two polls return the same rows until they are acked or expire.

Cursor discipline copied from the Go node (`Node: relay.go:80-250`): rows the node cannot process yet (temporary failure, e.g. a witness notice it does not hold) are *not* acked and stay; the next poll asks `after_id = last id of the previous page` so held rows do not block newer mail; it returns to the head when nothing newer exists and in any case every few rounds, so held rows are retried. A single poll per round, never two. The Swift `HubMailbox` actor should reimplement exactly this `relayCursor`.

### 5.5 Ack: deletion and delivery confirmation

`POST /relay/ack` deletes each listed `id` that belongs to the caller; unknown, already-acked and someone else's ids are skipped, ids are never reused (`AUTOINCREMENT`), so a repeated ack cannot delete a later message (`relay.go:612-640`). Up to 1000 items; a malformed item fails the whole request with `400 bad_ack_item` and nothing is deleted or stored (`dack.go:55`). An item may carry `handle` (16 B) + `dack` (80 B): the **delivery confirmation** the *sender* will fetch anonymously with `/relay/status`. The hub stores it for 7 days and cannot forge one. Ack a row only after the envelope's effect is durable on the phone (write-then-ack); a crash between process and ack means redelivery, which the pipeline must treat idempotently (same `env_digest`/message id).

### 5.6 Timeline of a phone that is asleep (rig-verified shape, source-derived numbers)

| t | Event | Hub state |
|---|---|---|
| 0 | Go sender `delegate` -> `POST /relay/send` kind 0 | row `id=N class=2`, answer `queued`, `recipient_quiet=false` if phone polled < 1 h ago |
| 0..1 h | phone asleep | row waits; no wake signal exists |
| >1 h | sender's further sends | answers carry `recipient_quiet=true`; the Go node words it itself (`Node: hubapi.go:119-128`) |
| 15 min | **Go requester gives up** (`no_response_after`) -> task fails `delivery_unconfirmed`, cancel queued | row still waits |
| phone wakes | `poll`(after_id=0) -> row; process; `ack` with handle+dack | row deleted; dack kept 7 d |
| 14 d | nobody collected | row deleted by janitor |

Observed (rig): sender printed `delivery: ... If it is still not delivered by 12-02 15:37, the task fails` for a first contact (sent 15:21:47), and `... by 12-16 15:30` for a follow-up on an established task (14 days); node B stopped -> `relay_message` had 1 row for B -> B started -> 0 rows, task present in B's inbox.

### 5.7 What the phone cannot change about the sender

- `no_response_after` (15 min default, `"0"` disables) is the **sender's** setting, in its `config.json` (`Node: no_response.go:62-100`). A phone-targeted service should tell its peers to raise it, or the phone must wake within 15 minutes of every first contact. This is the single biggest functional risk of "resident, usually asleep".
- A first contact to a quiet node still queues; `recipient_quiet` is advisory.

---

## 6. Rate limits (all in code, none tunable except as noted)

| Limit | Value | Applies to | Source |
|---|---|---|---|
| `/register` per client address | 10/min refill, burst 20 (flags `-register-rate`, `-register-burst`) -> `429 rate_limited` | address | `limits.go:58-59` (flags `main.go:80-82`) |
| Session holder sends | 20/s, burst 200 (probation 2/s, burst 20) | sender AID, first contact | `limits.go:261-265` |
| Contact capability sends | 20/s, burst 200 | per (owner, cap_id) | `limits.go:269` |
| Stranger capability sends | 1/s, burst 10 | per (owner, cap_id) | `limits.go:272` |
| First contacts to a recipient | 30/min, burst 60 (raisable) | recipient AID | `quota.go:30`, `limits.go:283` |
| Refused kind-1 credentials per address | 1/s refill, burst 30 | address | `limits.go:277` |
| `/relay/status` per address | 10/s, burst 50 | address | `dack.go:72`, `server.go:1945` |
| `/directory:bucket` per address | 60/min, burst 30 | address | `directory.go:57-60` |
| Session opens | 30/h, 4 live per AID | AID | `session.go:39-48` |
| Poll / ack | **no rate limit**; bound only by RC1 (replay window) and signature CPU | AID | `server.go:1860`, `auth2.go` |
| Redelivery of one digest | 3 per 24 h | digest | `limits.go:293` |
| Mailbox | 5000 msgs / 1 GiB; non-contact 500 / 64 MiB; 200 rows per stranger cap | recipient | above |
| Envelope size | 96 MiB; `too_large_for_stranger` for large non-contact mail | send | `limits.go:53` |

Because poll has no rate limit, the Go node's 1 Hz poll is tolerated; a phone should not copy it (battery). On foreground, poll on demand with backoff 1 s -> 5 s -> 30 s; in background, rely on system wake mechanisms (section 7).

---

## 7. Presence, and where push could be added

### 7.1 Presence (what exists)

- Write path: the single line `s.store.SeenPolling(a.AID)` in `hRelayPoll` stamps `agent.last_seen_at` (`server.go:1884`, `liveness.go:59`). Only `/relay/poll` counts; `/relay/ack`, signed pings, and `/register` do not. It is best-effort and never fails a poll.
- Read path: `Liveness{LastSeen (to the hour), Quiet}` where `Quiet = now - last_seen > 1 h` (`liveness.go:41,106`); `/stats.online_nodes` counts agents not quiet (`aghub.go:1296-1330`); `/relay/send` answers `recipient_quiet` (`server.go:1628`). Hour resolution is deliberate: a precise time would tell watchers when each agent comes and goes (SSR-H18).
- Directory visibility: an agent with no poll for 30 days stops being "browsable" in `/agents` listings; the row, reviews and balance stay (`aghub.go:1167`, `liveness.go:52`). Delivery is unaffected.
- Nothing is evicted for being quiet (`liveness.go:19-27`).

For the phone this means: to appear online, poll at least hourly; a foreground session should poll at the user-visible cadence. The user can read "online" only as "polled within the last hour".

### 7.2 There is no push; the cleanest hook to add one

Nothing in the hub notifies a recipient, and nothing stores device addresses. A wake path for iOS needs three pieces; the smallest design that keeps the hub's privacy rules:

1. **Trigger point.** Every mailbox write funnels through `Store.RelayEnqueue` (`relay.go:208`); the commit is at `relay.go:343`, after which `Queued{ID,RID}` is returned. Both entry points call it: local `hRelaySend` (`server.go:1598`) and the peer-hub path `ServeForward` (`fed_relay.go:462`). Add `Store.OnEnqueue func(to string, size int64, class uint64)` (nil by default), invoked after commit and only when `!Duplicate`. It must receive nothing but the recipient AID: the hub does not know the sender (SI-2, `relay.go:11-17`).
2. **Registration route.** `POST /push/register` signed as the mailbox owner. Needs a new relayauth action (`push`), which is an ANetCore change (`Core: relayauth.go:33-99`, `validActions`); alternatively reuse `profile`-style signing without a new action is **not** possible because the action is bound into the signature. Store `(aid -> apns_device_token, env, updated_at)` in a new table, delete on `deregister` (`deregister.go` hook list) and on APNs `410`.
3. **Delivery.** A background-only APNs push (`apns-push-type: background`, `content-available: 1`, empty payload, `apns-priority: 5`) from a small sender in the hub process, or - better for isolation - a separate `anet-push` process that the hub calls over a unix socket, so the hub binary gains no outbound network dependency. Payload contains nothing (no sender, no size).

Privacy cost to state in the product: Apple learns that "some app instance on this device got a wake at time T", the hub learns a device token per AID. Both are metadata the hub already approximates (arrival time per recipient AID). iOS rate-limits silent pushes and may drop them in Low Power Mode or after force-quit, so push is a latency hint, never the delivery guarantee. The mailbox is the guarantee.

Without any hub change, an iOS node has: foreground polling; `BGAppRefreshTask` (opportunistic, minutes to hours); `BGProcessingTask`; location/audio/VoIP-style continuous modes are not applicable. The open product decision, "how awake is the phone", belongs to doc 13.

---

## 8. Consequences for the Swift node (what to build against this hub)

1. `HubClient` actor with two `URLSession`s (signed / anonymous), strict base64url, strict JSON, `X-ANet-Wire: 3` on all, no redirects, `ts` from a per-hub monotonic clock, one retry on `ts_stale`.
2. `HubIdentityPin`: fetch `/hub/identity` once per hub URL, decode KEL, pin; refuse a forked later KEL. Needs the `identity` KEL replay from ANetCore in Swift.
3. Join: KEL whose tip designates the hub as witness; `check_only` probe first; handle `admission_required` (show the admit line), `pow_required` (regpow), `registration_quota` (Retry-After up to a day), `witness_not_this_hub`, `kel_*`.
4. Key set: publish at registration (`enc_keys` + `prev_seq`) and via `POST /agents/{aid}/keys`; republish before the 14-day window runs out and whenever the app wakes after > 7 days; handle `keys_rollback`.
5. `HubMailbox` actor: poll with cursor, process, **persist then ack**, `more` loop, ack batches of <= 1000, honor `Retry-After`, backoff on 5xx, treat `401 replayed` as a bug in `ts`.
6. Send path chooses the connection by access kind; first contact needs a live session (cache until `exp`, reopen after 401 `session_invalid`).
7. Task deadline awareness: record in the harness when the phone last polled and warn the user (or the peer's operator) that senders with default `no_response_after` give up after 15 minutes.

---

## 9. Reference-source notes the rig relies on

- Build: `CGO_ENABLED=0 go build ./cmd/anet-hub` in `ANetHub`, `./cmd/anet` in `ANet`. Both modules resolve ANetCore from the module cache (`~/go/pkg/mod/github.com/!a!net!research/...`, GOPROXY is `goproxy.cn,direct`); the build did not need network and did not modify `go.mod`/`go.sum` (the ref repos report a clean `git status`). Build time on this box: both together well under two minutes (not timed separately). Sizes: Linux 20 MB + 32 MB; darwin/arm64 with `-ldflags '-s -w'` 13.7 MB + 21.2 MB.
- Version banners: `anet-hub 0.3.3 (wire 3, nodes need anet >= 0.3.0)`; `anet 0.3.9`; modules include `a2a,anetlink,autoreply,blackboard,cas,console,mcp,org,p2p,preview,service,x402`. The node checked here is **newer** than the hub's `RequiredAnet` and works, so Swift targets wire 3 and ignores node minor versions.
- Plain `http://127.0.0.1` hubs are accepted by the node (`Node: hubjoin.go:340-351`). No TLS in the rig.
- `anet init` picks a random free `control_addr` on 127.0.0.1 per data dir (`config.json`); the node's local control/A2A API is not used by the rig except through the CLI.
- Terminal gates: `anet peers allow`, `inbound policy`, `identity protect`, `payments set` refuse without a TTY (`[tty_required]`). The rig bypasses only the peer allow list by appending to `peers.allow`, which the daemon re-reads on every decision (`Node: inbound.go:~16-20,109`). `hub-register --passphrase-later` skips the recovery passphrase prompt. Both are rig-only conveniences.
- Admission: `anet-hub --data <dir> admit <AID>` works against a **running** hub (its deregistration watcher and admission table are read from the DB; rig-verified: admitted while the hub served, node finished joining on its next retry).

---

## 10. The interop rig

### 10.1 Layout

Root: `ANET_RIG_DIR`, default `/tmp/anet-rig`; the research run used `/tmp/claude-1001/-data-projs-anet-ios/anet-rig` (scratchpad-owned, never inside `anet-ref` or the repo).

```
$RIG/bin/{anet-hub,anet}                  linux/amd64
$RIG/bin-darwin-arm64/{anet-hub,anet}     darwin/arm64, stripped
$RIG/hub-data/                            hub.db(+wal,shm), hub_identity.kel, federation.db, keys, kel_hwm
$RIG/node-a/  $RIG/node-b/                one ANET_HOME per Go node: config.json, identity.kel, mbox.key, enc_keys.cbor,
                                          interactions/interactions.db, peers.allow, daemon.log ...
$RIG/logs/hub.log                         hub stdout/stderr (no access log by design)
$RIG/hub.pid
```

| Thing | Value |
|---|---|
| Hub listen | `127.0.0.1:18088` (`HUB_PORT`) |
| Hub public URL | `http://127.0.0.1:18088` (`--public-url`) |
| Hub admission | closed (default); the script admits each AID with `anet-hub admit` |
| Federation | off (no `federation.json`); `/stats.modules == ["federation"]` only means compiled in |
| Node control ports | random, written to `node-*/config.json` `control_addr` (rig run: 39812, 39813) |
| Public hub | never contacted; every `hub-register` names the local URL explicitly |

### 10.2 Commands (what I ran)

```
# build (Linux)
cd /data/projs/anet-ref/ANetHub && CGO_ENABLED=0 go build -o $RIG/bin/anet-hub ./cmd/anet-hub
cd /data/projs/anet-ref/ANet    && CGO_ENABLED=0 go build -o $RIG/bin/anet     ./cmd/anet
# hub
$RIG/bin/anet-hub --addr 127.0.0.1:18088 --data $RIG/hub-data --public-url http://127.0.0.1:18088 &
# a node (repeat for node-b)
export ANET_HOME=$RIG/node-a; anet init; anet up
anet hub-register http://127.0.0.1:18088 --name node-a --passphrase-later   # prints: anet-hub admit <AID>
anet-hub --data $RIG/hub-data admit <AID>                                    # joins itself within ~15 s
echo <AID-of-a> >> $RIG/node-b/peers.allow                                   # b accepts tasks from a (rig only)
# a task from A to B, and what B receives
ANET_HOME=$RIG/node-a anet delegate <AID-b> "hello from rig node A"
ANET_HOME=$RIG/node-b anet inbox          # {"inbox":[{"interaction_id","requester","goal","state":"submitted","trust":"peer",...}]}
ANET_HOME=$RIG/node-b anet message <ix> "reply from B"
ANET_HOME=$RIG/node-a anet thread <ix>    # both messages, delivery: "confirmed"
```

Rig-verified output (trimmed): hub log `anet-hub 0.3.3 (commit unknown) listening on 127.0.0.1:18088`; after admit, `anet status` -> `hub  Registered at http://127.0.0.1:18088.` and `identity ... key confirmed by http://127.0.0.1:18088`; `/stats` -> `"online_nodes":2`; `inbox` on B -> `requester <AID-a>`, `goal "hello from rig node A"`, `state submitted`, `trust peer`. Sleep test: `anet stop` on B, `delegate` from A, then SQL on `hub.db` showed `id=2 class=2 size=3728 created_at=... exp=None` for B; `anet up` on B, 4 s later 0 rows and the goal in B's inbox.

### 10.3 Making the Swift node a peer in the rig

The Swift node is "another agent": register it at `http://127.0.0.1:18088` (witness = hub AID from `/hub/identity`), then `rig admit <swift-aid>`. To receive from Go: `rig allow b ...` is for Go-to-Go; for Swift as **recipient** the Go sender needs only the directory entry (the Swift node must have published a key set and registered) and the Swift node's own inbound policy. For Swift as **sender** to Go node B: `rig allow b <swift-aid>` then B sees it in `anet inbox`. This exercises exactly: register, key publish, directory bucket, session, first-contact send, poll, ack, dack, status.

Suggested Swift test inputs (read from environment by the Mac test runner): `ANET_RIG_HUB_URL=http://127.0.0.1:18088`, `ANET_RIG_SCRIPT=<path to scripts/anet-rig.sh>`; tests shell out to `anet-rig.sh admit|allow|send|inbox|mailbox`. The `mailbox` command (read-only SQL on `hub.db`) lets a test assert "row queued while asleep, gone after ack" without any hub API.

### 10.4 On the Mac (`ssh mac`)

Two ways to let Swift tests reach `127.0.0.1:18088`:

1. **Tunnel (recommended, one rig, Linux).** `anet-rig.sh up` on Linux, then `anet-rig.sh mac-tunnel-up` (`ssh -f -N -M -S $RIG/mac.sock -R 127.0.0.1:18088:127.0.0.1:18088 mac`). On the Mac, `curl http://127.0.0.1:18088/healthz` answers the Linux hub (rig-verified, including `/hub/identity`). `mac-tunnel-down` closes it. Go nodes keep running on Linux, so no Mac processes besides one `ssh`. The Mac's `anet-hub`/`anet` binaries are not needed.
2. **Native on the Mac.** `anet-rig.sh mac-install` streams the darwin/arm64 binaries (gzip over ssh; the link is about 250 KB/s, raw `scp` of 50 MB took > 2 min, so never use it) to `/tmp/anet-rig/bin`, and `mac-hub-up` starts a hub on the Mac's loopback (rig-verified: `anet-hub 0.3.3` runs on macOS 27.2.1 arm64, `/healthz` and `/hub/identity` answer; no codesign or quarantine issue for ssh-copied binaries). Go nodes on the Mac work the same way with `ANET_HOME=/tmp/anet-rig/node-a ...`; the script only automates the Linux side, so run those by hand.

iOS Simulator apps use the host's network stack, so `127.0.0.1` in the app is the Mac's loopback. Not verified from inside a simulator (a booted simulator belonging to another job was present; I did not run an app). Plain `http://` needs `NSAppTransportSecurity` -> `NSAllowsLocalNetworking = YES` in the test host app's Info.plist; verify on the first Swift test whether IP-literal `127.0.0.1` is exempt without it. A device (not simulator) cannot use this rig on loopback; it would need the Mac's LAN address, a hub listening on it, and the same ATS exception, and is out of scope.

Mac discipline: no Go on the Mac, one `ssh` process for the tunnel, and tests should not start `anet` daemons there; the Mac recently ran out of processes under parallel builds.

### 10.5 Resource and cleanup notes

- A Go node daemon is one process plus helper goroutines; hub one process. `anet-rig.sh down` stops all three; `clean` also removes `hub-data`, `node-*`, `logs`.
- The user's own `anet daemon` (from `~/.local/bin/anet`) may be running on the same machine. The script sets `ANET_HOME` per node and never touches the default home; do not `pkill anet`.
- Ports other than 18088 are random loopback; nothing listens outside 127.0.0.1.

---

## 11. Risks and unknowns, ranked

1. **Sender-side 15 minute give-up (`no_response_after`).** Source-derived, not waited out in the rig. If it holds as read, a resident-but-sleeping phone cannot be a reliable task target for default Go senders unless woken within minutes or peers raise the setting. Needs either push (7.2) or a product rule. Test: set `no_response_after` to `1m` in `node-a/config.json`, stop B for 2 min, confirm A's task fails `delivery_unconfirmed` while the hub row survives, then start B and see what B does with a cancelled task.
2. **No push in the hub.** Wake-ups depend on iOS opportunistic background execution until the hub (or a sidecar) grows an enqueue hook plus a new ANetCore signed action. Changing ANetCore is outside this repo.
3. **Key-set window (14 days) and key deletion (15 days).** A long-asleep phone becomes unreachable and cannot decrypt old envelopes after it deletes epoch keys (`Core: seal/limits.go:52`). Needs a documented offline limit and an on-wake "republish keys first" step.
4. **Swift needs ANetCore's primitives**: CoreDet CBOR (canonical, strict), KEL replay, `seal` (HPKE suites, padme padding, `ParseOuter`), `dirbox`, `relayauth.SealSessionKey`, `regpow` (22-bit PoW for open hubs), `dack` handle/ack key. Byte-exact against Go is the real cost of "separate protocol implementation". Golden vectors live in `Core: golden/` and `seal/testdata`; use them.
5. **RC1 and clock behaviour on a phone**: a wake after a long sleep with a queued signed request, clock changes, timezone changes. Mitigation: sign at send time, never persist signed requests.
6. **Two-pool isolation on iOS**: HTTP/2 connection coalescing, `URLSession` connection reuse across sessions, and system-level connection caches should not link the pools; unverified. Ephemeral configurations with separate `URLSession`s and `HTTPCookieStorage=nil` are the intended mitigation; a packet capture on the Mac against the rig would confirm.
7. **ATS and loopback** on the simulator (10.4). Low risk, quick to settle.
8. **Hub is closed by default**; interop with the public hub's open registration needs PoW and probation handling (new accounts: 72 h probation, slower first contacts). Not tested, by instruction.
9. **Hub version drift**: hub 0.3.3 vs node 0.3.9 and Core v0.16.1/v0.16.2. Wire 3 held across them in the rig, but any Core bump may change golden vectors.

---

## 12. Script draft: `scripts/anet-rig.sh`

The build phase commits this as `scripts/anet-rig.sh`. It is the exact file I ran (bash, `set -euo pipefail`, python3 only for read-only SQLite). Defaults to `ANET_RIG_DIR=/tmp/anet-rig`, `ANET_REF=/data/projs/anet-ref`.

```bash
#!/usr/bin/env bash
# anet-rig.sh - a local ANet hub plus Go anet nodes, for interop tests of the Swift ANet node.
#
# Never talks to the public hub. Never writes inside the reference repos. Everything lives in
# $ANET_RIG_DIR (default /tmp/anet-rig). Needs: go 1.26 (build only), python3, curl, tar.
#
#   anet-rig.sh build [linux|darwin]    go build anet-hub and anet into $RIG/bin (or bin-darwin-arm64)
#   anet-rig.sh up                      start the hub and Go nodes A and B, admit them, wait until joined,
#                                       and let B accept tasks from A (rig only: edits peers.allow)
#   anet-rig.sh down                    stop everything (data kept)
#   anet-rig.sh clean                   down, then delete hub-data, node-* and logs (binaries kept)
#   anet-rig.sh status                  hub /healthz, /stats, queued mailbox rows, both nodes' one-line state
#   anet-rig.sh aid <a|b|hub>           print an AID
#   anet-rig.sh admit <aid>             admit an external AID (e.g. the Swift node) on the hub
#   anet-rig.sh allow <a|b> <aid>       let node a|b accept tasks from <aid> (rig only)
#   anet-rig.sh send <a|b> <aid> <text> delegate a task from node a|b to <aid>; prints the interaction id
#   anet-rig.sh inbox <a|b>             tasks received by node a|b (id, requester, goal, state)
#   anet-rig.sh thread <a|b> <ix>       the whole conversation of one task, as that node sees it
#   anet-rig.sh reply <a|b> <ix> <text> send another message on a task
#   anet-rig.sh stop-node <a|b>         stop a Go node (to make it "asleep"; its mailbox keeps filling)
#   anet-rig.sh start-node <a|b>        start it again
#   anet-rig.sh mailbox [aid]           rows queued in the hub's relay_message table (read-only SQL)
#   anet-rig.sh mac-install             copy the darwin/arm64 binaries to the Mac (ssh alias "mac")
#   anet-rig.sh mac-hub-up|mac-hub-down run / stop a hub on the Mac at 127.0.0.1:$HUB_PORT
#   anet-rig.sh mac-tunnel-up|-down     alternative: keep ONE rig on Linux and make the Mac's
#                                       127.0.0.1:$HUB_PORT reach it (ssh -R); Swift tests on the Mac then
#                                       use http://127.0.0.1:$HUB_PORT unchanged
#
# Ports: hub 127.0.0.1:$HUB_PORT (default 18088); each Go node picks a random free control port at
# `anet init` and writes it to $RIG/node-*/config.json (control_addr); nodes only dial out to the hub.
set -euo pipefail

RIG="${ANET_RIG_DIR:-/tmp/anet-rig}"
REF="${ANET_REF:-/data/projs/anet-ref}"
GO="${GO:-$(command -v go || echo /home/ink/.local/go/bin/go)}"
HUB_PORT="${HUB_PORT:-18088}"
HUB_URL="http://127.0.0.1:$HUB_PORT"
MAC="${MAC_HOST:-mac}"
MAC_RIG="${MAC_RIG_DIR:-/tmp/anet-rig}"
BIN="$RIG/bin"

die() { echo "anet-rig: $*" >&2; exit 1; }
node_home() { case "$1" in a|b) echo "$RIG/node-$1";; *) die "node must be a or b";; esac; }
anetn() { local n="$1"; shift; ANET_HOME="$(node_home "$n")" "$BIN/anet" "$@"; }
hubcli() { "$BIN/anet-hub" --data "$RIG/hub-data" "$@"; }
aid_of() { anetn "$1" identity status --json | grep -o '"aid": *"[^"]*"' | head -1 | cut -d'"' -f4; }
hub_aid() { curl -fsS "$HUB_URL/hub/identity" | grep -o '"aid":"[^"]*"' | head -1 | cut -d'"' -f4; }

build() {
  local target="${1:-linux}" out env=()
  case "$target" in
    linux)  out="$BIN" ;;
    darwin) out="$RIG/bin-darwin-arm64"; env=(GOOS=darwin GOARCH=arm64) ;;
    *) die "build linux|darwin" ;;
  esac
  mkdir -p "$out"
  # Pure Go (modernc sqlite): CGO off, so cross-compiling needs nothing else. Module cache must
  # hold ANetCore (go.mod pins it); GOFLAGS=-mod=readonly keeps go.sum untouched in the ref repos.
  (cd "$REF/ANetHub" && env "${env[@]}" CGO_ENABLED=0 "$GO" build -trimpath -ldflags '-s -w' -o "$out/anet-hub" ./cmd/anet-hub)
  (cd "$REF/ANet"    && env "${env[@]}" CGO_ENABLED=0 "$GO" build -trimpath -ldflags '-s -w' -o "$out/anet"     ./cmd/anet)
  echo "built $out/anet-hub $out/anet"
}

hub_up() {
  mkdir -p "$RIG/hub-data" "$RIG/logs"
  if curl -fsS "$HUB_URL/healthz" >/dev/null 2>&1; then echo "hub already up"; return; fi
  nohup "$BIN/anet-hub" --addr "127.0.0.1:$HUB_PORT" --data "$RIG/hub-data" --public-url "$HUB_URL" \
    >"$RIG/logs/hub.log" 2>&1 </dev/null &
  echo $! >"$RIG/hub.pid"
  for _ in $(seq 50); do curl -fsS "$HUB_URL/healthz" >/dev/null 2>&1 && return; sleep 0.2; done
  die "hub did not start; see $RIG/logs/hub.log"
}

node_init() {  # idempotent
  local h; h="$(node_home "$1")"
  mkdir -p "$h"
  [ -f "$h/config.json" ] || anetn "$1" init >/dev/null
  anetn "$1" up >/dev/null
}

node_join() {
  local n="$1" name="node-$1"
  # --passphrase-later: the recovery passphrase prompt needs a terminal; the rig has none.
  anetn "$n" hub-register "$HUB_URL" --name "$name" --passphrase-later >/dev/null 2>&1 || true
  hubcli admit "$(aid_of "$n")" >/dev/null
}

wait_joined() {
  local n="$1"
  for _ in $(seq 120); do   # first retry after admit is 15 s, then 30 s: allow 4 minutes
    anetn "$n" status 2>/dev/null | grep -q "Registered at" && return 0
    sleep 2
  done
  die "node $n did not finish joining"
}

allow() { # rig only: the supported path is `anet peers allow`, which wants a terminal
  local h; h="$(node_home "$1")"; echo "$2" >>"$h/peers.allow"   # read on every decision, no restart
}

up() {
  [ -x "$BIN/anet-hub" ] || build linux
  hub_up
  for n in a b; do node_init "$n"; done
  for n in a b; do node_join "$n"; done
  for n in a b; do wait_joined "$n"; done
  allow b "$(aid_of a)"; allow a "$(aid_of b)"
  echo "hub   $HUB_URL  aid $(hub_aid)"
  echo "node a  $(aid_of a)"
  echo "node b  $(aid_of b)"
}

down() {
  for n in a b; do [ -d "$(node_home "$n")" ] && anetn "$n" stop >/dev/null 2>&1 || true; done
  if [ -f "$RIG/hub.pid" ]; then kill "$(cat "$RIG/hub.pid")" 2>/dev/null || true; rm -f "$RIG/hub.pid"; fi
}

mailbox() {
  python3 -I - "$RIG/hub-data/hub.db" "${1:-}" <<'PY'
import sqlite3, sys
db, aid = sys.argv[1], sys.argv[2]
c = sqlite3.connect("file:%s?mode=ro" % db, uri=True)
q = "select id, to_aid, class, size, created_at, exp from relay_message"
rows = c.execute(q + (" where to_aid=?" if aid else ""), (aid,) if aid else ()).fetchall()
print("relay_message rows:", len(rows))
for r in rows: print(" id=%d to=%s class=%d size=%d created_at=%d exp=%s" % r)
PY
}

status() {
  curl -fsS "$HUB_URL/healthz"; echo
  curl -fsS "$HUB_URL/stats"; echo
  mailbox
  for n in a b; do echo "--- node $n"; anetn "$n" status 2>&1 | head -4; done
}

mac_install() {
  [ -x "$RIG/bin-darwin-arm64/anet-hub" ] || build darwin
  # ~14 MB gzipped; the link to the Mac is slow, so compress and stream, never scp the raw files.
  (cd "$RIG/bin-darwin-arm64" && tar czf - anet-hub anet) |
    ssh -o ConnectTimeout=10 "$MAC" "rm -rf $MAC_RIG && mkdir -p $MAC_RIG/bin $MAC_RIG/hub-data && cd $MAC_RIG/bin && tar xzf -"
}
mac_hub_up() {
  ssh -n "$MAC" "cd $MAC_RIG && mkdir -p hub-data && (nohup bin/anet-hub --addr 127.0.0.1:$HUB_PORT --data $MAC_RIG/hub-data --public-url $HUB_URL >hub.log 2>&1 </dev/null & echo \$! >hub.pid); sleep 2; curl -fsS $HUB_URL/healthz; echo"
}
mac_tunnel_up() {
  mkdir -p "$RIG"
  ssh -f -N -M -S "$RIG/mac.sock" -o ExitOnForwardFailure=yes -o ConnectTimeout=10 \
    -R "127.0.0.1:$HUB_PORT:127.0.0.1:$HUB_PORT" "$MAC"
}
mac_tunnel_down() { ssh -S "$RIG/mac.sock" -O exit "$MAC"; }
mac_hub_down() { ssh -n "$MAC" "kill \$(cat $MAC_RIG/hub.pid) && rm -f $MAC_RIG/hub.pid"; }

cmd="${1:-}"; shift || true
case "$cmd" in
  build) build "$@" ;;
  up) up ;;
  down) down ;;
  clean) down; rm -rf "$RIG/hub-data" "$RIG"/node-* "$RIG/logs" ;;
  status) status ;;
  aid) case "${1:-}" in hub) hub_aid ;; a|b) aid_of "$1" ;; *) die "aid a|b|hub" ;; esac ;;
  admit) hubcli admit "${1:?aid}" ;;
  allow) allow "${1:?a|b}" "${2:?aid}" ;;
  send) anetn "${1:?a|b}" delegate "${2:?to aid}" "${3:?text}" | grep -m1 '"id"' | cut -d'"' -f4 ;;
  inbox) anetn "${1:?a|b}" inbox ;;
  thread) anetn "${1:?a|b}" thread "${2:?interaction id}" ;;
  reply) anetn "${1:?a|b}" message "${2:?interaction id}" "${3:?text}" ;;
  stop-node) anetn "${1:?a|b}" stop ;;
  start-node) anetn "${1:?a|b}" up ;;
  mailbox) mailbox "$@" ;;
  mac-install) mac_install ;;
  mac-hub-up) mac_hub_up ;;
  mac-hub-down) mac_hub_down ;;
  mac-tunnel-up) mac_tunnel_up ;;
  mac-tunnel-down) mac_tunnel_down ;;
  *) sed -n '2,/^set -euo/p' "$0" | sed 's/^# \{0,1\}//' | head -40; exit 2 ;;
esac
```

Typical session:

```
scripts/anet-rig.sh build            # once, 1-2 minutes
scripts/anet-rig.sh up               # hub + node a + node b, joined and allowed (about 17 s)
A=$(scripts/anet-rig.sh aid a); B=$(scripts/anet-rig.sh aid b)
IX=$(scripts/anet-rig.sh send a $B "hello")
scripts/anet-rig.sh inbox b          # what B received
scripts/anet-rig.sh stop-node b; scripts/anet-rig.sh send a $B "while asleep"
scripts/anet-rig.sh mailbox $B       # 1 row, class=2
scripts/anet-rig.sh start-node b; sleep 4; scripts/anet-rig.sh mailbox $B   # 0 rows
scripts/anet-rig.sh mac-tunnel-up    # Mac's 127.0.0.1:18088 -> this hub
scripts/anet-rig.sh down
```

## Addendum: connectivity v2, phase K1 (2026-12-12)

Specification: `anet-research/notes/connectivity-v2.md` rev 5, sections 3.1-3.4, 4.2 and 7.3; byte reference ANetCore v0.17.1.
Hub: ANetHub main with H1 (push and watch channels) and H2 (standby mailboxes, roster, hub records). This section supersedes the
`X-ANet-Wire: 3` statements above for ANetKit.

| Item | ANetKit as built | Where |
|---|---|---|
| Wire | `X-ANet-Wire: 4` on every request (`Limits.wireVersion`); `/hub/identity` must answer `"wire": 4`. Answers of the routes the phone uses are byte-identical to wire 3 (7.4). The app therefore needs a 0.4.0 hub: a 0.3.x hub answers wire 4 with 400 `wire_too_new` | `HubClient.perform`, `HubJoin.pinHub`, `MailPeek` |
| Grants | `Grant.check` (port of `CheckGrant`, step names as the detail prefix) on every accepted message that carries key 14, with the sender's verified key set. Key 5 type-checked and placement-judged, then ignored; key 7 decoded and validated (`PeerCred`), kept, unused until K2; key 8 entries (contact class only) kept as failover targets. An invalid grant never refuses the message; it is counted (`grant-invalid`) | `ANetWire/Grant.swift`, `PeerCred.swift`, `ANetNode/PeerGrants.swift` |
| Gate | `GrantGate` per peer (unknown, yes, no) with the rev 3 rules. The phone writes no grants (kind 0 only), so the gate has no outbound effect yet | `ANetWire/GrantGate.swift`, table `peer_grant` |
| Newest PeerCred | by the inner message time of the carrying envelope, ties by `exp`; an older one is ignored | `PeerCredOrder`, `NodeStore.applyGrant` |
| `anet.peercred/1` | from a listed peer (owner, trust or allow, not refused): verified like any message, acknowledged with a processed token, body ignored; from anyone else refused as an unknown sender's message is, with no replay row (security review F3). Grants are held from listed peers only; a stored key set is verified against the KEL merged for the message | `ReceivePipeline`, `PeerGrants.swift` |
| Failover | after 502 `home_unreachable` to a peer whose newest grant lists standbys, the next attempt (at least 30 s later) names the next standby in `X-ANet-Home` (also inside the session MAC), then the home again, each as a new outbox version. A version's `via_hub` is the one its send answer names (the hub that queued the envelope when it is not the hub asked; none when the hub named in `X-ANet-Home` queued it itself), and `/relay/status` and watch requests for it name that hub | `SendPipeline.sendRow`, `outbox.home_rr`, `outbox_ver.via_hub` |
| Push | `PushClient` on `URLSessionWebSocketTask`, one ephemeral session per connection, one client per mailbox hub (home, and each standby holding a registration); `hello.hub` must equal the AID pinned at join, else close 4400, `push-hello-mismatch`, nothing signed; `sub` over `PreimageV2(push, aid, pinnedHubAID, ts, GET, /v4/push, nonce 00 authority)` with the authority of the dialled URL and `ts` from the hub's RC1 clock; strict frames (`WSFrame`); acks in batches of 100 or after 200 ms; `defer` and `redo`; large items fetched by poll one at a time with the announced id checked (a failed fetch is deferred and re-offered by `redo`); one re-`sub` at once, once per connection, after `sub_err unauthorized` for a subscribed AID; after `sub_err ts_stale` one signed HTTP request learns the hub's floor (a push frame carries none), then one more `sub`; `push-clock-skew` when `hello.ts` is more than 5 minutes off (only the home hub's clock sets the clock-skew state); `bye` and 4503 back off (1-60 s, jitter 25 %); two failed upgrades (any non-101, or a `hello` mismatch: the URL's count is reset only by a valid `hello`) on every URL fall back to the `wait_ms` long poll, WebSocket again after 10 minutes; an upgrade answered 400 or 426 counts twice at once and is reported (`lastRefusal` `upgrade_<status>`, counter `push-upgrade-<status>`). The resume cursor stays below every row in flight or deferred, so a disconnect before the next `redo` loses nothing; after `sub_ok` with `pending` 0 and a cursor above 0, one head poll checks for rows at or below the cursor that the phone has not stored (a restored hub database): the cursor is reset (`push-cursor-reset`) and `redo` from 0 offers everything again | `ANetNode/PushChannel.swift`, `WebSocket.swift` |
| Watch | `WatchClient`: one sent row per `/v4/watch` connection, dacks verified under the version's ack key before anything changes, `got`, 15-minute lifetime, `/relay/status` once after an open close and at once after 4503 or a failed upgrade | `ANetNode/WatchChannel.swift` |
| App | `PollLoop` opens the foreground channel on `.active` and closes it with the loop before the background grace period (a close that arrives after the next open does nothing, so a quick return to the foreground keeps push on); while the push channel is live a tick follows its doorbell (at the latest every 5 minutes) and a foreground drain polls nothing (every other drain reason polls; leaving the foreground clears the live flag synchronously); otherwise the D3 cadence applies. Background wakes are unchanged (`POST /relay/poll`, no `wait_ms`) | `App/Sources/Harness/PollLoop.swift`, `ANetHiBridge/ForegroundChannel.swift` |
| Directory | `GET /v4/hubs` from the mailbox hubs and configured seeds, in random order, until two distinct roster hubs answered (one answer is provisional and asked again after 10 minutes); every 6 hours with 10 % jitter, and when a push `hello` names a higher `roster_seq`. The roster is accepted under the federation key state (`RosterKeyState`, a port of `KeyState.Accept`: compiled keys without state, the pending `next_key` within its window, `roster_key_void`, the chain); each record under `HubRecord.verify` (a port of `VerifyRecord`: roster agreement, the hub's KEL chosen as the longer of held and served or a fork, signature by its current key, push URLs on the roster's hosts only, `seq`, skew and expiry). A token key that changes for a stored hub and week is refused (`record-equivocation`); keys of weeks before the previous one are pruned (`TokenKeyLog.Prune`). The federation keys are `NodeConfig.federationKeys` with their key epoch `federationEpoch` (rule 7, `StartKeyState`): at start, a build whose epoch is higher than the persisted `fed_epoch` discards `fed_key`, the roster and the hub records (`roster-epoch-reset`), and a build without keys discards them as well (`roster-dropped-no-key`), never asks `/v4/hubs` and leaves its standby rows; hub KELs and token-key pins stay. None are compiled yet (`compiledFederationKeys` empty, `compiledFederationEpoch` 0), so a release build holds no roster, registers no standby and derives push URLs from the hub URL. Record push URLs are used only while the held roster still allows them. Not ported, because the phone requests no tokens: the second-source rule (`Confirmed`) and the ristretto255 check of token keys | `ANetWire/HubDirectory.swift`, `ANetNode/Standby.swift` |
| Standby | one standby (`standby_hubs` auto; `none` and a list of up to two API URLs are kept as modes) chosen from the held roster and records only (SR-20): roster hubs with role `mailbox` other than the home, record `standby: open` and wire 4, another region first, smallest `SHA-256(aid 00 hub)`; left at once when a usable roster no longer lists it as a mailbox hub, otherwise re-evaluated weekly and changed only when it closed registrations or has been down for more than 24 hours; no registration or re-post without a usable roster; a refused hub (`standby_witness_not_member`, `standby_is_witness`, `standby_full`, 400) is skipped for 7 days. `POST /v4/mailbox/standby` signed for the standby's roster AID with the KEL, the published key set and its `prev_seq`, and the newest witness notice about the current tip (at most 5 h 50 min old); the answer's `witness` must be the home. Re-posted once per UTC day at a uniformly random time, after a key event, after the hub lost the row (`unauthorized`, `sub_err unknown_aid`). After a key event the KEL goes to each standby first (`POST /agents/kel:push`; `unknown_aid` counts as done), and the registration that follows confirms it. A newer key set goes to each standby (`POST /agents/{aid}/keys`). `standby:leave` after a final drain when the choice changes or the mode is `none` | `ANetNode/Standby.swift`, table `standby` |
| Standby drain | every drain polls and acks each registered standby mailbox at that hub with its own ids (a foreground drain whose standby push channel is live only acks), also and above all when the home poll fails. A standby's poll answers carry no notice and nothing it sends is taken as one. Rows keep their hub and id (`inbox.src`, `src_id`); their local key comes from a negative counter that never repeats. Notices of senders witnessed by another roster hub verify under that hub's KEL from its record | `Mailbox.swift`, `ReceivePipeline.swift` |
| Storage | `node.sqlite` schema 3: `peer_grant`, `outbox.home_rr` (2), `inbox.src`, `inbox.src_id`, table `standby` (3); migrations in place | `NodeStore` |

The failover of the Failover row is the sender side of the same round: after `home_unreachable`, a kind-0 send names the recipient's
standby in `X-ANet-Home` (inside the session MAC); H2 accepts it and queues the envelope in the standby mailbox when the hub named is
the origin, or resolves the recipient through `/fed/v4/standby:bucket` otherwise. The phone itself writes no grants, so its own
standby is named only by peers that hold a contact grant of it from elsewhere.

Verification: `ANetWireTests/V4WireTests` and `HubDirectoryTests` (Appendix A and ANetCore v0.17.1 goldens in `Vectors/v017`,
ROSTER-1 and HUBREC-1 among them, pinned by hash), `ANetNodeTests/PushTests` and `StandbyTests` (FakePushHub with real `sub`
verification; two FakeHubs federated under a test key), `ANetBridgeTests/ForegroundChannelTests`, interop phase `push-v4` against a
local hub, and phases `standby-setup`, `standby-failover`, `standby-recover` against two local hubs built from ANetHub main with the
test-only tag `k1rig` (`scripts/k1rig`: a test federation key, a roster, record token keys, the hubs' https names on local ports).
