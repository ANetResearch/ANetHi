# anet-push

The ANet Hi push relay: tells Apple to wake a phone when mail arrives for its AID, and carries no content.
Design, privacy argument, API, owner setup and verification log: `docs/design/harness/18-push-and-continuation.md`.

```
go test -race ./...                 # unit tests, all packages
scripts/e2e.sh                      # real local hub 0.4.0 (event sink) + two nodes + fake APNs (own rig dir and port)
CGO_ENABLED=0 go build -trimpath -o anet-push ./cmd/anet-push
anet-push serve --apns-dry-run --listen 127.0.0.1:8099 --data-dir /tmp/push --hub-db /path/to/hub.db
anet-push serve --apns-dry-run --mailbox-events unix:///tmp/events.sock --tap-socket /tmp/tap.sock   # hub 0.4.0 event sink
anet-push hubtap --hub-db /path/to/hub.db --socket /tmp/tap.sock       # read-only mailbox tap
anet-push check --hub-db /path/to/hub.db                               # exit 3 on an unknown schema
anet-push sendtest --apns-key-file AuthKey_X.p8 --apns-key-id X --token HEX --env sandbox
```

Wake sources. With hub 0.4.0 the hub sends one datagram `{"aid":"<AID>"}` per queued row to the
socket given by `anet-hub --mailbox-events` (connectivity v2 section 3.1.9). `--mailbox-events`
makes anet-push bind that socket (mode `--mailbox-events-mode`, default 0660; the hub's user needs
write permission, for example through `SupplementaryGroups=anet-push` in the hub unit) and wake
devices as each datagram arrives. A datagram that is not exactly that form is dropped and counted
(`events.refused` on `/push/healthz`). The mailbox watcher (`--hub-db` or `--tap-socket`) stays as
the reconciliation that fills gaps left by relay restarts or dropped datagrams: with the sink set it
reads every 15 s by default and skips AIDs the sink already reported, so a row wakes a device once.
The watcher reads hub.db schemas 3 (hub 0.3.x) and 4 (hub 0.4.0); any other is refused (exit 3).

`deploy/` holds the systemd units, the nginx location and `install.sh` (nothing is deployed by this repository).
Needs Go 1.26 and the module cache for ANetCore v0.16.1 and modernc.org/sqlite v1.56.0 (the hub's versions).
