# anet-push

The ANet Hi push relay: tells Apple to wake a phone when mail arrives for its AID, and carries no content.
Since 0.3.0 it also passes the rings of ANet Inbox 0.4.1 to the phone: one audible alert push per sealed
ring body, which only the phone can open.
Design, privacy argument, API, owner setup and verification log: `docs/design/harness/18-push-and-continuation.md`
(the ring tier: section 11).

```
go test -race ./...                 # unit tests, all packages
scripts/e2e.sh                      # real local hub 0.4.0 (event sink) + two nodes + fake APNs (own rig dir and port)
ANET_INBOX_BIN=/path/to/anet-inbox scripts/e2e-ring.sh   # the same rig with ANet Inbox 0.4.1: rings end to end
CGO_ENABLED=0 go build -trimpath -ldflags "-X main.Version=0.3.0" -o anet-push ./cmd/anet-push
anet-push serve --apns-dry-run --listen 127.0.0.1:8099 --data-dir /tmp/push --hub-db /path/to/hub.db
anet-push serve --apns-dry-run --mailbox-events unix://$HOME/anet-push-events/events.sock --tap-socket /tmp/tap.sock   # hub 0.4.0 event sink (directory mode 0700)
anet-push hubtap --hub-db /path/to/hub.db --socket /tmp/tap.sock       # read-only mailbox tap
anet-push check --hub-db /path/to/hub.db                               # exit 3 on an unknown schema
anet-push sendtest --apns-key-file AuthKey_X.p8 --apns-key-id X --token HEX --env sandbox
anet-push sendtest --ring ...                                           # a ring push with random bytes as its body
curl --unix-socket /run/anet-push/admin.sock http://admin/internal/v1/health   # version, counters, rings
```

Wake sources. With hub 0.4.0 the hub sends one datagram `{"aid":"<AID>"}` per queued row to the
socket given by `anet-hub --mailbox-events` (connectivity v2 section 3.1.9). `--mailbox-events`
makes anet-push bind that socket (mode `--mailbox-events-mode`, default 0660) and wake devices as
each datagram arrives. The socket needs a directory of its own: owned by the relay's user, writable
by no one else, and not the directory of `--admin-socket` (both are refused at start). In deployment
that is `/run/anet-push-events` (`deploy/anet-push.tmpfiles`: group `anet-events`, setgid, so the
socket gets that group); the hub unit gets `SupplementaryGroups=anet-events`, never `anet-push`,
which would open the unauthenticated `admin.sock`; `--mailbox-events-group anet-events` makes the
relay check the socket's group at start. A socket already at the path is replaced only when it is
the relay user's own and refuses connections (left by a crash); a socket another process holds is
refused, and a lock file next to it keeps a second relay from starting. A datagram that is not exactly that form is dropped and counted
(`events.refused` in the admin health). The mailbox watcher (`--hub-db` or `--tap-socket`) stays as
the reconciliation that fills gaps left by relay restarts or dropped datagrams: with the sink set it
reads every 15 s by default and skips AIDs the sink already reported, so a row wakes a device once.
The watcher reads hub.db schemas 3 (hub 0.3.x) and 4 (hub 0.4.0); any other is refused (exit 3).

Rings (the feature `ring` of ANet Inbox 0.4.1). A phone registers, with `rings` in its registration,
the hashes `hex(SHA-256(T))` of its ring tokens, one per Inbox (at most 8 per device; two during a key
rotation); the answer lists `"features":["ring"]` and, in `rings_taken`, any hash another AID already
holds. The Inbox posts `{"v":1,"token":T,"body":<sealed>,"collapse":<c>}` to `POST /push/v1/ring`
(unsigned: the token admits the call, and only its hash is stored, in `<data-dir>/ring.db`, apart from
`push.db` so that 0.2 still opens the data directory). The relay answers 202 once APNs took one alert
push (`apns.RingPayload`: the sealed body, the collapse value, the generic localisation keys, the
default sound, time-sensitive, `mutable-content`, `content-available`; collapse id the collapse value;
expiry 4 h), 400 `bad_body`, `bad_token`, `bad_ring_body` or `bad_collapse`, 404 `unknown_ring`,
429 `rate_limited` with `Retry-After` (`--ring-rate` 20/s and `--ring-burst` 40 for all calls, apart
from the signed endpoints' limiter; `--ring-hash-burst` 10 then one per `--ring-hash-every` 10 s per
ring token; `--ring-device-hour` 60 per device), or 502 `apns_failed` (the Inbox retries). A ring
cancels the device's pending trailing wake and counts as its latest wake. Logs carry hashed values only.

Health. `GET /push/healthz`, which nginx serves to anyone, answers only `{"ok":bool}` (503 when not
ok). The full object (watcher, APNs, `sent`, `dead`, `dropped`, `events`, `version`, `features`,
`rings_accepted`, `rings_unknown`, `rings_limited`, `rings_refused`, `rings_failed`) is
`GET /internal/v1/health` on `--admin-socket`.

`deploy/` holds the systemd units, the nginx location and `install.sh` (nothing is deployed by this repository).
Needs Go 1.26 and the module cache for ANetCore v0.16.1 and modernc.org/sqlite v1.56.0 (the hub's versions).
