# PR notes from WP-C (input for pr-body.md)

## What WP-C ships
- Resident runtime (C1): `HarnessRuntime`, wake sources, `PollLoop`, BG refresh and processing handlers, continued runs, `DrainMailboxIntent`, local notifications with generic text only.
- App wiring (C3): `HarnessHost.assembly` is the real thing: `ANetHiBridge.makeNode` (node, outbound client) and `HarnessKernel` (built on first use through `LazyKernelEngine`, because its host is the `CommandHub`, which needs the client, which needs the node). Release builds ship it, `harness.enabled` defaults to false and nothing is built, registered or scheduled until the owner turns on "Reach this phone from my computer" in Settings > Network.
- Node surfaces (C2): Agents "This phone" row, Node drawer (address, hub, last check, keys, paired computers, card QR, the two commands, forget hub), Hub drawer, Background drawer (honest copy of 4.4), Settings > Network rows, the Pair drawer (paste or scan, one confirmation with device auth for the first peer, waiting step with commands and the hello probe states), Tasks "From <agent>" rows, delivery lines, menu pairing row.

## Meaning of "paired" in the UI
`ANetClient.isPaired` is true only when a computer has accepted the phone (hello answered, or a message arrived from it). A computer that was added but has not accepted yet keeps tasks QUEUED (P9) and the menu says "Waiting for your computer". The runtime still polls in that state.

## Evidence
See the WP-C C2/C3 report: unit tests, harness-selftest against the real kernel with a faux model, an end-to-end run against the local rig (simulator app pairs with the Go node, one task each way), screenshots under artifacts/harness/{428,375,e2e}.

## Known limits (for the PR body)
- BackgroundTasks handlers register at launch only: turning the switch on gives background checks after the next launch.
- The device smoke tests (9.2) and the `chat.anet.hi.run.*` wildcard check are device-only and not done.
- Held new-sender approvals and answers to `ask` parks have no live path yet (requests-c.md).
- The faux model transport and the E2E driver are DEBUG-only.
