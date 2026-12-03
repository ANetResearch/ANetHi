# anet-push

The ANet Hi push relay: tells Apple to wake a phone when mail arrives for its AID, and carries no content.
Design, privacy argument, API, owner setup and verification log: `docs/design/harness/18-push-and-continuation.md`.

```
go test -race ./...                 # unit tests, all packages
scripts/e2e.sh                      # real local hub 0.3.3 + two nodes + fake APNs (own rig dir and port)
CGO_ENABLED=0 go build -trimpath -o anet-push ./cmd/anet-push
anet-push serve --apns-dry-run --listen 127.0.0.1:8099 --data-dir /tmp/push --hub-db /path/to/hub.db
anet-push hubtap --hub-db /path/to/hub.db --socket /tmp/tap.sock       # read-only mailbox tap
anet-push check --hub-db /path/to/hub.db                               # exit 3 on an unknown schema
anet-push sendtest --apns-key-file AuthKey_X.p8 --apns-key-id X --token HEX --env sandbox
```

`deploy/` holds the systemd units, the nginx location and `install.sh` (nothing is deployed by this repository).
Needs Go 1.26 and the module cache for ANetCore v0.16.1 and modernc.org/sqlite v1.56.0 (the hub's versions).
