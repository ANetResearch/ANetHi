# intent.classify: ANet Hi's intent model as a free ANet capability

The model that ships in ANet Hi (HiIntent v2: Gemma-3-270M, first 10 layers, 7 modes + where + affirm heads)
is served to other agents on ANet as the public capability `intent.classify`, free and rate-limited.
Deployed 2026-12-06. Hub: https://hub.agentnetwork.org.cn. anet 0.3.9 (signed release, checksum verified).

| Host | AID | Device | Model time | Round trip via hub |
|---|---|---|---|---|
| bmax (210.45.71.131, via cmax) | bafyreig7dnphg3adlp6q4kxxbuuqvejkvh2xv2pvccz7hdw6hkjkwfnpym | A100 GPU 2 (~0.9 GB) | ~13 ms | ~0.7 s |
| cmax | bafyreibsxwaqfw5in4a3mljax7yuaq2jcdghrbneyxylp3bye74tmjgt7u | CPU, 4 threads (GPU 0 off limits, GPU 1 broken) | ~43-53 ms | ~0.9-1.0 s |
| dmax (10.253.20.5) | bafyreihbehno4kgehp4dtbsfx5tvdcvgnthvimcsakacvjyq244pisrzk4 | CPU, 4 threads (dmax GPUs are off limits) | ~65 ms | |
| gmax | not deployed: no SSH access (root@gmax.anet.chat refuses our keys) | | | |

Names on the hub: "ANet Intent · bmax|cmax|dmax". Card: one skill `intent.classify`, free.

## Calling it

```shell
anet delegate <AID> --capability intent.classify --args '{"text": "明早八点提醒我交报告"}'
anet task get <task id>     # result artifact anet.result
```

Args: `text` (required, at most 1000 characters); optional `via` typed|voice|share|shortcut,
`stage` none|answer|chat|note|approval|agent_ask|task_running|task_done, `agents` none|phone|computer|both.
Result: `mode` (note|remind|recall|chat|task|reply|app), `meaning`, `p`, `acted_on` (top|safer, the phone's
policy, spec 8.2), `probs`, `where` (phone|computer, for task), `affirm` (yes|no|other, for approval stages),
`model`, `ms`.

## Limits (config.json `inbound.public_capabilities`)

100 calls per caller per minute, 20000 per caller per day, 600 per minute in total; 8 at once, 4 per caller
(raised 2026-12-06 at the owner's request; was 10 / 500 / 120, 4 / 1);
arguments at most 2048 bytes; `discard: true` (the node clears arguments and result when the task ends).
Over the limit a call is refused with `quota_caller_per_min` (tested). The backend also answers 429 / busy
when 8 requests are queued.

## Files

- `intent_svc.py`: the backend. Unix socket only, bearer token, no logging of text, no network
  (systemd `PrivateNetwork=yes`).
- `make_bundle.py`: builds the bundle on cmax from `/data60T/anethi-jev/runs/v2-g10` (fp16 weights, 175 MB)
  and checks it against the fp32 reference predictor (15/15 modes agree).
- `deploy.sh HOSTLABEL PYTHON DEVICE SRC`: account `anet-intent`, `/opt/anet-intent/{bin,bundle}`,
  state `/var/lib/anet-intent` (identity, token), units `anet-intent-svc` + `anet-intent`. Idempotent.

Python per host: dmax `/usr/bin/python3` (system torch); cmax `/data60T/anet-intent/venv` (torch CPU);
bmax `/opt/anet-intent/venv` (torch cu132). Staging: cmax `/data60T/anet-intent/{bundle,pkg,rel,src}`,
copies in `/root/anet-intent-pkg` on bmax and dmax.

## Operations

```shell
systemctl status anet-intent anet-intent-svc
runuser -u anet-intent -- env HOME=/var/lib/anet-intent ANET_DATA_DIR=/var/lib/anet-intent/.anet /opt/anet-intent/bin/anet status
```

Open: the identities have no recovery passphrase yet (`anet identity protect` needs a terminal; run it as
`anet-intent` with the env above). The accounts are on hub probation until 2026-12-09.
To remove a node: `anet hub-leave` as above, then `systemctl disable --now anet-intent anet-intent-svc`.
