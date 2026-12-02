# 10. Native Swift ANet node: protocol implementation spec

Status: draft for implementation. Target: ANet wire 3 (ANetCore v0.16.2, ANet 0.3.9, ANetHub 0.3.3).
Audience: whoever writes `Packages/ANetKit` (Swift 6, iOS 26+) and its tests.
Scope: a mobile, client-only node. It never listens on a port, never serves a public address, never
talks to the public hub. Interop is tested only against a hub and a node built from the local
reference sources (section 14.4).

Reading convention. Every protocol claim ends with a citation `ROOT:path:line`:

| ROOT | Directory (read only, never modify or push) |
|---|---|
| `CORE` | `/data/projs/anet-ref/ANetCore` (protocol library, tag v0.16.2) |
| `NODE` | `/data/projs/anet-ref/ANet` (the Go node/daemon, a2a-go v2.6.0 at `NODE:go.mod:7`) |
| `HUB`  | `/data/projs/anet-ref/ANetHub` (the hub) |
| `HI`   | `/data/projs/anet-ios` (this repo) |

`docs/wire-keys.md` is generated from `CORE:wire/registry.json`; where the two disagree with code the
code wins (one known disagreement, section 15 risk R6).

---------------------------------------------------------------------------------------------------

## 1. Findings in one page

1. The wire is not A2A JSON. Nodes exchange sealed CoreDet-CBOR envelopes through a hub that sees
   only the outer layer (`CORE:seal/doc.go:1-116`). A2A JSON appears in three places only: the signed
   AgentCard, the free-form `metadata` JSON blobs inside bodies, and the node's local projection
   (`NODE:internal/a2ashape/a2ashape.go:30-200`, which mirrors a2a-go v2.6.0 field for field).
2. Identity is a KERI-style key event log (KEL v2), not a bare key. AID = CID of the inception event:
   `"b" + base32lower(0x01 0x71 0x12 0x20 || SHA-256(coredet(icp)))`, 59 characters
   (`CORE:identity/aid.go:5-10`, `CORE:anetcid/cid.go:21`). An agent identity (toad 1) is only usable
   at a hub after a second event (`rot`) that designates the hub as witness
   (`CORE:identity/controller.go:257`).
3. Cryptography needed on the wire: Ed25519, X25519, SHA-256, HMAC-SHA-256, HKDF-SHA-256,
   ChaCha20-Poly1305 and RFC 9180 HPKE built from them (suite 1 =
   DHKEM(X25519,HKDF-SHA256)/HKDF-SHA256/ChaCha20-Poly1305, `CORE:seal/suite.go:19-30`). Everything is
   in CryptoKit (HPKE needs iOS 17+). Nothing needs secp256k1 or BLAKE3. Argon2id and XChaCha20 are
   needed only by the optional recovery file (`CORE:docs/wire-keys.md` L20), which we skip.
4. Joining a hub: pin the hub identity, `POST /register` with `check_only`, build the witness
   `rot`, `POST /register` again (with a 22-bit proof of work if the hub asks), publish the signed
   encryption key set. The hub then returns a signed witness notice (`key_state_notice`) that must
   ride in every message the node sends (`NODE:internal/daemon/hubjoin.go:900`,
   `NODE:internal/daemon/hub_client.go:56`).
5. A message is: inner map signed by the sender identity key, optionally wrapped in a second HPKE
   layer, padded to a Padme length, HPKE-sealed to the recipient's per-day epoch key, put in an outer
   map with an access credential (`CORE:seal/envelope.go:501`). Delivery is `POST /relay/send`,
   authenticated by a session MAC (first contact, kind 0) or a capability (kind 1).
6. A task is `anet.delegate/1` (a signed TaskDoc plus three private binding contexts). The provider
   answers with `anet.status/1`, `anet.message/1` and a final `anet.result/1` that carries a signed
   receipt (`CORE:delegation/delegation.go:85`, `CORE:delegation/delegation.go:171`). A phone that
   serves tasks must produce receipts; a phone that only sends tasks must verify them.
7. "Controller" in `CORE:identity` means the key-state machine of one identity, and `CORE:delegation`
   means task delegation. There is no owner-to-device authority object. Letting the owner's desktop
   agent talk to the phone is a plain AID allow/trust list on each side (`NODE:internal/daemon/inbound.go:5-17`,
   `NODE:internal/daemon/inbound.go:109`). Default is closed (deny-by-default).
8. The reference stack ships a second, independent implementation of the sealing layer: 4.6k lines of
   Python that regenerates every golden vector (`CORE:golden/py/gen_v016.py`, CBOR codec at `:134`,
   HPKE at `:446`, sealing at `:1120`). Treat it as the porting oracle, next to the Go sources.
9. No push channel exists. The hub is polled once per second by the desktop daemon
   (`NODE:internal/daemon/relay.go:38`, `:255`). A phone cannot do that in the background; "resident"
   therefore means store-and-forward at the hub (envelopes live up to 14 days,
   `NODE:internal/daemon/seal_send.go:44`) plus a poll when the app runs or iOS grants a background
   slot (section 13).

---------------------------------------------------------------------------------------------------

## 2. Swift module layout

New local package `Packages/ANetKit` (platforms iOS 26, macOS 26 so `swift test` runs on the Mac
build host; no third-party dependency in the production targets).

```
ANetKit
  ANetWire        pure, no I/O, no clock, no randomness except where a function says so
                  CoreDet, Base32/Base64URL, CID, AID, KeyEvent/KEL/Replay, Notice,
                  EncKey/EncKeySet, Envelope (Seal/Open), DAck, Access/Cap, RelayAuth, RegPow,
                  DirBox, Bodies (DelegateReq, ChatMsg, StatusMsg, ResultResp, CardGet/CardResp),
                  TaskDoc, Evidence (Receipt), A2ACard (JCS + JWS)
  ANetNode        actor-based I/O: HubClient (URLSession), NodeStore (SQLite), Poller, Outbox,
                  ReceivePipeline, PeerBook, InboundPolicy, TaskEngine, RecoverySeedVault
  ANetHiBridge    adapter to HiCore: `ANetClient` conformance (HI:Packages/HiKit/Sources/HiCore/Agent/Contracts.swift:88)
  ANetWireTests   golden + differential tests (section 14)
```

Rule inherited from the reference: `ANetWire` gets every input from its caller, including `now` and
random bytes (`CORE:docs/scope.md:1-30`, `CORE:seal/dack.go:25-30`). That is what makes golden vectors
reproducible; the Swift tests inject a `RandomSource` and a fixed clock the same way.

Mapping to `ANetClient` (all `async throws`, `HI:...Contracts.swift:88-95`):
`agents()` lists the PeerBook entries marked trusted; `submit` builds and sends `anet.delegate/1`;
`cancel` sends `anet.message/1` with kind `cancel`; `decide` answers an input-required status or
resolves a held inbound task (section 10); `events` is fed by status/result/message ingestion.

---------------------------------------------------------------------------------------------------

## 3. Encodings

### 3.1 CoreDet-CBOR (RFC 8949 section 4.2 with restrictions)

Source of truth: `CORE:coredet/coredet.go:1-14` (header), `:84` (Marshal), `:124` (UnmarshalStrict).

Encoder rules (implement these and nothing else):

- Major types used: 0 uint, 1 negative int, 2 bstr, 3 tstr (valid UTF-8 only), 4 array, 5 map,
  7 simple (`f4` false, `f5` true, `f6` null). No tags (major 6), no floats on the wire objects of
  this spec (floats occur only in TaskDoc `ThresholdClause`, which this node never builds), no
  indefinite lengths, no `undefined` (`f7`).
- Integers and lengths use the shortest head: values 0-23 in the initial byte, then `18 xx`, `19 xxxx`,
  `1a xxxxxxxx`, `1b xxxxxxxxxxxxxxxx`.
- Map keys: all wire objects use unsigned-integer keys. Sort by the bytewise order of the encoded key;
  for unsigned keys that equals numeric order (`0x00..0x17`, then `18 18..18 ff`, then `19 ....`).
  Duplicate keys are an error.
- A Go `omitempty` field is absent, not zero; a field with no `omitempty` is always written (for
  example KeyEvent keys 2, 7, 8, `CORE:identity/identity.go:106-119`). The per-object presence rules
  are in `CORE:docs/wire-keys.md:43-1330` (tables by object); the Swift codable layer is generated from
  them by hand, one `struct` per table, with an explicit `presence` per key.

Decoder rules (this is where interop breaks, so be strict):

1. Decode into a tree that keeps, for every map value, the raw bytes of the item (`Slice<Data>`).
   Signature preimages copy values "as received" (`CORE:seal/fields.go:156-165`); re-encoding a decoded
   value is not equivalent for unknown extension keys >= 64.
2. Refuse: tags, indefinite lengths, non-shortest heads, unsorted or duplicate map keys, invalid UTF-8,
   trailing bytes, `undefined`, and `null` anywhere a typed value must stand
   (`CORE:coredet/null.go:1-40`, CORE-E4). `null` is legal only in the two signature-preimage slots
   33/34 and where this spec says so.
3. "Strict object" decode (closed key space): any key the object does not define is an error, any key
   in 0-63 that a "keys 0-63 must be understood" object does not define is an error, keys >= 64 are kept
   and ignored (`CORE:docs/wire-keys.md:43-115`, `CORE:seal/fields.go:61`).
4. For every signed object carried as bytes (KEL events, TaskDoc, receipts, key sets, notices, cards)
   verify canonicality: `encode(decode(b)) == b`. This is the CORE-E2 rule, enforced in
   `CORE:identity/identity.go:132-150` (`KeyEvent.UnmarshalCBOR`).

API:

```swift
public indirect enum CBOR: Sendable, Equatable {
    case uint(UInt64), negint(UInt64)   // negint(n) encodes -1-n
    case bytes(Data), text(String), array([CBOR]), map([CBORKey: CBOR]), bool(Bool), null
}
public struct CBORKey: Hashable, Comparable, Sendable { public let n: UInt64 }
public enum CoreDet {
    public static func encode(_ v: CBOR) throws -> Data
    public static func decodeStrict(_ b: Data) throws -> CBORItem        // value + raw slice per map value
    public static func decodeCanonical(_ b: Data) throws -> CBORItem     // decodeStrict + re-encode == b
}
```

Do not take a third-party CBOR library: none of them guarantees these exact refusals.

### 3.2 Base encodings

- AID/CID text: lowercase RFC 4648 base32 without padding, alphabet `abcdefghijklmnopqrstuvwxyz234567`,
  prefixed with multibase `b`. Decode strictly: the last character carries 2 spare bits that must be
  zero, so one AID has exactly one spelling (`CORE:identity/aid.go:12-33`).
- JSON binary values on the hub API: base64url without padding, strict (alphabet only, no CR/LF, spare
  bits zero, exact length) (`NODE:internal/hubapi/hubapi.go` `DecodeB64`, `CORE:relayauth/relayauth.go:177-203`).
- Header values `X-ANet-Sig` (86 chars), `X-ANet-Session` (22), `X-ANet-MAC` (43) use the same strict form.

### 3.3 CID

```
cid(preimage)      = "b" + base32lower( 01 71 12 20 || SHA256(preimage) )     // dag-cbor codec 0x71
cidRaw(data)       = "b" + base32lower( 01 55 12 20 || SHA256(data) )         // raw codec 0x55, attachments
```
(`CORE:anetcid/cid.go:21`, `:36`). Note: `result_cid` of a receipt is `cid(deliverable)` with the dag-cbor codec
even though the transcript is JSON (`CORE:delegation/delegation.go:525-587`); do not "fix" this.

---------------------------------------------------------------------------------------------------

## 4. Identity

### 4.1 Key types

| Key | Type | Use |
|---|---|---|
| identity keys k0, k1, then recovery-derived keys | Ed25519 (RFC 8032) | sign KEL events, relay requests, inner messages, key sets, TaskDocs, receipts, cards |
| epoch keys | X25519 | HPKE recipient keys, one per UTC day (`CORE:seal/limits.go:19-22`) |
| mailbox key | Ed25519 | signs delivery capabilities this node issues (`NODE:internal/daemon/mbox.go:1-30`) |
| one-time session key epk | X25519 | opens the hub's session key (`CORE:relayauth/session.go:87-95`) |
| review key (per task) | Ed25519 | requester signs a review; its public half rides in the TaskDoc |

CryptoKit: `Curve25519.Signing.PrivateKey(rawRepresentation: seed32)` takes the RFC 8032 32-byte seed
(Go `ed25519.NewKeyFromSeed`). Keep seeds, not expanded keys, in storage.

### 4.2 KeyEvent (map, strict, canonical)

`CORE:identity/identity.go:106-119`, table `CORE:docs/wire-keys.md:373-396`.

| Key | Name | Type | icp | rot | dip |
|---|---|---|---|---|---|
| 0 | marker | tstr `"anet.kel/2"` | req | req | req |
| 1 | aid | tstr | absent | req | req |
| 2 | seq | uint | 0 | prev+1 | prev+1 |
| 3 | prev | tstr (event id) | absent | req | req |
| 4 | type | tstr `icp`/`rot`/`dip` | | | |
| 5 | keys | array of one bstr(32), Ed25519 public | k0 | revealed key | revealed key |
| 6 | next | bstr(32) = SHA-256(next public key) | req | req | forbidden |
| 7 | kt | uint = 1 | req | req | req |
| 8 | ts | uint, unix ms, > 0, strictly increasing along the KEL | req | req | req |
| 9 | witnesses | array of one AID | forbidden | exactly 1 for toad 1 | forbidden |
| 11 | toad | uint, 1 for an agent | req (written even if 0) | req, equals prior | forbidden |
| 12 | emergency | bool, only ever `true` | forbidden | optional | forbidden |

SignedEvent = map `{1: event(map), 2: sig bstr(64), 3: event_id tstr}`; a KEL on the wire is an array of
SignedEvents, `coredet`-encoded (`CORE:identity/identity.go:155-163`).

Signature preimage = `coredet(KeyEvent)` exactly as stored (so for the icp it has no keys 1 and 3);
`event_id = cid(preimage)`; `sig = Ed25519(signer, preimage)`; the icp is signed by k0, a rot or dip by
the key it reveals (`CORE:identity/identity.go:293-317`).

Worked example (vector KEL-2B, `CORE:identity/testdata/vec-kel-2b.json`), icp preimage:

```
a8                               map(8)
 00 6a 616e65742e6b656c2f32      0: "anet.kel/2"
 02 00                           2: seq 0
 04 63 696370                    4: "icp"
 05 81 5820 <k0 pub 32 bytes>    5: [k0]
 06 5820 <SHA256(k1 pub)>        6: next digest
 07 01                           7: kt 1
 08 1b 00000199c82f7f20          8: ts
 0b 01                           11: toad 1
AID = event_id = cid(preimage)
```

### 4.3 Replay rules (implement `KEL.replay([SignedEvent]) throws -> [KeyState]`)

From `CORE:identity/identity.go:238-352`, `:364-440` (checkInception, checkRotation, checkDeactivation):

1. Non-empty. Every event has key 0 = `anet.kel/2`.
2. icp: type icp, seq 0, no aid/prev, kt 1, exactly one 32-byte key that is not a small-order point
   (list of 8 y-coordinates and their non-canonical spellings, sign bit ignored,
   `CORE:identity/smallorder.go:11-50`), `ts > 0`, next is 32 bytes, toad present and 0 or 1, no
   witnesses, no emergency.
3. Later events: aid equals the AID, seq = prior+1, prev = prior event id, prior not deactivated,
   type rot or dip, `ts > prior ts`, `SHA-256(revealed key) == previous establishment event's next`
   (pre-rotation: the replaced key never signs), then type-specific checks: rot needs next (32 bytes),
   toad equal to prior, and for toad 1 exactly one witness that is a valid AID and not the identity itself;
   dip carries no next, witnesses, toad or emergency.
4. `event_id == cid(preimage)`; signature is 64 bytes and verifies under `keys[0]` of the same event.
5. KeyState per event: current key, seq, status (active for the tip; rotated for earlier states;
   deactivated for the dip), `SupersededAt` = ts of the next event, `RetiredUrgently` = next is an
   emergency rot or a dip, toad, witness (latest establishment event's) (`:318-352`, `:113-126`).
6. Message-time checks (`VerifyObject`, `:482`): declared `key_state_seq` must exist, the state must not be
   the dip, the signature must verify under that state's key, a retired state is accepted only if the object's
   time is before `SupersededAt`. `RetiredUsableAt`/`SenderKeyUsable`: grace is 1 hour for a planned
   rotation, zero after an emergency rot or dip (`CORE:identity/identity.go` constants at `:62` and `:66`).
7. Limits: 256 events and 64 KiB per carried KEL (`CORE:seal/limits.go:65-66`).
8. Merging a peer's KEL: new events must extend the stored KEL (prefix compare by event preimage), else
   it is a fork and the message is refused (`CORE:identity/extend.go:40`); new events may not be dated more
   than 5 minutes ahead of the local clock (`CheckNewEvents`, `CORE:identity/extend.go:89`).

### 4.4 Creating the phone identity

```
RS  = 32 random bytes                       // recovery seed, Keychain only
k0  = Ed25519 seed (random)                 // signs the icp
k1  = Ed25519 seed (random)                 // "hot" key, committed by the icp, revealed by rot 1
icp = {0:"anet.kel/2", 2:0, 4:"icp", 5:[pub(k0)], 6:SHA256(pub(k1)), 7:1, 8:now, 11:1}
AID = cid(coredet(icp))
```

The icp is not yet bound to any hub. The first `rot` (the "witness designation",
`CORE:identity/controller.go:257`, event built at `:507`):

```
next2 = SHA256(pub(RecoverySeed(RS, AID, 2)))
rot1  = {0:"anet.kel/2", 1:AID, 2:1, 3:AID /*icp event id == AID*/, 4:"rot", 5:[pub(k1)],
         6:next2, 7:1, 8:ts, 9:[hubAID], 11:1}          // signed by k1
```

`RecoverySeed(RS, aid, seq)` = Ed25519 seed `HKDF-SHA256(ikm = RS, salt = "anet-kel-next/v1",
info = UTF8(aid) || 0x00 || u64be(seq), L = 32)` (`CORE:identity/recovery.go:211-232`; label L19,
`CORE:docs/wire-keys.md` row L19). A rot at seq n commits `SHA256(pub(RecoverySeed(RS, aid, n+1)))`
(`CORE:identity/recovery.go:200-208`). This gives a restorable identity from RS alone and no secret other than
RS has to survive for rotation. The phone never needs the recovery FILE (Argon2id, XChaCha20); RS can be
exported later as a phrase.

`ts` of the rot must be within 5 minutes of the hub's clock (the witness refuses an event dated before
`now-5min` or after `now+5min`, `CORE:identity/extend.go:77-89`); the hub answers `kel_ts_out_of_window`
otherwise, in which case the event is rebuilt with a new `ts` (never reuse a stale one, `NODE:internal/daemon/hubjoin.go:925-932`).

Test identity: `CORE:identity/signer.go:52-93` derives the frozen conformance identities from
`SHA-256("anet-suite-identity-v1/cur")` and `/nxt` (hub toad 0, agent toad 1, icp ts 1760000000000). The
Swift port must reproduce both AIDs (vector `VEC_SUITE_IDENTITY_1`, section 14.1).

### 4.5 Storage on iOS

Seeds (k0, k1, current key seed, RS, mailbox seed, epoch private keys, holder seeds of issued
capabilities) live in the Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, because a
background wake with the phone locked must still open envelopes. Ed25519 cannot live in the Secure
Enclave (P-256 only); do not try. KEL, notices and peer records go in the node SQLite file with
`NSFileProtectionCompleteUntilFirstUserAuthentication`. Nothing is written to iCloud (local-only
memory decision).

---------------------------------------------------------------------------------------------------

## 5. Joining a hub

All requests carry `X-ANet-Wire: 3`; a hub answers `426 wire_too_old` otherwise
(`NODE:internal/hubapi/hubapi.go:85-97`). Errors are `{"reason": code, "error": sentence, ...}`; branch on the
code only (`NODE:internal/hubapi/relay3.go:ParseErrorBody`, `reasonCode` regex `^[a-z][a-z0-9_]{0,29}$`).

### 5.1 Sequence

```
1  GET  /hub/identity                       anon   -> {aid, kel(b64url), wire:3, dir_max_bits}
      pin hub AID + KEL (TOFU); the KEL must replay and its AID equal `aid`
      (NODE:internal/daemon/hub_client.go:896-936, hubapi.go:500)
2  POST /register  {aid, kel: icp-only, check_only:true}      signed action "register"
      -> {status:"admitted"|"open"} | 403 admission_required | 4xx pow_required{challenge}
      (NODE:internal/daemon/hubjoin_daemon.go:435-439, hubjoin.go:900-960)
3  build rot1 (section 4.4) naming hubAID as witness
4  POST /register  {aid, name?, caps?, kel:[icp,rot1], enc_keys, prev_seq, a2a_card?, pow?}   signed "register"
      -> {aid, status:"registered", keys_status, card_status, key_state_notice | key_state_notice_error, ...}
      (NODE:internal/hubapi/hubapi.go:379-410 request, :439 response; hub_client.go:56-140)
5  adopt rot1: tip = seq 1; store the key_state_notice (verify first, section 5.5)
6  (if keys_status != ok/unchanged) POST /agents/{aid}/keys  {keys, prev_seq} signed "keys"
7  start polling (section 11.4)
```

Retries: `admission_required` means the operator has not admitted the AID (`anet-hub admit <AID>`,
`HUB:README.md:62-75`): back off and retry; `pow_required`, `ts_stale`, `kel_ts_out_of_window`,
`replayed` are transient classes (`NODE:internal/daemon/hubjoin.go:560-600`).

### 5.2 Register body (JSON, strict on the hub side)

| Member | Type | Notes |
|---|---|---|
| `aid` | string | required |
| `kel` | b64url | required: `coredet(array of SignedEvent)`; the hub derives the AID and refuses a mismatch |
| `name`, `caps`, `summary`, `readme` | optional | profile; keep minimal |
| `enc_keys` | b64url | `SignedEncKeySet` bytes (section 7) |
| `prev_seq` | uint | required with enc_keys; seq of the last set this node signed before this one (0 first time) |
| `a2a_card` | object | the signed card (section 9.7); optional; JSON `null` withdraws |
| `pow` | `{seed, nonce}` | b64url, answers a `pow_required` challenge |
| `check_only` | bool | ask only; nothing written |

Source: `HUB`-facing table `CORE:docs/wire-keys.md:1560-1600` and `NODE:internal/hubapi/hubapi.go:379-410`. The
hub decodes strictly: an unknown member is `400 bad_request`.

### 5.3 Registration proof of work

Needed only when the hub's mode is a sign-up window or open registration; an admitted AID registers
without it (`HUB:README.md:140-152`, table at `:144-146`).

```
hash = SHA-256( "anet-regpow/v1" 00 hubAID 00 aid 00 seed(32) nonce(1..32) )
accept iff leading zero bits of hash >= 22
seed  = from the hub's pow_required challenge {seed b64url 32B, bits, not_after}
nonce = 8 bytes u64be counter works (reference Solve: c = 0,1,2,...)
```
(`CORE:regpow/regpow.go:1-14`, `:33-40`, `:75-100`, `:131-198`; vector REGPOW-1 gives nonce
`000000000015599d` as the first 22-bit solution for its inputs.) AIDs containing U+0000 are refused
(`:50`). A challenge asking more than 22 bits is refused rather than solved (`:132`). Cost: about
2^22 SHA-256 calls of a 175-byte message (3 blocks): single-digit seconds on one A-series core, so run it
on 2-4 detached workers with `Task` cancellation, only in the foreground, never in a BG task. Seed hour
rotation: the hub accepts the seeds of the current and previous hour (`CORE:regpow/regpow.go:9-12`).

### 5.4 Relay request authentication (relayauth v2)

Every hub request marked "signed" carries four headers (`CORE:relayauth/relayauth.go:111-120`):

```
X-ANet-AID: <aid>   X-ANet-TS: <ms, decimal>   X-ANet-Seq: <key_state_seq, decimal>
X-ANet-Sig: base64url-nopad( Ed25519(current key, preimage) )          // 86 chars
preimage = "anet-relay/v2/" action "/" aid "/" hubAID "/" decimal(ts) "/"
           base64url-nopad( SHA-256( METHOD 00 pathAndQuery 00 body ) )          // 43 chars
```

(`CORE:relayauth/relayauth.go:150-160`.) `pathAndQuery` is the origin-form target exactly as sent
(escaped path, `?`, raw query); scheme and host are excluded. `body` is the exact bytes sent, so build
the JSON body once as `Data`, hash it, and send the same `Data`; never re-serialize. `action` values this
node uses: `register`, `keys`, `session`, `poll`, `ack` (full table `CORE:docs/wire-keys.md:1396-1420`, constants
`CORE:relayauth/relayauth.go:33-88`). `/` and `%` in a field are escaped `%2F`/`%25`, which valid AIDs and
actions never need. The window is +/- 5 minutes (`:107`).

Timestamps must be strictly increasing per target hub (rule RC1): `ts = max(now, last+1)`; on
`401 ts_stale` with `{floor}` raise the counter to `floor` (only if `floor <= now + 4min`) and retry once
(`CORE:relayauth/monoclock.go:31-73`, `NODE:internal/daemon/hub_sign.go:94-110`). Persist `last` per hub across
launches (the Go node keeps it in memory; a phone restarts constantly and may be backgrounded for hours,
so it is cheap insurance).

### 5.5 Witness notice (key confirmation)

The hub signs, per registered agent, a statement of the KEL tip it holds
(`CORE:identity/notice.go:27-60`):

```
NoticeBody = {0:"anet.ksn/1", 1:aid, 2:tipSeq, 3:tipEventId, 4:observed_at, 5:hubAID}
NoticeWire = {1: coredet(NoticeBody) as bstr, 2: {1:hubAID, 2:hubKeyStateSeq, 3:-8 /*EdDSA*/, 4:sig64}}
sig = Ed25519(hub key at hubKeyStateSeq, the bytes of NoticeWire.1)
```
(aobj envelope `CORE:aobj/aobj.go:20-41`, alg value -8 is CBOR negint 7.) Verify with the 6 steps of
`CORE:identity/notice.go:151-225`: decodes canonically; subject KEL tip is toad 1 with a witness; aid/seq/head
match the tip; witness == body.witness == envelope signer; the hub KEL (pinned in step 1 of 5.1) covers
`hubKeyStateSeq` and the signature verifies at `observed_at`; `observed_at` is at most 6 hours before and
5 minutes after the arrival time (`NoticeMaxAge`, `:31`).

The node attaches its latest notice to every non-preview message (inner key 11) and refuses to send
while no notice confirms its tip (`NODE:internal/daemon/seal_send.go:83-130`). The hub returns a fresh
notice with every `/register` and `/relay/poll` answer (`NODE:internal/hubapi/hubapi.go:139-170`), so poll
before the first send of a session and at least every few hours.

---------------------------------------------------------------------------------------------------

## 6. Encryption keys: what a node publishes so others can seal to it

### 6.1 Objects

```
EncKey        = {1:kid bstr16, 2:suite uint(1), 3:pub bstr32, 4:not_before ms, 5:not_after ms}
Mbox          = {1:epoch uint >=1, 2:pub bstr32 (Ed25519, not small order)}
EncKeySet     = {0:"anet.enckeys/2", 1:aid, 2:seq, 3:[EncKey ... 1..32, ascending not_before],
                 4:issued_at ms, 5:Mbox}
SignedEncKeySet = {1: coredet(EncKeySet) as bstr, 2: key_state_seq uint, 3: sig bstr64}
kid           = SHA-256("anet-enc-kid/v1" || u8(suite) || pub)[0:16]          // no 0x00
sig           = Ed25519(identity current key, coredet(EncKeySet))
```
(`CORE:seal/enckeys.go:19-106`, `:243-300`, `CORE:seal/suite.go:56-70`; wire tables `CORE:docs/wire-keys.md:484-545`.)

Rules checked by `VerifyEncKeySet` (`CORE:seal/enckeys.go:327-380`) and on publish: expectAID equals `set.aid`;
the KEL replays to that AID; the signature is by the KEL tip key (no grace: a set is a present-tense
statement); type tag; 1..32 keys; each `kid == KID(suite,pub)`; `0 < not_after - not_before <= 2 days`;
ascending `not_before`; mailbox key present with epoch >= 1 and a non-small-order public key; at least
one key valid at `now + 5min`. `seq = max(now_ms, last_seq + 1)` (`:112`).

### 6.2 Epoch ring (what the phone must keep)

One X25519 key per UTC day, `[day*86_400_000, (day+1)*86_400_000)`. Publish the current epoch key and the
14 after it (`PublishAheadMS = 14 days`, `CORE:seal/limits.go:28`; the Go node does the same,
`NODE:internal/daemon/enckeys.go:89`). Keep every private half until `not_after + 15 days` (the longest
an envelope sealed to it can still arrive: message lifetime 15 days, `CORE:seal/limits.go:52`). Republish
(`POST /agents/{aid}/keys`, `{keys, prev_seq}`, action `keys`) when the set changes or the signing key
state changes (a planned rotation re-signs the same set), and restate it on every `/register`
(`NODE:internal/hubapi/hubapi.go:345-376`). `409 keys_rollback {stored_seq}` means the hub holds a newer set:
re-sign with `seq > stored_seq` (`NODE:internal/daemon/hub_client.go:81-96`).

### 6.3 Mailbox key

Ed25519 seed, epoch starts at 1 and rises only when the key is replaced; it signs capabilities and is
published as key 5. Persist as `{0:"anet.mbox/1", 1:epoch, 2:seed}` (`NODE:internal/daemon/mbox.go:107`).
It is required in the set even if the phone never issues a capability (MVP).

---------------------------------------------------------------------------------------------------

## 7. Sealing and opening an envelope (byte level)

### 7.1 Layers

```
inner  (map, signed)   --coredet-->  innerBytes
[layer 2, only if the peer announced an interaction key rk: HPKE to rk, label "anet-ix/v2"]   (MVP: never)
Wrap   = {1:ikid, 2:enc2, 3:body, 21:pad}  where body = innerBytes (or layer-2 ciphertext), pad = zeros so
         len(coredet(Wrap)) is a Padme length
ct     = HPKE-seal(recipient epoch key, info = HPKEInfo, aad = "", pt = coredet(Wrap))
outer  = {1:2, 2:to, 3:suite, 4:kid, 5:enc, 6:ct, 7:access [, 8:exp]}
```
(`CORE:seal/doc.go:60-80`, `CORE:seal/envelope.go:20-80`, wire tables `CORE:docs/wire-keys.md:43-115`.)

HPKE parameters (RFC 9180, mode 0 base): KEM 0x0020 DHKEM(X25519, HKDF-SHA256), KDF 0x0001, AEAD 0x0003
ChaCha20-Poly1305 (`CORE:seal/suite.go:19-30`). `enc` is 32 bytes. AEAD nonce and key come from the HPKE key
schedule (sequence number 0 for the single `seal` call); the application passes no nonce. AAD is empty.

```
HPKEInfo(to, suite, kid) = coredet({1:"anet-seal/v2", 2:to, 3:suite, 4:kid})       // layer 1
IXInfo(to, suite2, ikid) = coredet({1:"anet-ix/v2",  2:to, 3:suite2, 4:ikid})      // layer 2
ack_key = HPKE.Export(context, exporter_context = "anet-dack/v1", L = 32)          // layer-1 context
```
(`CORE:seal/envelope.go:222-238`, `:24-31`, `CORE:seal/ixkey.go:226`.)

### 7.2 Inner map (SealedInner) keys

`CORE:seal/envelope.go:80-100`, `:179-210`, `CORE:docs/wire-keys.md:117-153`.

| Key | Name | Type / rule |
|---|---|---|
| 1 | from | tstr AID, no U+0000 |
| 2 | key_state_seq | uint, the seq the signature uses |
| 3 | to | tstr, must equal outer `to` |
| 4 | type | tstr: `anet.delegate/1`, `anet.message/1`, `anet.status/1`, `anet.result/1`, `anet.card.get/1`, `anet.card/1` |
| 5 | ix | tstr interaction id, no U+0000 |
| 6 | mid | bstr(16) random; `(from, mid)` is the replay key |
| 7 | ts | uint ms |
| 8 | exp | uint ms, `exp - ts <= 15 days`; the Go node sends `ts + 14 days` (`NODE:internal/daemon/seal_send.go:44`) |
| 9 | body | bstr, the type's CBOR body (section 9) |
| 10 | kel | bstr `coredet(KEL)` of the sender; required in every non-preview message |
| 11 | notice | array of exactly one bstr(NoticeWire), <= 1024 bytes; present exactly when key 10 is |
| 12 | keys | bstr SignedEncKeySet of the sender; required with key 10 |
| 14 | grant | map, optional (section 10.4) |
| 15 | rk | `{1:1, 2:pub32}` interaction public key, optional (MVP: omit) |
| 20 | sig | bstr(64) |
| >=64 | extensions | kept, covered by the signature, ignored |

Keys 0, 13, 16-19, 21-63 are errors; 30-34 are preimage-only and forbidden in a transmitted inner.

### 7.3 Signature preimage v2

```
M = coredet( { every inner key except 20, values byte-for-byte as sent,
               9  : bstr( SHA-256(body) ),                 // replaces the body
               0  : "anet-relay-sig/v2",
               30 : outer.enc,   31 : outer.kid,   32 : outer.suite,
               33 : ikid or CBOR null,   34 : enc2 or CBOR null } )
sig = Ed25519(sender identity key at key_state_seq, M)
```
(`CORE:seal/fields.go:138-215`.) The signature covers layer-1 `enc`, so signing happens after the HPKE
sender context exists (`CORE:seal/envelope.go:560-575`). Consequence for CryptoKit: you must construct
`HPKE.Sender`, read `encapsulatedKey`, then sign, then `seal`.

### 7.4 Padme

```
padme(n): if n < 2 return n; e = floor(log2 n); s = floor(log2 e) + 1; mask = (1 << (e - s)) - 1;
          return (n + mask) & ~mask
```
(`CORE:seal/fields.go:211-230`.) The pad byte string length is chosen so `len(coredet(Wrap)) == padme(len without pad
+ empty-pad head)`; the CBOR head grows at 24, 256, 65536, 2^32 and some pad sizes are unreachable, in which
case the next Padme length is used (`CORE:seal/fields.go:232-295`, `applyPad`). Implement `applyPad` verbatim
and test it against the vector `pad_len` values.

### 7.5 Access and env_digest

```
Access kind 0 (first contact):  {1:0}                          // CBOR a1 01 00
Access kind 1 (capability):     {1:1, 2:{1:CapBodyBytes, 2:capSig64}, 3:proof64}
env_digest = SHA-256( "anet-env/v2" 00 || coredet(outer map without key 7) )   // fields as received
proof      = Ed25519(holder key, "anet-access/v2" 00 || cap_id(16) || env_digest(32))
```
(`CORE:seal/envelope.go:134-150`, `:383-410`, `CORE:seal/access.go:46`, `:271-295`; table `CORE:docs/wire-keys.md:62-90`.)
The credential sits outside the HPKE info, the inner signature and env_digest, so a sender resets it on every
attempt without resealing (`CORE:seal/envelope.go:414`, `SetAccess`).

### 7.6 Seal algorithm (what `Seal.seal` must do)

Given inner fields (all but `sig`), a recipient `EncKey` selected by `SelectKey(set, now)` (a key valid at now,
`CORE:seal/enckeys.go:382`):

1. `info = HPKEInfo(inner.to, suite, kid)`.
2. `(enc, sender) = HPKE.NewSender(recipientPub, KDF, AEAD, info)`; `ack_key = sender.export("anet-dack/v1", 32)`.
3. Build the field map (section 7.2), then `M` (7.3) with `ikid = enc2 = nil`.
4. `sig = sign(M)`; require the signer's returned key_state_seq equals `inner.key_state_seq`
   (`CORE:seal/envelope.go:576-583`).
5. `innerBytes = coredet(fields + {20: sig})`; Wrap = `{3: innerBytes}` padded (7.4); `pt = coredet(Wrap)`.
6. `ct = sender.seal(aad: empty, pt)`; outer = `{1:2, 2:to, 3:1, 4:kid, 5:enc, 6:ct}`; result `coredet(outer)`.
7. Later, per attempt: `SetAccess(outer, access)` writes key 7 and leaves every other byte alone.

Return `(envelope, ackKey)`; keep `ackKey` (it verifies the delivery token, 8.4).

### 7.7 Open algorithm (receive steps 1-4, then checks)

`Open` is `CORE:seal/envelope.go:820-922`. Steps:

1. Parse outer strictly (`ParseOuter`, `:314`): v == 2; keys 1-8 only below 64; kid 16 bytes; enc 32; access
   well-formed; `exp` optional.
2. `to == self`; look up `kid` in the epoch ring; suite must be 1.
3. HPKE open with `info = HPKEInfo(to, suite, kid)`, aad empty. On success derive `ack_key` immediately
   (every later failure can still be answered with a refusal token).
4. Decode Wrap (`:956`): keys 1/2 both or neither, ikid 16 bytes, enc2 32, key 3 bstr, key 21 present and all
   zero. If a second layer is present and we hold no matching interaction key: drop as
   `sealed-to-closed-interaction` (MVP: we never announce one, so this never happens for honest peers).
5. Decode inner strictly (`:1001`): allowed key set above, types, no U+0000 in from/to/ix, notices <= 1024 bytes
   each, key 11 exactly with key 10, `rk` well-formed.
6. `inner.to == outer.to`; `outer.exp` (if present) equals `inner.exp`.
7. Parse the carried KEL (<= 256 events, <= 64 KiB), build preimage `M` with the outer `enc/kid/suite` and
   ikid/enc2.

Then, in the daemon's order (`NODE:internal/daemon/receive.go:5-30`):

4a. Which keys each type must carry (`kindKeysOK`, `NODE:internal/daemon/receive.go:811-823`): every ordinary type
    needs keys 10, 11, 12 and no outer key 8; `anet.card.get/1` and `anet.card/1` need 10/11/12 plus outer
    key 8 and exactly one layer; a preview frame (stream_preview) has none of 10/11/12/14 and needs two layers
    (MVP refuses previews).
5.  `CheckTime(inner, now)`: `now <= exp`, `ts <= now + 5min`, `0 <= exp - ts <= 15 days` (`:1115`).
6.  Merge the sender KEL with the stored one (`resolveSenderKEL`, `receive.go:840-882`): trust on first use;
    extension is accepted (new events <= now+5min); a shorter prefix keeps the stored one; a fork is refused.
6.5 `CheckNotice`: the carried notice confirms the carried KEL's tip (verify as 5.5, with `arrival` = the hub's
    `accepted_at` from the poll row; `NODE:internal/daemon/relay.go:586`) (`CORE:seal/envelope.go:1148`).
7.  `VerifyInnerSig(inner, M, mergedKEL, arrival)`: KEL replays to `inner.from`; `key_state_seq` exists; signature
    verifies at `msgTime = inner.ts`; state active, or retired but usable at arrival (`:1218-1262`).
8.  `VerifyInnerKeys` (advisory): the carried key set verifies against the merged KEL (section 6.1); apply
    the high-water rule: keep the set with the larger `seq` (`CORE:seal/highwater.go:60`). A failure does not
    drop the message.
8.5 Replay: reject `(from, mid)` seen before (store until `exp`).
9.  Authorization by type (section 10).
10. Business write (persist task/message) and the replay row in one transaction.
11. Delivery token (8.4) and ack (11.4).

Result classes: accepted (A), permanent refusal (P: ack and answer a refused token), temporary failure (T: do
not ack, the hub redelivers) (`NODE:internal/daemon/receive.go:24-34`).

---------------------------------------------------------------------------------------------------

## 8. Hub send path, sessions and delivery tokens

### 8.1 First-contact session (kind 0)

```
esk, epk = X25519 one-time pair                              // new per session
POST /relay/session   body {"epk": b64url(epk)}   signed action "session"
  -> {sid b64url(16), exp ms, enc b64url(32), ct b64url(48)}
k_sess = HPKE.Open(esk, enc, ct, info = "anet-sess-key/v1" 00 hubAID 00 sid, aad empty)      // 32 bytes
```
(`NODE:internal/hubapi/relay3.go:58-90`, `CORE:relayauth/session.go:97-119`, `:157-190`, sizes `:30-43`.) Same HPKE suite 1,
here with a raw `info` string, not a CBOR map. A response that does not open under this `esk`, hub AID and `sid` is
`ErrSessionKey`: open a new session. Cap the hub-chosen `exp` at 2 hours from now and stop using the session 5
minutes before it ends (`NODE:internal/daemon/session_client.go:38-45`). One current session per hub, in memory only.

### 8.2 Send

```
POST /relay/send
  Content-Type: application/vnd.anet.envelope+cbor
  X-ANet-Wire: 3
  X-ANet-Access: base64url( coredet(access) )              // byte-equal to outer key 7, <= 1 KiB
  X-ANet-Home: <hub AID hint>                              // optional, valid AID or omit
  kind 0 only: X-ANet-Session: b64url(sid)  X-ANet-TS: <ms>  X-ANet-MAC: b64url(mac)
body = envelope bytes
mac  = HMAC-SHA256(k_sess, "anet-sess-mac/v1" 00 sid(16) 00 decimal(ts) 00 METHOD 00 pathAndQuery 00 home 00 SHA256(body)(32 raw))
```
(`NODE:internal/daemon/relay_send.go:137-165`, `CORE:relayauth/session.go:194-235`.) `home` is the empty string when the
header is absent but its separator stays. A send names no sender: no `X-ANet-AID`, `Seq` or `Sig`. Response
`{"status":"queued"|"duplicate","rid":b64url16,"via_hub"?,"recipient_quiet":bool}`
(`CORE:docs/wire-keys.md:1470-1480`). `401 session_invalid` -> open a new session, retry once
(`NODE:internal/daemon/relay_send.go:108-123`). Rates: kind-0 sender bucket 20/s burst 200 (2/s burst 20 during
probation), recipient first-contact bucket 30/min burst 60 (`HUB:internal/aghub/limits.go:261`,
`HUB:internal/aghub/quota.go:30-62`). Kind 0 is enough for the MVP between two paired devices; capabilities (10.4)
lift the first-contact bucket and are phase 2.

### 8.3 Finding the recipient's keys (directory bucket)

A node never asks the hub "keys of AID X". It asks for a hash-prefix bucket and opens the one box it can:

```
h      = SHA-256("anet-dir-hash/v1" 00 UTF8(aid))                                  // 32 bytes
K      = HKDF-SHA256(ikm = UTF8(aid), salt = empty, info = "anet-dir-box/v1", L = 32)
box    = nonce(12) || ChaCha20-Poly1305(K, nonce, aad = h, pt = coredet(DirEntry)) // = CryptoKit ChaChaPoly combined
POST /directory:bucket {"prefix": b64url(first ceil(bits/8) bytes of h, bits past `bits` zeroed), "bits": n, "cursor"?}
  n = min(hub dir_max_bits, 10) less the node's cut          (anonymous; X-ANet-Wire still sent)
  -> {max_bits, entries:[{h,box}], next?, partial?}
open every entry whose h == our h; DirEntry = {1:aid, 2:home hub AID, 3:kel, 4:keys, 5?:card, 6?:notice}
```
(`CORE:dirbox/dirbox.go:1-62`, `:174-215`, `:247-295`, `NODE:internal/hubapi/dirquery.go:32-163`, vector DIR-1.)
Verify the entry as the Go node does: KEL replays to the AID, the key set verifies against it (6.1), the notice (if any)
verifies (5.5). `partial: true` means "not found" is not yet "unknown AID" (`:128`). For the phone,
pairing already exchanges the desktop AID, so one bucket query per peer per day suffices; cache the verified key set
and re-fetch when it has no usable key.

### 8.4 Delivery token (dack) and ack

After deciding an envelope for good, answer with an 80-byte token and ack the mailbox row:

```
tok(o)   = HMAC-SHA256(ack_key, "anet-dack-tok/v1" || u8(o))[0:16]        o: 1 processed, 2 refused
note_key = HMAC-SHA256(ack_key, "anet-dack-note/v1")                        // 32 bytes
note_pt  = 36 bytes: 0x01 | retry_after u32be (<= 86400) | L u8 (<=30) | reason (L bytes) | zero pad to 30
note     = nonce(12) || ChaCha20-Poly1305(note_key, nonce, note_pt, aad = tok(o))      // 64 bytes
dack     = tok(o) || note                                                              // 80 bytes
handle   = HMAC-SHA256(ack_key, "anet-dack-handle/v1")[0:16]
POST /relay/ack {"items":[{"id": rowId, "handle": b64url(handle), "dack": b64url(dack)}]}   signed "ack", <= 1000 items
```
(`CORE:seal/dack.go:14-30`, `:42-70`, `:146-215`, `NODE:internal/hubapi/hubapi.go:176-199`.) A processed token carries the empty
note. The sender side: `POST /relay/status {items:[{rid,handle,via_hub?}]}` (anonymous, <= 64 items) and verify the
returned `dack` against the stored `ack_key` (`VerifyDAck`, `CORE:seal/dack.go:270`). A one-shot envelope (outer key 8) is never
answered with a token. MVP may skip /relay/status and treat `queued` as "handed over".

### 8.5 Poll

```
POST /relay/poll  {"limit":100, "after_id": <cursor>}   signed "poll"
  -> {messages:[{id, envelope b64url, accepted_at ms}], more:bool, key_state_notice?, key_state_notice_error?}
```
(`NODE:internal/hubapi/hubapi.go:139-170`, `NODE:internal/daemon/relay.go:566-602`.) Process rows in order; ack the
rows decided for good (class A and P); leave class T rows unacked (the cursor logic keeps them, `relayCursor`).
Verify and store the returned `key_state_notice` (5.5).

---------------------------------------------------------------------------------------------------

## 9. What rides inside: bodies and A2A mapping

### 9.1 Body encodings (all strict + canonical)

`CORE:delegation/delegation.go:56-83` (`decodeBody`), tables `CORE:docs/wire-keys.md:155-260`.

```
DelegateReq  {1:taskdoc bstr, 2:Envelope{1:signer_aid,2:key_state_seq,3:-8,4:sig64[,5:preimage_ref]},
              4:interaction_id tstr (== inner ix), [5:[Attachment]], [7:context_id tstr], [8:metadata bstr JSON]}   keys 3, 6 retired
ChatMsg      {1:kind "text"|"end_request"|"cancel"|"stream_preview", [2:body tstr], [3:[Attachment]], [9:msg_id tstr], [10:metadata bstr JSON]}
             keys 4-7, 11-13 are preview-only (refuse them in other kinds); key 8 never assigned
StatusMsg    {1:state, [2:text], [3:metadata bstr], 4:at ms}     state in submitted|working|input-required|rejected|canceled|failed
ResultResp   {1:status "done"|"failed", [2:deliverable bstr], [3:receipt bstr], [5:metadata bstr],
              [6:reply ReplyMsg{1:"text",[2:body],[3:attachments],9:msg_id}]}       key 4 retired
Attachment   {1:name, [2:mime], 3:size, 4:cid (cidRaw of data), [5:data bstr]}
CardGet      {}                         CardResp {1:card bstr (<=64 KiB)} xor {2:error "not_configured"|"busy"}
```
`msg_id`: sender-minted id so redelivery is not confused with repetition (`CORE:delegation/delegation.go:300-312`);
the Go node uses `hex(mid)` when the body carries none (`NODE:internal/daemon/seal_send.go:~190`, `wireMsgID`).

### 9.2 TaskDoc (the request)

```
TaskDoc = {1:{1:major=1 [,2:minor]}, [2:meta], [3:links], 4:[Task], [7:critical]}        // signature is detached
Task    = {[1:id], 10:Intent{[1:summary],[2:format],3:body}, [13:[Context{1:key,[2:value],[3:src],[4:format],[5:visibility]}]], ...}
preimage = coredet( {1:{1:major}, [3:links], 4:tasks} )       // version minor, meta, critical, envelope excluded
sig      = Ed25519(identity key, preimage)    envelope = {1:aid, 2:key_state_seq, 3:-8, 4:sig}
DelegateReq.taskdoc = coredet(full TaskDoc)   (canonical; the provider re-checks encode(decode(b)) == b)
request_cid = cid(DelegateReq.taskdoc bytes)
```
(`CORE:tsir/taskdoc.go:129-165`, `NODE:internal/daemon/daemon.go:566-577` builds a text task:
`Intent{Summary: goal, Body: goal}` plus the binding contexts.) The Swift port needs only the subset
`Task.id, intent, contexts` (no predicates/scope clauses: refuse tasks that carry them as unsupported).

### 9.3 Task binding (three private contexts in task 0, mandatory)

```
anet.nonce             = random text (the Go node: 16 random bytes in base64url), non-empty, no NUL
anet.requester_commit  = b64url32( SHA-256("anet-receipt-requester/v2" 00 requesterAID 00 rsalt(32)) )
anet.review_key        = b64url32( Ed25519 public key of a fresh one-time review key )
each Context: visibility "private", format "text", value set, src empty
```
(`CORE:delegation/binding.go:18-143`, `CORE:evidence/commit.go:63`, `NODE:internal/daemon/review.go:74-96`.) b64url32 is
exactly 43 characters. A delegation without a valid binding is refused with note `bad_request`
(`NODE:internal/daemon/receive.go:1056`).

### 9.4 Provider side: result and receipt

For a text task the provider ends with one `anet.result/1`:

```
transcript = JSON {"v":2,"nonce":<anet.nonce>,"messages":[{"from":"requester"|"provider","body":...,["attachments"]}...]}
             (NODE:internal/transcript/transcript.go:37-75; only the requester parses it; result_cid hashes the bytes sent)
ReceiptBody = {0:"anet.receipt/2", 1:ix_commit, 2:requester_commit, 3:review_key, 4:providerAID,
               5:request_cid, 6:result_cid, 7:completed_day}
ix_commit   = SHA-256("anet-receipt-ix/v2" 00 ix 00 nonce)           // nonce exactly as written in the TaskDoc
result_cid  = cid(transcript bytes);   completed_day = floor(unix_ms / 86_400_000)  (UTC)
ReceiptWire = {1: coredet(ReceiptBody) bstr, 2: Envelope{1:providerAID, 2:key_state_seq, 3:-8, 4:sig}}   sig over key-1 bytes
ResultResp  = {1:"done", 2:transcript, 3:coredet(ReceiptWire), 6:{1:"text", 2:replyText, 9:msg_id}}
```
(`CORE:evidence/evidence.go:166-260`, `CORE:evidence/commit.go:40`, `NODE:internal/daemon/delegation.go:648-720`.) The
requester checks: reply body equals the last provider entry of the transcript, `signer == receipt.provider == to`,
all three commitments, `request_cid`, `result_cid`, and `completed_day` within [delegated day - 1, today + 1]
(`CORE:delegation/delegation.go:525-587`). `status:"failed"` needs no receipt.

A requester (the phone sending a task to the desktop) must run the same checks on the incoming result
before showing it as verified; if the receipt fails, show the text marked unverified, never silently as verified.

### 9.5 Interaction state machine (A2A names)

| Wire event | A2A TaskState (JSON form `TASK_STATE_*`, `NODE:internal/a2ashape/a2ashape.go:30-45`) |
|---|---|
| requester sends `anet.delegate/1` | SUBMITTED (local) |
| provider `anet.status/1 state=working` | WORKING |
| provider `status input-required` (+text) | INPUT_REQUIRED; requester answers with `anet.message/1 text` in the same `ix` |
| provider `anet.result/1 status=done` | COMPLETED |
| provider `result status=failed` / `status failed` | FAILED |
| provider `status rejected` | REJECTED |
| requester `anet.message/1 kind=cancel` -> provider `status canceled` | CANCELED |

All messages of one task use the same `ix` (the requester-chosen interaction id; `DelegateReq.interaction_id == inner.ix`,
`NODE:internal/daemon/receive.go` drop `ix-mismatch`). `ix` is any string without NUL; the Go node uses a random id
(`NODE:internal/daemon/relay.go:newInteractionID`). A2A shapes (Task, Message, Part, Artifact) are local only; map text
parts to `Message.parts[0].text`, role user = requester, role agent = provider.

### 9.6 Metadata keys

JSON object carried as `bytes` in `DelegateReq.8`, `ChatMsg.10`, `StatusMsg.3`, `ResultResp.5`. Keys the phone reads or
writes (`CORE:wire/registry.json`, section `metadata`): `anet.reason` (user reason code), `anet.retry_after_ms`,
`anet.state` (the state a provider message asks for), `anet.a2aError`, `anet.inbound` (e.g. `pending_approval`),
`anet.preview_mode` (ignore: we never send the preview extension). Unknown keys are ignored. `x402.payment.*` keys mean a
priced task: refuse with `anet.reason=payment_unsupported` (a reason of our own is not allowed on the wire: use the
registered code `not_accepting`).

### 9.7 AgentCard (optional for MVP, needed to be listed)

Reachability does not need a card (the directory entry carries KEL + keys); a card only makes the phone discoverable
in the hub's agent list. Format (`CORE:a2acard/a2acard.go:1-80`, verify rules `CORE:a2acard/verify.go:60-103`):

- JSON AgentCard (A2A 1.0) in publish form: no null, no empty string/array/object, no `false` for plain bool fields,
  numbers as decimal strings, exactly one extension `https://agentnetwork.org.cn/a2a/ext/anet-card/v1` with
  params `{aid, seq, issuedAt, notBefore}` (decimal strings), at least one skill, `supportedInterfaces` entry with
  `protocolBinding` = `a2acard.BindingRelayURI`, `tenant` = AID, `url` = `<hub>/relay` (`NODE:internal/netcard/netcard.go:48`,
  skill `chat` `:134`).
- Signature: RFC 8785 JCS of the card without `signatures`; JWS protected header
  `{"alg":"EdDSA","jku":"<hub>/agents/<aid>/jwks.json","kid":"did:anet:<AID>#<seq>","typ":"JOSE"}` serialized with sorted keys
  and Go HTML escaping; signing input `b64url(header) "." b64url(payload)`; `signatures:[{protected, signature}]`
  (`CORE:a2acard/jws.go:186-280`). Ed25519 signature 64 bytes, b64url.
- Limits: 64 KiB, name 128 B, description 4096 B, at most 8 signatures (`CORE:a2acard/a2acard.go:60-75`).
- Strings only inside the card (so JCS number formatting is not needed), but JCS string escaping and key ordering
  (UTF-16 code unit order of member names) must match RFC 8785 exactly.

Defer to phase 2 (section 16). Do not hard-code the relay binding URI from `docs/wire-keys.md` without checking (R6).

---------------------------------------------------------------------------------------------------

## 10. Inbound policy, owner pairing, controller and delegation

### 10.1 What the reference does

Authorization for an `anet.delegate/1` is decided in receive step 9 in this order
(`NODE:internal/daemon/inbound.go:5-17`):

```
1  from in deny                          refuse (same answer as row 6)
2  capability call and capability public  admit under quotas
3  from in allow or trust                 accept (trust = peer)
3a text task and inbound.admit admits     accept
4  policy approve                         hold in the pending queue (<= 200 total, 3 per peer, 72 h TTL)
5  policy open                            capability call: refuse; else accept as public
6  otherwise                              refuse, note reason `not_accepting`
```
Default policy is `closed`; lists are plain files `peers.allow`, `peers.deny`, `peers.trust` with one AID per line, read
on every decision (`NODE:internal/daemon/inbound.go:98-135`, `:109`, `:118-120`). A refusal sends no message; the
sender learns it from the delivery token note (`CORE:seal/dack.go:100-130`, codes `not_accepting`, `denied`, `pending_full`,
`bad_request`, `key_state`, ...). `anet.message/1`, `anet.status/1` and `anet.result/1` are accepted only inside an
interaction this node holds with that same peer (drops `unknown-ix`, `not-peer`, `wrong-role`,
`NODE:internal/daemon/receive.go:82-100`).

### 10.2 Controller and delegation: what they are not

`identity.Controller` (`CORE:identity/controller.go:40-60`) is the key-state machine of one identity (incept, rotate,
deactivate, snapshot for signing). `delegation` (`CORE:delegation/delegation.go:1-30`) is task delegation between agents.
Neither is an owner/device authority. ANet has no certificate that says "device B acts for owner A". Two devices of one
person are two AIDs that trust each other by list.

### 10.3 Phone policy (what the Swift node implements)

```swift
public enum InboundPolicy { case closed, approve }          // never `open` on a phone
public struct PeerBook { var allow, trust, deny: Set<AID> }  // persisted in NodeStore, one row per AID with a role
```
- Default `closed`. Desktop pairing adds the desktop AID to `trust` on the phone; the desktop operator runs
  `anet peers trust <phone AID>` (`NODE:docs/RELEASE-NOTES-0.2.0.md:38`) or the desktop sets policy `approve`
  (the phone's task then waits for the owner to approve on the desktop).
- Pairing UX carries only AIDs (59 characters, QR or paste) and the hub URL. Never move seeds between devices; each device is
  its own AID. Because the hub verifies KELs, a pairing cannot be forged by the hub.
- Roles: `allow` may delegate tasks that need only the phone's local, non-privileged skills; `trust` additionally may drive
  the resident harness tools (calendar, files...). Tool-level approval remains a local `HiCore` decision; the
  network layer only reports `peerRole` with the task (cf. `anet.trusted`, `NODE:module/inbound.go:30-36`).
- A stranger's `anet.delegate/1` is refused with note `not_accepting` (closed) or queued (approve) and surfaced as an
  approval item; the queue bounds above apply. Never auto-accept from an unknown AID.
- The reverse direction (phone submits to desktop) works only if the desktop lists the phone; the first send surfaces the
  refusal note via `/relay/status`, so show "the other side has not accepted you yet" instead of a failure.

### 10.4 Capabilities and grants (phase 2)

A node issues a capability to a peer by putting a `Grant` in inner key 14: `{1:Cap{1:CapBody bstr, 2:sig64}, 2:holder_seed(32), 3:home hub AID,
[4:ix], [5:p2p], [6:pay]}` with `CapBody = {0:"anet.cap/1", 1:owner AID, 2:mbox epoch, 3:cap_id(16), 4:class (1 contact, 2 stranger),
5:cap_exp, 6:holder pub(32)}` signed by the mailbox key (`CORE:seal/grant.go:25-60`, `CORE:seal/access.go:56-71`, `:219-260`).
The peer then sends kind 1 (no session, no sender identification to the hub) using `proof` (7.5). Contact capability life is 30
days, stranger and one-shot 7 days (`NODE:internal/daemon/caps.go:55-60`). MVP: do not issue, and ignore received grants
(a bad or unused grant never rejects a message, CORE-K4). Phase 2 issues contact capabilities to `trust` peers (lifts
the first-contact bucket) and uses received ones via `accessFor` (`NODE:internal/daemon/caps.go:325`).

---------------------------------------------------------------------------------------------------

## 11. Minimal message set

Everything below uses the primitives above; each line names the section that defines the bytes.

### 11.1 Join hub
`GET /hub/identity` (5.1) -> `POST /register check_only` (5.2) -> [solve PoW (5.3)] -> build rot1 (4.4) ->
`POST /register` with KEL + enc_keys (6) -> store notice (5.5) -> [`POST /agents/{aid}/keys`].

### 11.2 Publish card
Optional. Build card (9.7), embed in `/register` as `a2a_card` (or re-register), read `card_status` (`ok`/`unchanged`/`invalid`/`conflict`).
`params.seq` must rise on every change (`CORE:a2acard/highwater.go`).

### 11.3 Send a task to a peer AID
1. Resolve peer keys: stored verified set with a usable key, else directory bucket (8.3).
2. `ix = random`, `mid = random 16`, binding (9.3) with fresh nonce, rsalt, review seed; keep them with the task.
3. Sign TaskDoc (9.2); body = `DelegateReq{taskdoc, envelope, interaction_id: ix, context_id}`.
4. Inner: type `anet.delegate/1`, from/to/ix/mid/ts, `exp = ts + 14 d`, body, our KEL, our latest notice, our SignedEncKeySet.
5. Seal (7.6) to the peer's key; access kind 0: open session if needed (8.1); `POST /relay/send` (8.2).
6. Persist the outbox row before sending (retry on network failure with the same envelope bytes; never reseal a retry,
   `CORE:seal/envelope.go:480-488`); store `ack_key` per version.

### 11.4 Receive tasks and messages
Poll (8.5) -> for each row: Open + checks (7.7) -> authorize (10.3) -> persist -> deliver token (8.4) -> ack.
Polling: foreground every 1-3 seconds while the harness view is on screen; one poll on launch, on `scenePhase` active, on
push-less BG refresh slots (section 13). Refresh the witness notice on every poll answer.

### 11.5 Reply
Same `ix`. While working: `anet.status/1 {state: "working", at}`; needing input: `{state:"input-required", text, at}`; chat turn:
`anet.message/1 {kind:"text", body, msg_id}`; completion: `anet.result/1` with transcript + receipt (9.4). All sealed to the
requester's key set as in 11.3 steps 4-5, access kind 0 (or kind 1 with a held capability).

### 11.6 Ack
Per row decided: dack + `/relay/ack` (8.4). Sender-side delivery confirmation: `/relay/status` (optional).

---------------------------------------------------------------------------------------------------

## 12. CryptoKit and Swift mapping

| Primitive | Where used | Apple API | Notes |
|---|---|---|---|
| SHA-256 | CID, kid, KEL next digest, preimage hashes, PoW, env_digest | `CryptoKit.SHA256` | PoW: one-shot per nonce is fast enough; midstate reuse optional |
| HMAC-SHA256 | dack tok/handle/note key, session MAC, regpow seed (hub only) | `HMAC<SHA256>` | constant-time compare via `isValidAuthenticationCode` or `timingsafe` |
| HKDF-SHA256 | recovery seeds (L19), dirbox key (L10) | `HKDF<SHA256>.deriveKey(inputKeyMaterial:salt:info:outputByteCount:)` | empty salt = RFC 5869 zero salt; matches Go `hkdf.Key(nil salt)`; add DIR-1 as the proof |
| Ed25519 sign/verify | everything signed | `Curve25519.Signing` (`PrivateKey(rawRepresentation: seed)`) | see R2: determinism and edge-case differences from Go; keep `SmallOrderKey` and canonical-S checks in our own code |
| X25519 | epoch keys, session key, HPKE | `Curve25519.KeyAgreement` | HPKE does the DH internally |
| ChaCha20-Poly1305 | dirbox, dack note, HPKE AEAD | `ChaChaPoly` | dirbox box layout `nonce||ct||tag` is `SealedBox(combined:)` |
| HPKE base mode, suite 1 | envelopes, session key | `HPKE.Ciphersuite(kem: .Curve25519_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .chaChaPoly)`, `HPKE.Sender(recipientKey:ciphersuite:info:)`, `.encapsulatedKey`, `.seal(_:authenticating:)`, `.exportSecret(context:outputByteCount:)`, `HPKE.Recipient(privateKey:ciphersuite:info:encapsulatedKey:)`, `.open`, `.exportSecret` | verify the exact member names on the Mac with Xcode 27.2 before coding; it lacks an injectable ephemeral key, so byte-for-byte seal vectors cannot be reproduced (R3) |
| AES-GCM | local field encryption only (L35), not wire | `AES.GCM` | out of scope here |
| SHA-512 for Ed25519 | inside Ed25519 | inside CryptoKit | nothing to do |
| Argon2id, XChaCha20-Poly1305 | recovery file only | absent | skip; if ever needed: libsodium or `swift-crypto` + a vetted Argon2; the Python oracle has both (`CORE:golden/py/gen_v016.py:387-425`) |
| secp256k1, BLAKE3, BLAKE2b | not used by the wire | n/a | confirmed by grep over `CORE`, `NODE:internal/daemon`, `HUB:internal/aghub`: only `identity/recovery.go` imports non-core primitives |

Pure-Swift fallback plan, in order of preference:

1. HPKE: a ~120-line RFC 9180 implementation over `HKDF`, `Curve25519.KeyAgreement`, `ChaChaPoly` (LabeledExtract/LabeledExpand
   with suite id `"HPKE" || I2OSP(0x0020,2) || I2OSP(0x0001,2) || I2OSP(0x0003,2)`, ExtractAndExpand for the DH, KeySchedule
   with mode 0, exporter secret). Put it behind `protocol HPKEProvider` with an injectable ephemeral key. Use it in tests to
   reproduce Go and Python vectors byte for byte, and cross-check that CryptoKit's HPKE opens what it seals. Ship CryptoKit's
   in production only if the differential test (14.3) is green on device; otherwise ship the hand-written one. Reference:
   `CORE:golden/py/gen_v016.py:446-540`, RFC 9180 vector `CORE:seal/testdata/rfc9180-a2-1.json`.
2. Ed25519: `swift-crypto` (BoringSSL based, deterministic) as a test-only or fallback `Signer` if CryptoKit's signatures turn out
   randomized or if an edge case differs (R2).
3. CBOR, JCS, Base32, Base64URL, Padme, CID: own code, all pure and tiny.

---------------------------------------------------------------------------------------------------

## 13. iOS runtime constraints that shape the node

- No push, no long-poll, no websocket from the hub (only `POST /relay/poll`,
  `NODE:internal/daemon/relay.go:38,255`). While the app runs: poll every 1-3 s on the active harness screen, every 15-30 s
  otherwise. Suspended: `BGAppRefreshTask` (opportunistic, minutes to hours) and a local notification as a nudge; do not promise
  real-time. The "resident" guarantee is the hub mailbox (14 days) plus holding the epoch private keys for 15 days after
  `not_after` (6.2), not a live socket. A desktop peer must therefore expect minutes of latency to the phone.
- Do not run the PoW in a BG task. A first join happens with the app in the foreground.
- A BG wake with a locked phone needs Keychain items readable after first unlock (4.5).
- Time: signed requests need the device clock within a few minutes of the hub's; derive the offset from the HTTP `Date` header of
  the first hub call and alert when |offset| > 2 minutes (rot and KEL events are refused outside +/- 5 min).
- Transport: ATS requires HTTPS; the local test hub is plain HTTP on a LAN address, allowed through `NSAllowsLocalNetworking`
  in the debug build only. No hub URL is baked in: the setting is empty by default and the owner enters it (never the public hub
  by default).
- Memory/size: a poll page can carry attachments; cap `limit` to 20 and the response to a few MiB, and drop an envelope above the
  hub's `relay-max-envelope` (`HUB:cmd/anet-hub/main.go:62`).
- Concurrency: one `actor ANetNode` owns all mutable state; HTTP via `URLSession` with `X-ANet-Wire: 3` default; HTTP/1.1 is fine.
  Request targets must be sent exactly as hashed: build `URLRequest` from a `URLComponents` with percent-encoded path/query and hash
  `percentEncodedPath + "?" + percentEncodedQuery` (R5).

---------------------------------------------------------------------------------------------------

## 14. Conformance: vectors the port must pass

### 14.1 Golden and test vector files (all in `CORE`, nothing outside is required)

Index: `CORE:golden/testdata/index.json` (43 entries, `format: anet-golden-index/1`). Every random input of a generated vector is
`SHA-256("anet-golden/v016/<vector id>/<role>")` (index `seeds`), so a Swift test can re-derive roles. "gen" says who wrote the bytes:
`python` = `golden/py/gen_v016.py`, `go` = a Go test, `rfc` = RFC transcription.

JSON vector files (load these in Swift tests, copy into `Packages/ANetKit/Tests/Vectors/` by script, never edit):

| File | Vector ids | What the Swift port must reproduce or refuse |
|---|---|---|
| `seal/testdata/rfc9180-a2-1.json` | rfc9180 | HPKE suite 1 encryption of seq 0 and the three exports of RFC 9180 A.2.1 (proves HPKE and exporter incl. `ack_key` path) |
| `seal/testdata/vec-sealed-2a.json` | SEALED-2A | single-layer envelope: info bytes, inner CBOR, sig preimage (keys 33/34 null), wrap + pad length, enc, sealed bytes, access `a10100`; Open must recover inner and verify sig |
| `seal/testdata/vec-sealed-2b.json` | SEALED-2B | two layers, ikid, kind-1 access with cap and proof, outer key 8, extension keys >= 64 in outer and inner (MVP: open-only for layer 2 if you implement it; else assert refusal `sealed-to-closed-interaction`) |
| `seal/testdata/vec-sealed-2c.json` | SEALED-2C | negatives with their reason strings (layer stripped, enc2 replaced, wrong key, ...) |
| `seal/testdata/vec-sealed-preview-1.json` | SEALED-PREVIEW-1 | preview frame (no keys 10/11/12/14, rk, outer exp); MVP asserts refusal |
| `seal/testdata/vec-access-1.json` | ACCESS-1 | CapBody/Cap bytes, holder proof, each failing VerifyAccess step (phase 2) |
| `seal/testdata/vec-grant-1.json` | GRANT-1 | Grant encodings and each CheckGrant failure (phase 2) |
| `seal/testdata/vec-enckeys-2.json` | ENCKEYS-2 | 15 epoch keys + mbox, VerifyEncKeySet on day 0/14/15, set without mbox, SelectKey |
| `seal/testdata/vec-dack-1.json` | DACK-1 | ack_key, handle, tok(1), tok(2), note_key, notes under fixed nonce, VerifyDAck negatives, RetryBucket |
| `identity/testdata/vec-kel-2a.json` | KEL-2A | hub identity toad 0: icp, rot 1, emergency rot 2, dip 3: preimages, ids, signatures |
| `identity/testdata/vec-kel-2b.json` | KEL-2B | agent identity toad 1: icp, witness rot 1, rot 2 moves witness, dip 3 |
| `identity/testdata/vec-kel-2n.json` | KEL-2N | every KEL replay counterexample; events without key 0 or with a wrong tag (largest file, 77 KB) |
| `identity/testdata/vec-recovery-1.json` | RECOVERY-1 | next-key seeds/keys at seq 2,3,4 from RS (L19); the RecoveryBlob parts are optional (Argon2id) |
| `identity/testdata/vec-ksn-1.json` | KSN-1 | witness notice body/wire, 42 cases covering each verification step |
| `relayauth/testdata/vec-session-1.json` | SESSION-1 | session key delivery (fixed skR, enc, ct), `key_delivery_refused` (7), MAC input/output, `mac_refused` (13) |
| `dirbox/testdata/vec-dir-1.json` | DIR-1 | h, K, box under fixed nonce, opening, wrong-AID refusals (16), hash refusals |
| `regpow/testdata/vec-regpow-1.json` | REGPOW-1 | seed derivation, hash prefix `616e65742d726567706f772f763100...`, 22-bit and 21-bit nonces (3 solutions, 7 negatives) |
| `evidence/testdata/vec-ev2-1.json` | EV2-1 | ix/requester commitments, ReceiptBody/Wire, signature moved onto a payment auth fails, NUL cases |
| `evidence/testdata/vec-review-2.json` | REVIEW-2 | review bodies and tags (phase 3, needed only for reviewing a provider) |
| `a2acard/testdata/golden-card.json`, `golden-jwks.json` | CARD golden | a signed card and its JWKS under the suite identity (phase 2) |
| `a2acard/testdata/python-vectors.json` | a2acard-python | 7 cards signed by the a2a-python SDK: JCS and JWS interop; also `a2a-python-golden.json`, schema `a2a-agentcard-schema.json` |

Vectors that live inside Go test files (no JSON). Port the values by transcription or by regenerating them from `anetvec`
(14.2); each is listed with its Go source so the numbers can be read:

| Vector id | Source | Content |
|---|---|---|
| RELAYAUTH-3 | `CORE:golden/relayauth_v3_test.go` | PreimageV2 bytes + signature for every action; retired actions refused |
| DELEGATE-3, CHATMSG-3, RESULT-3, CARD-1 | `CORE:golden/a2a_wire_v3_test.go` | body encodings and the refusals (retired keys 3 and 6, preview keys in plain text, reply key set) |
| VEC_STATUS_1 | `CORE:golden/a2a_wire_test.go` | StatusMsg with every field |
| TASKDOC-3 | `CORE:golden/taskdoc_v3_test.go` | three private contexts, `$files`, request CID changes with a file CID |
| VEC_SUITE_IDENTITY_1, VEC_AET_CID_1, VEC_TSIR_CID_1, VEC_CID_RAW_1 | `CORE:golden/wire_test.go`, `CORE:golden/golden_test.go` | frozen conformance identities, CIDs of preimages and raw bytes |
| WIRE3-* | `HUB:internal/aghub/testdata/wire3/` | request/response of every hub endpoint and every error body (read for JSON shapes) |

Out of scope for this node (listed so nobody ports them by accident): LIAB-1 (liability tree), SUPPLY-EPOCH-1, VEC_PAYMENT_*, VEC_AEL_*,
C1-1 (ANetLink), FRAME-3 (p2p), LOCAL-1 (the Go node's local DB), MODOBJ-1 (org/blackboard), A2AERR-1 (local A2A server errors).

Also in `CORE`: `coredet/testdata/fuzz`, `identity/testdata/fuzz`, `aobj/testdata/fuzz`, `agenturi/testdata/fuzz`, `tsir/testdata/fuzz`
are Go fuzz corpora. `agenturi` (the `agent://` capability URI scheme) is not used by this node: no AID, hub or message path imports it
(grep of `NODE` finds no user).

### 14.2 Test layers

```
L0  codec            CoreDet accept/reject (anetvec coredet), CID/AID, base32/base64url strictness, Padme table
L1  vectors          every JSON file above, decoded by the Swift port, outputs compared byte for byte
L2  differential     Go -> Swift and Swift -> Go through `anetvec` (14.3), fixed seeds, CI on the Mac host
L3  integration      Swift node against a locally built anet-hub and the local anet daemon (14.4)
```
Gate to ship each phase (section 16): L0+L1 green, then L2, then L3.

### 14.3 `tools/anetvec` (Go, emits and checks cross-language vectors)

Location: `HI:tools/anetvec/`. Module `github.com/ANetResearch/ANetHi/tools/anetvec`, `go 1.26`, `require ANetCore v0.16.2` and
`replace github.com/ANetResearch/ANetCore => ../../../anet-ref/ANetCore` (relative to the module: `tools/anetvec` -> `anet-ios`
-> `projs` -> `anet-ref/ANetCore`). It never fetches from the network (`GOPROXY=off`) and never writes into the reference
tree. Build: `cd tools/anetvec && GOPROXY=off /home/ink/.local/go/bin/go build -o /tmp/anetvec .`. Cross-compile is not needed:
the Go side runs on Linux, vectors travel as JSON files into the Swift tests.

A first version is already written and compiles (`go vet`, `go test` green on Linux); files: `main.go`, `x25519.go`, `rej_test.go`,
`go.mod`, `go.sum`. It uses only exported ANetCore API. Every random input is `SHA-256("anetvec/v1/<case>/<role>")`.

| Subcommand | Direction | What it emits or checks |
|---|---|---|
| `identity [-case X]` | Go -> Swift | fixed-seed agent identity witnessed by the suite hub: k0/k1/k2 seeds, icp and rot preimages, event ids, signatures, `kel` bytes, hub KEL, next digest, key_state_seq |
| `coredet` | Go -> Swift | 22 canonical encodings (uint boundaries 0,23,24,255,256,65535,65536,2^32-1,2^32,2^53+1,2^64-1; bstr lengths 0,23,24,255,256,65535,65536; key ordering with keys 1,20,23,24,30,64,255,256,65536; UTF-8 incl. U+2028, astral, combining; nested; negatives) plus 10 refusals (non-shortest, indefinite map/text, unsorted, duplicate key, tag, null, undefined, trailing byte, bad UTF-8); `rej_test.go` proves Go refuses each |
| `relayauth` | Go -> Swift | PreimageV2 string, body SHA-256, signature (b64url and hex) for 5 requests incl. a 70 000-byte body, a query with `%2F` and non-ASCII, and the `/` and `%` escaping case |
| `pow -bits N -n K` | Go -> Swift | K regpow cases with tunable difficulty (use 12-16 bits in unit tests, 22 only in one slow test), smallest u64be counter, nonce, hash |
| `dir` | Go -> Swift | 4 AIDs: h, K, prefixes for bits 0,1,7,8,9,10, a DirEntry box under a seed-derived nonce |
| `session -epk HEX` | Swift -> Go -> Swift | the hub side of L7 for a Swift one-time key: sid, enc, ct, k_sess, plus a MAC case |
| `sealto -pub HEX -aid AID [-now MS]` | Go -> Swift | Go sender (suite agent identity witnessed by the suite hub, with notice and signed key set) seals an `anet.message/1` to the Swift recipient epoch key; prints envelope, ack_key, handle, expected inner fields, KELs |
| `openenv -sk HEX -aid AID -env HEX -nb MS -na MS [-now MS]` | Swift -> Go | Go opens a Swift-sealed envelope with the recipient scalar and runs `CheckTime`, `CheckNotice`, `VerifyInnerSig`; prints `ok` and fields or `failed_at` + reason |

Verified on this machine: `sealto` then `openenv` round-trips (`ok: true`, layers 1, body decodes to the ChatMsg), all subcommands run,
`go vet` and `go test` pass.

Planned additions (each is small, same conventions): `card sign|verify` (a2acard Sign/Verify under the suite identity, both
directions, including unicode card text and HTML-escaped characters in `jku`); `delegate` (TaskDoc + binding + DelegateReq bytes
from seeds) and `result` (receipt) both directions via `delegation.VerifyDelegateReqWithKEL` and `VerifyResultForRequest`;
`enckeys` (SignedEncKeySet for chosen day windows, for `SelectKey` at day boundaries); `padme -n 1..70000` table; `kelmutate`
(a mutation corpus around a valid KEL for the replay negatives); `hpke -ikm HEX` (Go-side deterministic derive-key-pair outputs so the Swift
hand-written HPKE can be compared with `crypto/hpke`).

### 14.4 Local interop environment (no public hub, ever)

Both binaries build offline from the local sources (verified: `go build ./cmd/anet-hub` in `HUB` and `./cmd/anet` in `NODE`,
outputs written to `/tmp`, reference trees untouched):

```
GOPROXY=off go build -o /tmp/anet-hub ./cmd/anet-hub        # in /data/projs/anet-ref/ANetHub   (reports 0.3.3, wire 3)
GOPROXY=off go build -o /tmp/anet     ./cmd/anet            # in /data/projs/anet-ref/ANet
/tmp/anet-hub --addr 127.0.0.1:18088 --data /tmp/hubdata &  # new hubs admit no one (HUB:README.md:62)
/tmp/anet-hub --data /tmp/hubdata admit <phone AID>         # admission list: no PoW
/tmp/anet-hub --data /tmp/hubdata admission open            # to exercise the 22-bit PoW path instead
```
A Go "desktop" peer is the real `anet` daemon pointed at the same hub (`anet hub-register http://127.0.0.1:18088`, then
`anet peers trust <phone AID>`). Swift tests on the Mac reach the Linux box by SSH port forward (`ssh -L 18088:127.0.0.1:18088 mac`
reversed as `-R`), or run the hub on the Mac (cross-compile `GOOS=darwin GOARCH=arm64` on Linux, copy; the Mac has no Go). Test matrix:
register + keys + notice; phone -> desktop text task and result with verified receipt; desktop -> phone task, reply and receipt;
stranger refused (closed policy) and approval flow; redelivery (duplicate mid); clock skew (`ts_stale`, `kel_ts_out_of_window`);
`admission_required` then admit; `pow_required` (open mode); `keys_rollback`; session expiry (`session_invalid`); KEL fork refusal.

---------------------------------------------------------------------------------------------------

## 15. Risks and unknowns (ranked)

| # | Risk | Why it matters | Plan |
|---|---|---|---|
| R1 | CoreDet decoder/encoder differs from Go in a corner (map key order above 23, canonical-form check, null handling, preserved raw values) | one byte = every signature or CID wrong, silently | L0 corpus from `anetvec coredet` + the Python oracle (`CORE:golden/py/gen_v016.py:134-264`) + fuzz differential (Swift decode -> Go `coredet` decode on random maps) |
| R2 | CryptoKit Ed25519 differs from Go: (a) signatures may be randomized rather than RFC 8032 deterministic on Apple platforms, (b) acceptance of non-canonical `R`/`S`, small-order points | (a) breaks byte-for-byte vectors and any "same content = same signature" shortcut (the hub's card `unchanged` compares content, so low risk); (b) could make us accept what Go refuses | unverified here: sign twice and compare on the Mac in the first test; keep our own small-order list (`CORE:identity/smallorder.go`) and reject `S >= L` explicitly; fallback `swift-crypto` signer |
| R3 | CryptoKit HPKE API surface and behavior: exporter availability, arbitrary `info`, rejection of all-zero DH output, no injectable ephemeral key | seals cannot be compared to vectors, exporter is what makes `ack_key` | hand-written RFC 9180 provider behind a protocol (section 12), differential test CryptoKit vs hand-written vs Go/Python vectors |
| R4 | Background execution: no push, no socket; BG refresh is opportunistic | a "resident harness" that is asleep cannot answer; senders see long latency; witness notice goes stale (6 h) while asleep | accept and design for store-and-forward; poll+notice refresh before any send; show last-poll age; optional later: an APNs bridge is a hub feature the reference does not have (not designed here) |
| R5 | URLSession request target and body bytes must equal what is hashed (percent-encoding, header normalization) | `401` on every signed call | hash `URLComponents.percentEncodedPath/Query`; ASCII-only paths; send `Data` exactly; test against the real hub |
| R6 | Card relay binding URI: `CORE:docs/wire-keys.md:2210-2211` and `CORE:wire/registry.json:2421` say `anet-relay/v2` is active and `v1` deleted, but code `CORE:a2acard/a2acard.go:61` defines `.../anet-relay/v1` and the golden card uses v1; `Verify` checks the `tenant` only for the code constant (`verify.go:437-445`) | a card with the wrong URI is refused or loses its tenant check | use the code constant in phase 2 and confirm with the local hub's `card_status`; report the documentation drift upstream (do not edit the reference tree) |
| R7 | Spec drift: reference at v0.16.2 / wire 3; the hub vendors v0.16.1 and the node v0.16.2 (`HUB:go.mod:6`, `NODE:go.mod:6`) | vectors regenerate on a bump | pin the vector set by tag; add a `Vectors/VERSION` file and fail tests when `index.json` `format` or hash changes |
| R8 | Key-event clock window (+/- 5 min at the witness) and device clock | joining fails with `kel_ts_out_of_window` | measure offset (section 13), rebuild rot with fresh ts |
| R9 | Provider obligations: receipts, transcript semantics, task binding, `anet.reason` codes, refusing priced tasks and capability calls | a phone that "replies" without a valid receipt looks broken to a real `anet` requester (result refused, `receipt_mismatch`) | implement 9.4 first-class, test with the real daemon (14.4); unsupported features refuse with registered codes only |
| R10 | Epoch private key retention (15 d after `not_after`) and Keychain growth; local state loss (restore from backup) orphans queued envelopes and can look like a rollback | queued mail unreadable, key set seq regress | keep the ring in Keychain + SQLite, device-only; on a lost ring generate a new one and republish with `prev_seq` (hub answers `keys_rollback` if needed) |
| R11 | Hub trust is TOFU for the hub KEL and for first-contact peer KELs (`CORE` behavior, `NODE:internal/daemon/receive.go:836`) | a malicious first hub reply could pin a wrong hub | pair out of band: the QR carries the hub URL and the hub AID so the pin is checked, not learned |
| R12 | Go JSON HTML escaping in the JWS header (`jku` with `&`, `<`, `>`) and JCS escaping/key order | card verify failure | emulate `encoding/json` escaping in the header serializer; test with `anetvec card` |
| R13 | Interaction keys / second layer and previews not implemented | peers that announce `rk` expect layer 2 replies; previews unavailable | MVP never sends `rk` (so peers send one layer); implement `IXKey` later for previews and forward secrecy per task (`CORE:seal/ixkey.go:85-230`) |

---------------------------------------------------------------------------------------------------

## 16. Phasing

| Phase | Content | Exit gate |
|---|---|---|
| P0 | `ANetWire` codecs: CoreDet, base32, CID/AID, Padme; `anetvec coredet` corpus; vector loader | L0 + KEL-2A/2B/2N, VEC_SUITE_IDENTITY_1 green |
| P1 | identity (incept, witness rot, replay), notice verify, EncKeySet sign/verify, regpow, relayauth, session, dirbox, HPKE provider, Seal/Open, DAck | all `seal/*`, `identity/*`, `relayauth`, `dirbox`, `regpow` vectors green; `sealto`/`openenv` both ways |
| P2 | `ANetNode`: hub join (local hub), keys publish, poll/ack, send over kind 0, PeerBook, closed policy | 14.4 matrix rows: join, desktop->phone text task with reply, phone->desktop task |
| P3 | provider receipts, `ANetClient` bridge, approval/pending queue UI hooks, BG refresh | receipts verified by real `anet`; no `receipt_mismatch` |
| P4 | cards, capabilities and grants, status polling, interaction keys and previews | `a2acard` vectors, ACCESS-1, GRANT-1, SEALED-2B |

---------------------------------------------------------------------------------------------------

## Appendix A. Frozen identifiers and limits (quick table)

| Item | Value | Source |
|---|---|---|
| wire version header | `X-ANet-Wire: 3` | `NODE:internal/hubapi/hubapi.go:97` |
| envelope version | outer key 1 = 2 | `CORE:seal/envelope.go:20` |
| HPKE labels | `anet-seal/v2`, `anet-ix/v2`, `anet-dack/v1` | `CORE:seal/envelope.go:24-28`, `CORE:seal/ixkey.go:26` |
| inner signature label | `anet-relay-sig/v2` | `CORE:seal/fields.go:148` |
| env digest label | `anet-env/v2` + 0x00 | `CORE:seal/envelope.go:383` |
| access label | `anet-access/v2` + 0x00 | `CORE:seal/access.go:46` |
| relay auth prefix | `anet-relay/v2/` | `CORE:relayauth/relayauth.go:158` |
| session labels | `anet-sess-key/v1`, `anet-sess-mac/v1` | `CORE:relayauth/session.go:57-61` |
| dir labels | `anet-dir-hash/v1`, `anet-dir-box/v1` | `CORE:dirbox/dirbox.go:57-62` |
| dack labels | `anet-dack-tok/v1`, `-note/v1`, `-handle/v1` | `CORE:seal/dack.go:60-65` |
| kid label | `anet-enc-kid/v1` | `CORE:seal/suite.go:56` |
| regpow label, bits | `anet-regpow/v1`, 22 | `CORE:regpow/regpow.go:35,43` |
| KEL marker, notice type | `anet.kel/2`, `anet.ksn/1` | `CORE:identity/identity.go:39`, `CORE:identity/notice.go:27` |
| receipt, key set, cap types | `anet.receipt/2`, `anet.enckeys/2`, `anet.cap/1` | `CORE:docs/wire-keys.md:1342-1395` |
| clock skew, KEL event window | 5 min | `CORE:seal/limits.go:16`, `CORE:identity/identity.go:66` |
| rotation grace | 1 h (planned), 0 (emergency/dip) | `CORE:identity/identity.go:62` |
| notice max age | 6 h | `CORE:identity/notice.go:31` |
| epoch length, publish ahead | 1 day, 14 days | `CORE:seal/limits.go:22,28` |
| key validity bound | 2 days | `CORE:seal/limits.go:42` |
| message lifetime bound / node default | 15 days / 14 days | `CORE:seal/limits.go:52`, `NODE:internal/daemon/seal_send.go:44` |
| KEL caps | 256 events, 64 KiB | `CORE:seal/limits.go:65-66` |
| notice cap | 1024 bytes | `CORE:seal/envelope.go:109` |
| ack batch / poll limit | 1000 / 100 | `NODE:internal/hubapi/hubapi.go:199`, `NODE:internal/daemon/relay.go:255` |
| dack length | 80 (tok 16 + note 64) | `CORE:seal/dack.go:42-58` |

## Appendix B. Reference map for the porter

| Swift unit | Read first (Go) | Second oracle (Python) |
|---|---|---|
| CoreDet | `CORE:coredet/coredet.go`, `CORE:coredet/null.go` | `gen_v016.py:104-264` |
| KEL / AID | `CORE:identity/identity.go`, `controller.go`, `extend.go`, `notice.go`, `recovery.go:185-232` | `gen_v016.py:2456-2650` |
| Seal / Open | `CORE:seal/envelope.go`, `fields.go`, `suite.go`, `limits.go` | `gen_v016.py:998-1470` |
| EncKeySet | `CORE:seal/enckeys.go` | `gen_v016.py:1964-2190` |
| DAck | `CORE:seal/dack.go` | `gen_v016.py:2190-2396` |
| Access / Grant | `CORE:seal/access.go`, `grant.go` | `gen_v016.py:1587-1960` |
| RelayAuth / Session | `CORE:relayauth/*.go` | (SESSION-1 generator in `gen_v016.py`) |
| Hub client | `NODE:internal/hubapi/*.go`, `NODE:internal/daemon/hub_client.go`, `hubjoin*.go`, `relay*.go`, `session_client.go`, `hub_sign.go` | n/a |
| Receive pipeline | `NODE:internal/daemon/receive.go`, `inbound.go`, `peer_resolve.go` | n/a |
| Bodies / TaskDoc / Receipt | `CORE:delegation/*.go`, `CORE:tsir/taskdoc.go`, `CORE:evidence/evidence.go`, `commit.go` | `gen_v016.py` (EV2-1) |
| Card | `CORE:a2acard/*.go`, `NODE:internal/netcard/netcard.go` | `a2acard/testdata/gen_python_vectors.py` |
