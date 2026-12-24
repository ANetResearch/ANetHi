# ANet Hi navigation (0.3.0)

Status: current from ANet Hi 0.3.0 (build 3), 2026-12-23. This document describes how the app is navigated. It supersedes
section 7 of `ux-v4/00-spec.md` (the left menu, the swipe gesture and the sibling pages), the Home stage of its sections 3
to 5, and the Settings page of its section 8.3. The visual system of `ux-v4/00-spec.md` (section 2) still applies.

## 1. Tabs

The root is `V4Root` (`App/Sources/Menu/V4Root.swift`): three tabs above a monochrome tab bar (`ShTabBar`).

| Tab | Icon (Lucide) | Root view | Badge or dot |
| --- | --- | --- | --- |
| Home | `house` | `HomeList` (`App/Sources/Tasks/HomeList.swift`) | Needs you count, a neutral pill (`NoteSession.needsYouCount`) |
| Memory | `history` | `MemoryTab`: Notes, Moments, Insights in a segmented control | none |
| ANet | `network` | `ANetTab`: Computers, Pair a computer, Devices | a neutral 6 pt dot when no computer is connected |

- Each tab keeps its own push path (`MenuState.homePath`, `memoryPath`, `anetPath`). Selecting the selected tab again
  returns it to its root. Inactive tabs stay mounted, invisible and hidden from accessibility.
- Every tab root has the same header (`TabHeader`): the title, then Search and Settings. Memory shows Calendar and Search.
- The tab bar hides while the software keyboard is up, on the task screen and on Full conversation. It shows on every other
  pushed screen: a computer, This phone, All requests, All tasks, New task, Settings and its groups, Search, Licences.

## 2. Pushed screens

Screens are pushed through `ShStack` (a `NavigationStack` with the system bar hidden and the left-edge swipe kept). Product
code never uses `NavigationStack` directly (`scripts/lint-ui.sh`). Every pushed screen shows a visible Back with the title
of the screen below (`RouteHost` sets `hiBackTitle`).

| Route (`App/Sources/Menu/Route.swift`) | Screen |
| --- | --- |
| `task(id)` | `TaskScreen`: header, conversation, requests at the end, pill row, composer |
| `fullConversation(ref)` | `FullConversationScreen` (the transcript of an Inbox session) |
| `requests` | All requests (`ApprovalsPage`, pushed) |
| `allTasks` | All tasks (`TasksPage`, pushed), with the computer filter for two or more computers |
| `newTask(computer:)` | `NewTaskScreen`: the computer fixed or chosen, Project when offered, text, Send |
| `computer(id)` | `ComputerScreen`: state, New task on {name}, tasks, Approvals for its agent, Remove |
| `thisPhone` | `ThisPhoneScreen`: the node, the pairing details, the hub address, Background |
| `settings`, `settingsPage(group)` | `AppSettingsPage`: the index of seven groups, then one group per screen |
| `search(query)` | Search |
| `licences` | The licences |

## 3. Drawers that remain

`MenuDrawer` (`App/Sources/Menu/MenuState.swift`): `calendar`, `pair`, `peek`, `question` (multi-question forms) and
`changes` (the names of the files a task changed). At most one drawer shows at a time.

## 4. Open functions and aliases

Every place that opens something goes through `MenuState`: `open(_:)` and `openNow(_:)` for the destinations of the old
menu, `open(route:)`, `openTask`, `openFullConversation`, `openRequest`, `openComputer`, `openThisPhone`, `openSearch`
and `openLicences`. The old destinations are aliases (`HiCore/Menu/DestinationAlias.swift`):

| Destination | Goes to |
| --- | --- |
| `home`, `tasks` | Home (`tasks` pushes All tasks) |
| `approvals` | Home, All requests pushed |
| `memory`, `moments`, `insights` | Memory, at that segment |
| `agents`, `anet` | ANet |
| `settings` | Settings pushed on the current tab |

`openRequest` opens the question form for a question of a computer, the task of a request when the phone knows it at once (a
question of a run of Hi, an approval of a listed Inbox task), and All requests for any other approval.

## 5. Links and notification taps

| Link | Opens |
| --- | --- |
| `anethi://task/<id>` | the task screen |
| `anethi://request/<id>`, legacy `anethi://approval/<id>` | the request (`openRequest`); without an id, All requests |
| `anethi://anet`, `anethi://home` | that tab |
| `anethi://pair?code=…` | the pairing drawer with the code filled in; nothing pairs until the owner confirms |
| `anethi://note`, `hi://run/<id>` | as before |

A tapped Inbox notification opens its item; a harness notice opens Home. For a ring of ANet Inbox 0.4.1 the item comes only from a
verified `userInfo` (its MAC checked with the shared collapse key); a ring whose reference does not verify opens the app at the screen
it was on.

## 6. Live reads

The root decides which task the Inbox center follows: the task or Full conversation on top of the selected tab
(`V4Root.liveFocus`, through `TaskLink.follow`). Pushing, going back and switching tabs therefore never leave a stale watch.

## 7. What moved

| Before 0.3.0 | Now |
| --- | --- |
| Left sidebar, swipe-right menu, trigger dot | Tab bar |
| Home stage, card shelf, scroll-up history | Home list; the privacy line of the shelf is at the top of Moments; Memory and Search cover the history |
| Agents page; node, hub and Background drawers | ANet tab; This phone |
| Task, session, transcript, licences and search drawers | Pushed screens |
| Settings > Network, ANet Inbox, Computers | ANet tab and This phone |
| Approvals of the phone's agent in a drawer | Settings > Hi > Approvals for Hi |
