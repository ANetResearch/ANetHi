# Requests from WP-C

Written by the requester, applied by the owner of the target file; append-only.
Format: `- [open|done] <date> <what> - <why> (<file>)`.

- [open] 2026-12-03 Add `DrainMailboxIntent` to `HiShortcuts.appShortcuts` (phrases "Check ANet mailbox with \(.applicationName)", shortTitle "Check ANet mailbox"). - `HiIntents.swift` is owned by nobody in 8.x; the intent works in Shortcuts without it but is not offered as an App Shortcut. (App/Sources/Intents/HiIntents.swift)
- [open] 2026-12-03 BG task registration needs `harness.enabled` at launch (registering after launch finishes raises an exception), so toggling the switch takes effect for background tasks at the next launch; C2 UI should say so or ask for a relaunch. (BackgroundDrawer, C2)
