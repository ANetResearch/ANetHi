# ANet Hi UX v4, Concept A: "Without Thought" (behaviour first)

Status: concept v1 | Date: 2026-12-02 | Docs only, no code changed
Angle: design from habitual behaviour. Swipe right opens the left menu. The mic is where the thumb rests. The next action is always the obvious one. No instructions: the object shows how to use it. Focus is created by affordance and motion, not by deleting things.

Master: **Naoto Fukasawa** (primary), **Kenya Hara** (secondary, for the margin around the task), Yugo Nakamura (motion supplement only). See `01-master.md`. Fukasawa source claims are VERIFIED or INFERRED as marked there; where this document leans on an INFERRED reading it says so ("[inf]"). I cite master principles by name, not by P-number, because this concept is written to stand alone; map them to P1-P14 when the three concepts are merged.

Master principles used (short names):
- **FW1 Without Thought**: design that dissolves into the act; the body already knows what to do (Fukasawa, "Design Dissolving in Behavior").
- **FW2 Affordance from the surroundings**: the environment, not a label, tells you what the object is for; shape and position are the instruction.
- **FW3 Just Right (ちょうどいい)**: not the maximum, not the minimum; the amount that feels natural. No decoration that has no job.
- **FW4 Super Normal**: the result of a thousand sensible decisions looks ordinary; reject novelty for its own sake [inf for the exact quote].
- **FW5 Wall-mounted CD player**: the pull cord is the only control and it is where the hand reaches; the action itself is the feedback (the spinning disc, the sound).
- **KH1 Emptiness (空)**: whitespace is not absence, it is a vessel that receives the user's intent [inf, secondary sources].
- **KH2 Re-design / making the familiar unfamiliar**: use ordinary things with full attention [inf].
- **YN1 Motion with a cause**: movement exists only to show what changed (Nakamura, supplement).

---

## 1. Core idea and principles

### 1.1 Core idea

Hi is a **wall-mounted CD player for your memory**: one thing in the middle of the wall (the current sentence), one cord to pull (the mic under your thumb), and everything else lives behind a gesture your hand already knows (swipe right for the menu). Nothing is removed that you might need; things are **placed where the hand expects them** and **quiet until relevant**. The screen shows one primary, one secondary, and a hint of the past. The rest is one natural gesture away, never a menu you have to read.

Focus comes from three behaviours, not from deletion:
1. **Position**: the thumb zone owns the verbs (mic, send, attach). The eye zone owns the one sentence that matters now.
2. **Weight**: exactly three visual weights (primary ink 100%, secondary muted-foreground, tertiary hairline/placeholder). Anything that is not primary is, by construction, quieter.
3. **Motion with a cause**: when you act, the thing you acted on moves (the mic becomes the stop, the draft becomes a turn, the answer streams in). Nothing moves on its own except waiting states and the recording dot.

### 1.2 Seven testable principles

| # | Principle | Master link | Test (pass/fail, device) |
| --- | --- | --- | --- |
| A1 | **Swipe right from anywhere in the left 40% of the screen opens the left menu; swipe left closes it.** No handle, no hint text. The menu also has a trigger button in the top-left. | FW1, FW2 | 5 first-time users on a fresh install open the menu within 10 s with no help; 0 pick swipe-left. |
| A2 | **The mic sits exactly where the right thumb rests (bottom-right, 56 pt, 16 pt from the edge, above the home indicator).** The primary action of the app is a thumb press, not a navigation. | FW5 (the cord is where the hand reaches), FW1 | Thumb reach test on iPhone 13 Pro Max: mic reachable one-handed with no grip change; measured at 100% of 10 users. |
| A3 | **One verb per moment.** The composer shows exactly one primary round button: mic when empty, send when there is text, stop when recording, stop-generating when asking. It morphs in place; it never moves. | FW1, FW5 | The primary button's centre point is identical (+/-0 pt) across the four states (snapshot test). |
| A4 | **Three tiers of history, one tier of focus.** Now (full size), Just before (secondary, muted, 1 exchange), Earlier (one summary row, tap to expand). Everything older is in Memory, reached by the menu or by pulling down on the thread. | FW3, KH1 | Home screen at rest contains at most 1 focus block + 1 secondary block + 1 summary row; counted by snapshot. |
| A5 | **The state is the label.** No instructions, no "tap to speak". The mic is a mic; recording turns the dot red and the transcript starts writing itself. Empty fields show a sentence of Hi speech, not a caption. | FW2, FW1 | Zero tooltips/tutorial overlays in code; first-run test has no "how to" text beyond the greeting. |
| A6 | **Quiet failure.** Offline, unpaired, not allowed, key missing: one muted line in Hi's voice with one `Button` to fix it; no red banners. Queued work is shown as queued, never "sent". | FW3, FW4 | Every failure state has exactly 1 sentence + at most 1 action (copy lint). |
| A7 | **Motion has a cause and a duration from the table.** Every animation is triggered by a user act or a data change and maps to a transitions.dev token; Reduce Motion degrades to instant or 150 ms fade. | YN1, FW3 | Grep: every `.animation`/`withAnimation` goes through `Motion`; Reduce Motion run has zero movement longer than 150 ms. |
| A8 | **Citations are footnotes, not furniture.** A small numbered mark in the sentence; one quiet "3 sources" line under the answer; details only on touch. | FW3, KH1 | Answer with 3 sources adds at most 1 line (24 pt) below the answer at rest. |

---

## 2. Home screen (428 x 926 pt)

### 2.1 Layout (safe area on 13 Pro Max: top inset 47 pt, bottom inset 34 pt)

Vertical zones, top to bottom (content width 428 - 2 x 20 = 388 pt; gutter 20 pt):

| Zone | y range (pt) | Height | Content |
| --- | --- | --- | --- |
| Status bar / notch | 0 to 47 | 47 | system |
| Top bar | 47 to 95 | 48 | Left: `SidebarTrigger` (Button ghost icon-sm, 36 x 36 in a 44 pt hit area, icon `panel-left`). Centre: empty. Right: connection `ShDot`-less status text only when relevant (see states), else empty. No title. |
| Thread (scroll) | 95 to 702 | about 607 | Conversation, bottom-anchored (content gravity bottom, newest at the bottom, like Pi). |
| Composer | 702 to 892 | 190 max, 112 rest | `InputGroup` with `Textarea` + addons (see 2.3). |
| Home indicator | 892 to 926 | 34 | system |

At rest the composer is a **single row, 56 pt tall**, sitting at y 802 to 858 (bottom edge 34 pt above the screen bottom including inset; 24 pt gap to indicator zone is provided by the 34 pt inset). The thread then spans 95 to 790. A **hint of the past** is always visible at the top of the thread: the secondary block begins at about y 200 so the upper third is calm negative space (Kenya Hara emptiness, KH1) rather than a blank hole; it is the focus block that is anchored low, near the thumb.

### 2.2 Type scale (Geist, Geist Mono; no Geist 800 in bundle)

| Role | Font | Size / leading | Weight | Colour | Use |
| --- | --- | --- | --- | --- | --- |
| Hero (Hi's current line) | Geist | 34 / 40 | 600 | foreground | Greeting, the answer's first sentence region when short (<= 60 chars), approval question |
| Answer body | Geist | 22 / 32 | 400 | foreground | Ask answers, Hi replies (big conversational text, Pi-like). Tracking -0.01em |
| Your words (user turn) | Geist | 22 / 32 | 400 | mutedForeground (#737373 light, #A3A3A3 dark) | The user's own text; **always quieter than Hi's** (fixes v3 inversion) |
| Secondary block | Geist | 17 / 26 | 400 | mutedForeground | Just-before tier (both turns) |
| Footnote / meta | Geist | 13 / 18 | 500 | mutedForeground | "3 sources", privacy line, relative time |
| Caption mono | Geist Mono | 11 / 14 | 500, +0.08em, ALL CAPS | mutedForeground | Source line (lieflat four-piece source style), day markers |
| Composer text | Geist | 20 / 28 | 400 | foreground | Typing |
| Button text | Geist | 14 / 20 | 500 | per shadcn | shadcn Button default size text-sm |
| Citation mark | Geist Mono | 11 / 11 | 600 | foreground | superscript `Badge` |

Dynamic Type: all sizes scale with `.dynamicTypeSize` up to `.accessibility2`; at AX3+ the secondary tier hides and the hero line becomes the only block. Only three foreground values are used for text: foreground, mutedForeground, and a placeholder (neutral-400). No other greys.

### 2.3 Composer anatomy (shadcn `InputGroup`)

`ShInputGroup` (rounded-xl 14, 1 pt `border`, `shadow-xs`, focus ring 3 pt `ring/50`):
- inline-start addon: `Button` ghost icon-lg (44) with `plus`, opens `ShDropdownMenu` (attach), plus-menu morph (transitions.dev 20).
- body: `Textarea` (1 line at rest, grows to 6 lines then scrolls). Placeholder is Hi's own words, rotating by context ("Tell me something to keep." first run; "What's on your mind?" returning; "Ask about anything you've kept." when memory has at least 5 notes).
- inline-end addon: one primary round `Button` (variant default, size icon-lg, pill) = **the Mic/Send/Stop button**, 56 pt diameter in recording, 44 pt at rest with 56 pt hit target. Morphicons: `mic` <-> `arrow-up` <-> `square`.
- Intent suggestions (what Hi thinks you might do) are **not shown at rest**; they appear only after the first keystroke as at most 2 `Button` outline sm chips above the field (e.g. "Ask", "Keep"). Default action on send is inferred (question mark or interrogative = Ask; otherwise Keep), so chips only exist to override. (FW1: the next action is the obvious one.)

### 2.4 What Hi says and the screen in each state

Hi's line is the hero. It uses present tense, 1 sentence, no emoji, no exclamation.

| State | Thread | Composer | Top-right |
| --- | --- | --- | --- |
| **First run** | One hero line: "Hi. Tell me something worth keeping." under it, Geist 17 muted: "It stays on this phone." Texts-reveal (18) on appear. No tour. | Placeholder "Say it or type it." Mic button pulses its ring once (one-shot, not looping) after 1.2 s, using the recording-dot-free `Motion.fast` ring. | empty |
| **Returning (nothing happening)** | Time-aware greeting hero (GreetingPolicy): "Good evening." Secondary: 1 line of the last thing kept, 17 muted ("Kept at 21:04: dentist on Friday"). Summary row "Earlier today: 6 notes". | Placeholder "What's on your mind?" | empty |
| **Mid-conversation** | Tier Now = Hi's latest line (hero or answer), Tier Just-before = your preceding turn at 22 muted, plus the prior Hi answer collapsed to its first line at 17 muted; "Earlier" row above. | Idle composer | empty |
| **Waiting approval** | Approval `Card` is the Now block (section 4.4). Everything else steps back to secondary. | Composer remains but dimmed to 60% and **non-focused** (it does not steal the keyboard) | Pending badge on the trigger (`SidebarMenuBadge`-style dot, unread red allowed) |
| **Offline** | Thread unchanged. Hi's reply to a new Ask: "I can't reach the model right now. I kept your question and will ask when you're back." Keep still works fully (memory is local). | Send morphs `arrow-up` to `clock` hint only for Ask | Right side: `Badge` outline with `cloud-off` icon and "Offline" |
| **Unpaired (no agent link)** | Capturing and Asking work. A command ("send this to Mac") yields: "Queued. It goes out once an agent is paired." with a `Button` outline sm "Pair" | normal | `Badge` secondary "Not paired" only after the user tries a command; never at rest |

First-run and unpaired states never show red. A queued task is a muted `Item` with `circle-dashed` icon; the word "sent" is only ever used after a transport ack (existing CommandHub rule).

---

## 3. History policy

Default home target: **one focus, one secondary (max 2 entries), one Earlier row**. Completed work takes at most one line. Full history is in Memory.

Levels and exact rendering:

| Level | Rendering |
| --- | --- |
| **Primary (Now)** | Hero 34/600 or answer 22/32 foreground; full width; Texts reveal on arrival; actions as inline `Button` ghost icon-sm row below (copy, share, more) that is **visible only while it is the Now block and the user has paused >= 1.5 s or tapped it**. |
| **Secondary (Just before)** | 17/26 muted, max 3 lines then fade-out gradient (mask), no actions, tap promotes it (expands inline with Accordion 21). |
| **Collapsed (Earlier)** | One `Item size=xs` row, full width: `ItemMedia icon` `history`, `ItemTitle` "Earlier today", `ItemDescription` "6 notes, 2 questions", chevron `chevron-right` morph to `chevron-down`. Tap = Accordion expands the list of one-line `Item size=xs` rows (max 8, then "Open in Memory"). |
| **Hidden** | Not rendered in Thread. Always reachable in Memory (menu > Memory) and by **pull-down past top** of the thread ("Pull for earlier", overscroll reveals the Earlier row's list; releases into Memory when pulled 80 pt more). |

Item kind table:

| Item kind | Level | Exact rendering |
| --- | --- | --- |
| Greeting / Hi hero line | Primary while newest, then Hidden | Hero 34/600. Greeting is dropped once any note exists today. |
| Acknowledgement ("Kept.") | Secondary 4 s, then folded into the Kept note row | Inline 17 muted check line with `check` morph; replaced by the note's one-line summary after 4 s (never a 34 pt hero) |
| Your text note (just kept) | Secondary | 22 muted, 3 lines max |
| Voice note (just kept) | Secondary | Transcript text 22 muted + mono caption "0:42" (duration shown once, not twice) |
| Voice note (older today) | Collapsed | `Item xs` with `mic` icon, first 40 chars, mono time |
| Screenshot / photo (just kept) | Secondary | Thumbnail 96 x 96 `rounded-md` + caption line |
| Screenshot / photo (older) | Collapsed | `Item xs`, `image` icon, thumbnail 24 pt |
| Show & Tell | Secondary then Collapsed | `Item sm` with 2 thumbs max + transcript line |
| Shared item / link / paste | Secondary then Collapsed | `Item xs`, `link` icon, host name |
| Your question (Ask) | Secondary once answered | 22 muted above the answer; not repeated in the Earlier row separately |
| Ask answer (latest) | **Primary** | Answer 22/32 with citation marks (section 5) |
| Ask answer (previous) | Secondary (first line) then Collapsed | 17 muted, first sentence, "3 sources" retained as meta |
| Streaming answer | Primary | Streaming text 30; the question moves to secondary the moment streaming starts |
| Ask failure / offline | Primary (one line) | One sentence + one `Button` (retry); replaced when it succeeds |
| Privacy line (what was sent) | Meta under answer; **hidden detail** | `Badge` outline "Private" + `shield-check` icon; detail in Collapsible table |
| Live transcript (recording) | Primary | 22/32 foreground, last word shimmer (15) |
| Recording indicator | Primary | Red recording dot (brand red allowed) + mono timer in composer |
| Approval pending (low risk) | Primary | Approval `Card` (section 4.4) |
| Approval pending (high risk) | Primary | Same card; single place (no second black bar; v3 duplicate removed) |
| Approval resolved | Secondary 4 s then Collapsed | `Item xs` "Approved: send report" with `check` |
| Approval expired | Collapsed | `Badge` secondary "Expired" in an `Item xs`; no action |
| Task draft | Primary until sent/discarded | `Item outline` with `circle-dashed` + Send/Discard `Button`s |
| Task queued | Secondary then Collapsed; count in menu | `Item xs` `circle-dashed`, "Queued, waits for pairing" |
| Task running | Secondary (one line, live) | `Item xs`, spinner morph, last step text with 28 Thinking states; steps hidden behind chevron |
| Task done | Collapsed after 4 s | One line with `circle-check` (Success check 10) |
| Task failed | Secondary until acknowledged | `Item xs` `circle-alert` muted + one "Retry" button |
| Task steps | Hidden | In the task page (menu > Tasks) as a Timeline |
| Day marker | Collapsed only | Mono 11 caps label inside the expanded Earlier list; never on the focus screen |
| System / language-change notice | Hidden | Toast (22), auto-dismiss 2.4 s |
| Permission prompts / errors | Primary (one line) | Quiet failure pattern (A6) |
| Pairing events | Hidden | Toast; history in Settings > Agents |
| Debug / fixtures | Hidden | Developer menu only |
| Trust change | Hidden | Toast + visible in Agents |
| Deleted item placeholder | Hidden | "Removed" shown only inside citations that pointed to it |
| Memory stats / digests | Hidden | Menu > Memory header charts |

Rules: (1) A new Now block demotes the old Now to Secondary in the same transition (Card resize 01); (2) Secondary items older than 1 exchange demote to Collapsed after 30 s of idle or when the next Now arrives, whichever comes first; (3) the Earlier row summarises by kind counts, never by text; (4) nothing is deleted from Memory by demotion.

---

## 4. The current task: how the screen changes

Principle: the task is made central by (a) enlarging and darkening it, (b) everything else dropping to muted and shrinking by one tier, (c) the thumb zone showing only the relevant verb. Nothing flashes. The same four-part pattern for each state: **what grows, what quiets, what the thumb sees, how it returns to rest**.

### 4.1 Typing
- Grows: composer from 1 to up to 6 lines (`Card resize 01`, 300 ms smooth-out); text 20/28.
- Quiets: thread opacity 0.45 (not removed) after first character, duration 150 ms; Earlier row hides; secondary block stays.
- Thumb: mic morphs `mic` to `arrow-up` (icon morph, snappy). Chips (max 2) appear above field (Texts reveal 18).
- Return: on send, text flies up 12 pt with blur 2 (Input clear dissolve 13) as the new turn is Texts-revealed; composer collapses to one line; thread returns to full opacity.

### 4.2 Recording (live transcript)
- Press and hold the mic (existing MicGesture) or tap to toggle; the left menu gesture is locked while holding (pager lock reused).
- Grows: transcript block takes the Now position, 22/32 foreground, words appear with Streaming text 30 (60 ms gap, 350 ms fade, blur 1); last word Shimmer 15. A lieflat **barcode level** (hairline ticks, 0.6 pt, ink 0.9) lies on the composer top border, 24 pt tall.
- Quiets: thread to 0.3 opacity, top bar trigger and everything non-essential opacity 0.3; keyboard is not shown.
- Thumb: mic morphs `mic` to `square` (stop); red recording dot (brand red) with pulse (14: 1000 ms, min 0.5) beside the mono timer "0:12".
- Return: release/stop: transcript is the new voice turn; icon morphs `square` to `check` for 800 ms then back to `mic`; transcript block demotes to Secondary with the "Kept" line (4 s) as above.

### 4.3 Asking (streaming answer)
- Question moves to Secondary immediately (22 to 17, 250 ms smooth-out).
- Waiting before first token: one line "Searching your notes", then "Reading 3 notes" (counts from the retrieval step), then "Writing" using Thinking states 28 + Shimmer 15; hold 2000 ms, swap 150 + 50 gap. Reduce Motion: static "Thinking".
- Streaming answer fills the Now block at 22/32; citation marks appear as their sentence completes (they pop in at 0.9 scale with 150 ms; no layout shift: marks reserve width).
- Thumb: send button morphs `arrow-up` to `square` (stop generating) during stream.
- Return: stream ends; answer holds; meta line fades in below (sources + privacy, 18 reveal). Composer rests.

### 4.4 Deciding an approval
- The approval `Card` becomes the Now block; composer dims to 60% and drops focus; mic stays reachable but the approve action replaces the thumb verb: the **round primary button becomes "Approve"** (the same 56 pt round, morph `mic` to `check`), and the Deny is a `Button` ghost sm at the card's left. This is the same thumb position as mic (FW5).
- Card anatomy (`ShCard` outline): `CardHeader` title "Send the Friday summary to your Mac?" (hero 28/34, 600), `CardDescription` 15 muted "Agent: Mac mini, trust T1", `Badge outline` risk label; `CardContent`: one `Item xs` line describing the action and a "Details" `Collapsible`; `CardFooter`: `Button ghost` Deny, `Button default` Approve. High risk: Approve is hold-to-confirm 1.2 s with a ring `Progress` (existing `HiHoldToConfirm` gesture; shadcn chrome); a secondary `AlertDialog` is only for destructive-and-irreversible actions.
- Return: decision morphs the card to an `Item xs` "Approved" (card resize 01 + success check 10), then Collapsed after 4 s. Composer restores focus-ability.

### 4.5 Returning to rest
Rule: **rest is a single state**: Now = last Hi line, Secondary = last user turn, Earlier row. The user never needs to dismiss something; each focus mode ends itself on the user's natural completion act (release, send, tap approve), and the rest layout is recomputed from ThreadTiers (kept from v3).

---

## 5. Ask answers and citations

### 5.1 Design (what makes it beautiful)

1. **Footnote marks** instead of `[n]`: after the cited clause, a superscript `Badge` (variant outline, 11 pt Geist Mono 600, `rounded-sm` 6 pt per sm radius, height 16, min width 16, px-1, 1 pt `border`, bg `muted/60`, baseline shifted up 5 pt). Tapping one opens a **shadcn HoverCard-equivalent** (`ShHoverCard`, on touch = tap/hold popover) with a compact preview. Marks never wrap alone to a new line (kept with the preceding word).
2. **One quiet source line** under the answer, replacing the old bare `[1] [2]` row and caption links:
   `[quote icon]  3 sources  ·  Private  [chevron]` in 13/18 Geist 500 muted; the `3 sources` text is a `Button` ghost sm trigger of a `Collapsible`; "Private" is a `Badge` outline with `shield-check`.
3. **Source list** (Collapsible content, Accordion 21): an `ItemGroup` of `Item size=sm variant=outline`, each with: `ItemMedia variant=image` (thumbnail 40 x 40 `rounded-sm`, or kind icon in a `size-10 rounded-md border bg-muted` square for non-image), an index square `1` (mono), `ItemTitle` (first line of the note, 15/500, 1 line), `ItemDescription` (snippet with the matched words in foreground, 13 muted, 2 lines clamp), `ItemActions` showing a mono date "NOV 28" and a 5-tick relevance micro gauge (lieflat F11 mini; ticks in neutral ladder) as data, not decoration.
4. **Preview** (marks and rows): `Drawer` (bottom, native detent medium) `Card`-style: `Badge` kind ("Voice note"), mono date, blockquote (shadcn typography `border-l-2 pl-4`, 17/26) with the matched phrase emphasized (foreground, 600) and the rest muted, `Separator`, footer `Button outline` "Open note" and `Button ghost` "Copy". Deleted source: `Empty` mini "This note was removed".
5. **Privacy line** is a `Badge`, not prose. Detail (on tap): `Collapsible` with a lieflat-skinned `ShTable`: columns Field | Sent as | (mono), max 3 columns, e.g. `Maya Chen | [PERSON_1]`, plus caption (source line, mono caps) "SENT TO DEEPSEEK · 2 REPLACED · 1 BLOCKED". The blocked count (stored but never shown in v3) is shown here.

### 5.2 Wireframes

Collapsed (rest state):
```
 Your dentist is booked for Friday at 9:30,¹ and you
 wanted to ask about the invoice.²

 [ quote ] 2 sources  ·  [ shield-check Private ]  [ v ]
```
Expanded:
```
 [ quote ] 2 sources  ·  [ Private ]            [ ^ ]
 ┌────────────────────────────────────────────────┐
 │ [img]  1  Dentist Friday 9:30         NOV 28   │
 │ [40]      ...booked Friday at **9:30**, bring  │
 │           the insurance card...      ▮▮▮▮▯     │
 ├────────────────────────────────────────────────┤
 │ [mic]  2  Ask about the invoice       NOV 30   │
 │ [40]      ...need to **ask about the invoice** │
 │           before the end of month... ▮▮▮▯▯     │
 └────────────────────────────────────────────────┘
 PRIVATE · NOTHING LEFT THIS PHONE EXCEPT 2 REPLACED FIELDS
```
Source preview (Drawer, medium detent):
```
 ───── (handle 100x8 muted)
 [Voice note]                         NOV 28 · 21:04
 │ Booked the dentist for **Friday at 9:30**.
 │ Bring the insurance card.
 ─────────────────────────────────────────────
 [ Open note ]                         [ Copy ]
```

Data needs (all already in engine except 2): note text and thumbnails via `vault.get`; **new**: per-sentence-to-citation mapping (can start as "marks at end of paragraph" if absent) and a relevance score from retrieval (optional; hide the gauge if absent).

---

## 6. The left menu (swipe right)

Master link: FW1 (the body already swipes right), FW2 (the content slides from where the menu lives, so its position explains itself).

### 6.1 Gesture spec
- **Region**: a rightward pan beginning anywhere in the left 40% of the screen (x <= 171 pt) when the thread is at rest; also from the left edge 24 pt in all states. This widens the target (thumb-friendly) beyond the thin edge zone (Fukasawa: the hand does not aim).
- **Activation**: horizontal travel >= 10 pt and |dx| > 1.5 x |dy|; otherwise vertical scrolling wins.
- **Tracking**: 1:1 finger following; drawer translateX = -288 + dx (clamped 0..288); scrim `black/50 x progress`; thread parallax +16 pt at full open (overlay model; thread does not re-layout). Trigger icon morphs `panel-left` to `panel-left-close` by `MorphIconFrame(progress)`.
- **Commit**: progress > 0.35 or velocity > 400 pt/s opens; same thresholds closing. Release spring is `Motion.snappy` seeded with release velocity (no overshoot on close).
- **Rubber band**: dragging past 288 pt resists at 0.3; dragging left when closed gives a 6 pt rubber-band only (so users learn direction).
- **Haptic**: light impact at commit threshold crossing (once per gesture), none on close.
- **Close**: swipe left anywhere, tap scrim, tap an item (after navigation begins), or the trigger.
- **Locks**: gesture disabled while recording (mic hold lock), while composer is focused with an active text selection, while the HoldWord or hold-to-confirm is pressed, and when a horizontal-scroll chart/table has touch (those own their pan; the drawer then opens only from the 24 pt edge).
- **Conflicts**: no navigation stack at root, so the system back swipe does not apply. Pushed pages (Memory day, Settings subpages) use iOS swipe-back for the left edge (kept via `SwipeBackEnabler`) and the drawer is not available there; the page has a back `Button` ghost `chevron-left` instead. Control Center/home indicator start outside the zone. Text selection loupe: drawer pan is delayed 120 ms if the touch started on selected text.

### 6.2 Sidebar anatomy (shadcn Sidebar, mobile = Sheet side left)
Width 288 pt (18 rem), `bg-sidebar` (#FAFAFA / #171717), right border `sidebar-border`, shadow-lg, item hit height 44 pt (visual h-8).

```
┌──────────────────────────┐
│ [smiley]  Hi        [+]  │  SidebarHeader: logo (brand red allowed), "Hi" 17/600, New note ghost icon-sm
│ [search] Search memory   │  Command trigger (InputGroup, opens ShCommand in Drawer)
├──────────────────────────┤
│ NOW                      │  SidebarGroupLabel (12/500 muted)
│ [list-checks] Tasks   2  │  SidebarMenuButton + MenuBadge (subtle number change 36)
│ [shield-check] Approvals •│  unread dot (brand red allowed)
│ MEMORY                   │
│ [calendar-days] Today    │
│ [book-open-text] Memory  │  full history, day by day
│ [chart-no-axes-column] Insights │ memory stats (section 7)
│ AGENTS                   │
│ [bot] Mac mini    T1     │  Badge outline trust
├──────────────────────────┤
│ [settings] Settings      │  SidebarFooter
│ [EN | 中文]  [wifi] Paired│  ButtonGroup + Item xs
└──────────────────────────┘
```
Active item: `bg-sidebar-accent font-medium`. All icons Lucide via MorphIcon. The menu is navigation only (zen rule); no history lists inside it.

### 6.3 What each item opens and how back works
- Tasks, Approvals, Memory, Insights, Agents, Settings: each is a full page that **slides in using Page side-by-side (08)** (250 ms, 8 pt nudge, blur 3) from the right, while the drawer closes; Back = `chevron-left` Button top-left or the iOS edge swipe. Returning lands on the Thread exactly as left.
- Today: scrolls Thread to expanded Earlier list (no new page).
- Search: opens `ShCommand` in a Drawer over the thread (CommandInput autofocused; groups by day; CommandEmpty "Nothing found.").
- New note: closes menu and focuses the composer.
- Language buttons: switch live (text swap 04 on all labels), no navigation.

---

## 7. Charts and tables (lieflat style)

Rules (from `02`): neutral ladder only, hairlines 0.5 pt, 0.6 pt data lines, capsule bars, conclusion titles, four-piece card (Title, Subtitle with legend, chart, mono ALL CAPS source line), numbers Geist Mono, entry via transitions.dev durations, grey only (no hues). Tables = shadcn `Table` anatomy in lieflat skin (no zebra, hairline row rules, 44 pt rows, max 3 columns, caption source line).

| Where | Content | Form |
| --- | --- | --- |
| Insights page header (menu > Insights) | "412 notes, 38 this week" | Rung Bars F1 by kind (1 rung = 10 notes) + 30-day Hairline Line F2 |
| Insights, weekly digest | 7-day counts | Rung Bars + hero number (Number pop-in 02) |
| Ask answer, privacy detail | What was sent | `ShTable` 3 cols (field, sent as, status) |
| Ask meta | Source relevance | 5-tick micro gauge per source row |
| Task page, steps | Ordered steps with state | `Item xs` timeline + Tick Gauge F11 for progress |
| Agents page | agent, trust, last seen | `ShTable` compact (or `Item` rows when more than 3 columns) |
| Settings, Storage | audio/photos/screens/text | Stacked Rungs F7 + total tick gauge |
| Settings, values | model, language, version | 2-column `ShTable` with mono values |
| Recording | live level | Barcode ticks (custom Canvas; documented non-shadcn exception) |

Not on the home screen: charts never appear in the focus loop (FW3). Chart animation: first reveal 500 ms smooth-out, bars stagger 40 ms, line draw 500 ms, replay on tap; Reduce Motion: instant. Each chart has VoiceOver descriptor and a "Show as table" `Button` ghost sm.

---

## 8. Motion catalogue (transitions.dev) and icon morphs

| Interaction | transitions.dev item | Duration / curve | Reduce Motion |
| --- | --- | --- | --- |
| Left menu open/close | 07 Panel reveal (axis X) + 06 scrim timing | open 400 / close 350 smooth-out; scrim 250/150; gesture 1:1 then `Motion.snappy` | instant, scrim fade 150 |
| Page from menu | 08 Page side-by-side | 250 + 250 fade, 8 pt, blur 3 | cross-fade 150 |
| Hi greeting / new turn | 18 Texts reveal | 500, 12 pt, stagger 40, blur 3 | fade 150 |
| Answer streaming | 30 Streaming text | word gap 60, fade 350, blur 1 | full text at once |
| Waiting for Ask | 28 Thinking states + 15 Shimmer | hold 2000, swap 150, shimmer 2000 linear | static text |
| Send handoff | 13 Input clear dissolve | out 400, fly 12, blur 2 | instant |
| Plus -> attach menu | 20 Plus-menu morph | open 350 / close 250 (0.34,1.25,0.64,1) | fade 150 |
| Citation list expand | 21 Accordion | 250, inner blur 2 | instant |
| Citation mark preview | 17 Tooltip/HoverCard | in 150 (scale .98, delay 80), out 50 | fade only |
| Source detail | 07 Panel reveal in native detent sheet | 400 / 350 | native |
| Demote Now to Secondary | 01 Card resize | 300 smooth-out | instant |
| Status text swap | 04 Text states swap | 150 ease-in-out, 4 pt, blur 2 | instant |
| Loading charts / lists | 14 Skeleton reveal | pulse 1000, reveal 400 | static |
| Task done / approve | 10 Success check | 500 | check appears |
| Invalid pairing code | 12 Error shake | 280 + revert 3000/280 | no shake, border colour only |
| Count change | 36 Number subtle change | 455, .14em | instant |
| Toast | 22 Toast | open 350 / close 250 | fade |
| Dialog / AlertDialog | 06 Modal | 250 / 150, scale .96 | fade |
| Dropdown / Select | 05 Menu dropdown | 250 / 150, scale .97/.99 | fade |
| Tabs / ToggleGroup | 16 Tabs sliding | 250 | instant |
| Recording dot | 14-style pulse | 1000, min .5 | static |
| Approve button state | 03/10 composition | 500 | check only |
| Chart enter | lieflat choreography on td timing | 500 smooth-out, stagger 40 | instant |

Icon morph pairs (morphicons): `panel-left` <-> `panel-left-close` (progress-driven); `mic` <-> `square`; `mic` <-> `arrow-up`; `arrow-up` -> `loader` -> `check` -> `arrow-up`; `plus` <-> `x`; `chevron-right` <-> `chevron-down`; `copy` -> `check`; `eye` <-> `eye-off`; `lock` <-> `lock-open`; `wifi` <-> `wifi-off`; `circle-dashed` -> `loader-circle` -> `circle-check`/`circle-alert`; `shield-check` -> `shield-alert`; `search` <-> `x`. Precondition: upgrade `MorphIcon` with Procrustes alignment (rotation pairs), cost-based pairing, corner anchoring (per `02`).

---

## 9. Component map

| Element | shadcn component and variant | Status |
| --- | --- | --- |
| Page container | `SidebarProvider` + `SidebarInset` | new |
| Left menu | `Sidebar side=left` (mobile Sheet 288) | new |
| Menu trigger | `SidebarTrigger` = `Button ghost icon-sm` | new |
| Nav items | `SidebarMenuButton`, `SidebarMenuBadge`, `SidebarGroup(+Label)` | new |
| Composer | `InputGroup` + `Textarea` | new |
| Mic/Send/Stop | `Button default icon-lg` pill | adapt (remove brand) |
| Attach (+) menu | `Button ghost icon` + `DropdownMenu` | new |
| Chips | `Button outline sm` / `Toggle outline sm` | replace `IntentLine` |
| Turns | Typography (no bubble) | keep `HiTurnText` styles |
| Citation mark | `Badge outline` (compact) as `HoverCardTrigger` | replace |
| Source line | `Button ghost sm` + `Collapsible` | new |
| Source list | `ItemGroup > Item sm outline` | new |
| Source preview | `Drawer` + typography blockquote + `Badge` + `Separator` | new |
| Privacy line / detail | `Badge outline`, `Collapsible`, `Table` | new |
| Approval | `Card outline`, `Badge`, `Button`, `AlertDialog`, `Progress` | rebuild |
| Task row | `Item outline/xs`, `ItemMedia icon`, `Badge` | rebuild |
| Trust picker | `ToggleGroup single outline` | replace |
| Settings | `FieldGroup`, `Item` + `Switch`, `Select`, `ToggleGroup` | new `ShField`, `ShSelect` |
| Memory search | `Command` in `Drawer` | new |
| Date picker | `Calendar` in `Drawer` | new |
| Empty states | `Empty` | fix |
| Toasts | Sonner | extend |
| Alerts | `Alert` | keep |
| Skeletons | `Skeleton` | keep |
| Charts / tables | `ShChart`, `ShTable` (lieflat skin) | new |
| Day marker | `Separator` + label | adapt |

New Sh* components to build: `ShSidebar` family, `ShSheet(side:)`, `ShItem` family (replaces `ShRow`), `ShCollapsible/Accordion`, `ShDropdownMenu`, `ShHoverCard`, `ShInputGroup`, `ShToggle/ShToggleGroup`, `ShSelect`, `ShCommand`, `ShCalendar`, `ShAlertDialog`, `ShCheckbox`, `ShProgress`, `ShField`, `ShInputOTP`, `ShSpinner`, `ShTable`, `ShChart`, `ShDot` (brand red, only logo, recording, unread). Remove `brand` variants of Button and Badge.

---

## 10. ASCII wireframes (428 x 926 portrait, English copy)

First run:
```
┌──────────────────────────────┐
│ [≡]                          │
│                              │
│                              │
│                              │
│   Hi.                        │
│   Tell me something          │
│   worth keeping.             │
│   It stays on this phone.    │
│                              │
│ ┌──────────────────────┬───┐ │
│ │[+] Say it or type it │(●)│ │
│ └──────────────────────┴───┘ │
└──────────────────────────────┘
```
Typical home:
```
┌──────────────────────────────┐
│ [≡]                          │
│  Kept at 21:04: dentist on   │
│  Friday              (muted) │
│  [history] Earlier today · 6 │
│                              │
│   Good evening.              │
│                              │
│ ┌──────────────────────┬───┐ │
│ │[+] What's on your    │(mic)│
│ └──────────────────────┴───┘ │
└──────────────────────────────┘
```
Typing:
```
│  (thread dimmed 45%)         │
│        [ Ask ] [ Keep ]      │
│ ┌──────────────────────┬───┐ │
│ │[+] when is the       │(↑)│ │
│ │    dentist           │   │ │
│ └──────────────────────┴───┘ │
```
Recording live:
```
│  (thread dimmed 30%)         │
│                              │
│  Remember to call the        │
│  dentist on Frid▌            │
│  ▏▎▍▌▍▎▏▎▍▌▍▎▏  (ticks)      │
│ ┌──────────────────────┬───┐ │
│ │  ● 0:12              │(■)│ │
│ └──────────────────────┴───┘ │
```
Ask answer + citations (collapsed) / expanded / preview: see section 5.2.

Approval waiting:
```
│  (secondary: your last turn) │
│ ┌──────────────────────────┐ │
│ │ Send the Friday summary  │ │
│ │ to your Mac?             │ │
│ │ Mac mini · T1   [Medium] │ │
│ │ [Details v]              │ │
│ │ [Deny]         [Approve] │ │
│ └──────────────────────────┘ │
│ ┌──────────────────────┬───┐ │
│ │ (dim)                │(✓)│ │
```
Left menu open:
```
┌───────────────────┬──────────┐
│ [☺] Hi        [+] │(scrim)   │
│ [search memory]   │          │
│ NOW               │ (thread  │
│ Tasks          2  │  shifted │
│ Approvals       • │  +16)    │
│ MEMORY            │          │
│ Today  Memory     │          │
│ Insights          │          │
│ AGENTS            │          │
│ Mac mini     T1   │          │
│ ───────────────── │          │
│ Settings          │          │
│ [EN|中文]  Paired │          │
└───────────────────┴──────────┘
```
Memory (page):
```
│ [<]  Memory                  │
│ 412 notes, 38 this week      │
│ VOICE ▮▮▮▮▮▮▮▮▯              │
│ TEXT  ▮▮▮▮▮▯                 │
│ ON THIS PHONE · UPDATED 21:04│
│ ─ Today ─────────────────────│
│ [mic] Dentist Friday   21:04 │
│ [img] Whiteboard       18:30 │
```
Settings:
```
│ [<]  Settings                │
│ General                      │
│ Language           [EN|中文] │
│ Speech language    [Auto  v] │
│ Privacy                      │
│ Redact before asking  (●─)   │
│ Agents                       │
│ Mac mini         T1 [Trust]  │
```

---

## 11. Copy (English, zh-Hans)

| Key | English | zh-Hans |
| --- | --- | --- |
| first_run_hero | Hi. Tell me something worth keeping. | 嗨。告诉我一件值得留下的事。 |
| first_run_sub | It stays on this phone. | 它只留在这部手机里。 |
| composer_placeholder_first | Say it or type it. | 说出来，或者打出来。 |
| composer_placeholder_return | What's on your mind? | 在想什么？ |
| composer_placeholder_ask | Ask about anything you've kept. | 问问你留下的任何事。 |
| greeting_evening | Good evening. | 晚上好。 |
| kept | Kept. | 已记下。 |
| earlier_row | Earlier today | 今天早些时候 |
| searching | Searching your notes | 正在翻你的笔记 |
| reading_n | Reading %d notes | 正在读 %d 条笔记 |
| writing | Writing | 正在写 |
| sources_n | %d sources | %d 个来源 |
| private_badge | Private | 隐私保护 |
| privacy_caption | Sent to DeepSeek · %d replaced · %d blocked | 已发送至 DeepSeek · 替换 %d · 拦截 %d |
| removed_source | This note was removed. | 这条笔记已被删除。 |
| offline_ask | I can't reach the model right now. I kept your question and will ask when you're back. | 现在连不上模型。我留着你的问题，网络恢复后再问。 |
| queued | Queued. It goes out once an agent is paired. | 已排队。配对智能体后才会发出。 |
| approve | Approve | 批准 |
| deny | Deny | 拒绝 |
| hold_approve | Hold to approve | 按住批准 |
| pair | Pair | 配对 |
| menu_tasks | Tasks | 任务 |
| menu_memory | Memory | 记忆 |
| menu_insights | Insights | 概览 |
| menu_agents | Agents | 智能体 |
| menu_settings | Settings | 设置 |
| search_memory | Search memory | 搜索记忆 |
| nothing_found | Nothing found. | 没有找到。 |
| open_note | Open note | 打开笔记 |

No emoji anywhere; no exclamation marks; copy lint extended to reject Emoji_Presentation including `.xcstrings`.

---

## 12. Reuse map vs v3

Keep (engine and logic): `Packages/HiKit/**` (Vault, NoteStore, StreamEntry, HiBrain/Ask, PrivacyEngine, CommandHub, AppLanguage, SpeechLanguage, GreetingPolicy, ThreadTiers, MicGesture); `App/Sources/Session/**`, `Speech/**`, `Debug/**` fixtures and scenes; `ThreadModel` mapping (change `promoteLast` so acknowledgement is never a hero); copy lint.

Change: `App/Sources/Thread/**` (tiered rendering, footnote marks, source line), `Composer/**` (InputGroup, one primary button), `Shell/**` (SidebarProvider root), `HiDesign/Components` (add new Sh*), `Motion/Motion.swift` (renames/aliases and missing tokens), `Icons/MorphIcon` (Procrustes, pairing), `LucideIcons` (add missing icons from `02` 3.4).

Delete: `Strip/**` (right strip, StripPager right-swipe path, StripTabRow, StripButton), `Conversation/TextAction`, custom `ApprovalBlock`, `TrustList`, `WaitingBar` duplicate; retire or rewrite `lint-containers.sh`; fix `WaveformUnderline` sign bug (restyle as barcode ticks). Flip `StripTargets` tests to the new left-drawer gesture.

---

## 13. Risks and on-device checks

| Risk | Mitigation | On-device check |
| --- | --- | --- |
| Wide 40% swipe zone conflicts with horizontal scroll (charts, tables, thumbnails) and text selection | Child scrollers claim the pan first; edge 24 pt always works | Swipe over a chart and a thumb strip on 13 Pro Max; menu opens only from the edge there |
| Drawer vs iOS swipe-back inside pushed pages | Drawer only at root; back button visible | Navigate Memory > day > back with edge swipe; no accidental drawer |
| Mic under thumb is reachable but covers the home-indicator swipe | 34 pt inset respected, button 16 pt above | One-handed reach, no accidental app-switch |
| Footnote mark hit area is small (16 pt) | 44 pt invisible hit area, long-press also works | Tap precision test with 5 users |
| Dimming the thread may feel like content disappeared | Keep at 45% and 30%, never hide the secondary block | Usability check: users can still find the last answer while typing |
| Blur cost on 13 Pro Max (A15) | Blur only on small elements; no full-screen blur | Instruments: 60 fps during drawer drag and streaming |
| lieflat licence (PolyForm Noncommercial) | Style only, no code copied; notice in THIRD-PARTY-NOTICES | Owner decision |
| Hold-to-confirm hidden behaviour is not discoverable | Ring progress appears on press; label "Hold to approve" | First-time approval test |
| Unproven source coverage for master (several INFERRED) | Principles are used as design lenses, not citations of fact | Review with owner |
| Reduce Motion / VoiceOver | Every motion has fallback; marks have labels "Source 1: Dentist Friday" | VoiceOver pass over Ask answer, drawer, approval |
| Haptics unverified in the master research | Use only light impact at thresholds [inf] | Feel test on device |

On-device checklist: (1) fresh install, first-run, 5 s observation; (2) drawer open one-handed from thumb zone, 20 attempts; (3) mic hold with live transcript and drawer lock; (4) Ask with 3 sources, expand, preview, delete a source note and reopen; (5) approval low and high risk; (6) offline airplane mode Ask and command; (7) language switch live in drawer; (8) Dynamic Type AX3; (9) Reduce Motion on; (10) dark mode all screens; (11) frame rate during streaming and drag.
