# 32 · Round 5 (owner feedback 2026-12-04)

Each stream adds its own section below. Keep edits inside your own section.

## Research (owner item 1: the local agent researches by itself; stream `research`, branch `p5/research`)

### What was wrong

- **Routing.** Jev reads "帮我调研一下康冠科技，形成一份报告" as task p 0.999 with `where = computer` p 0.997 (verified again in `OwnerResearchCaseTests`). With no computer paired, `IntentPolicy.route` ran the task on the phone only when p(phone) >= 0.2. Otherwise it queued a draft "for pairing", so nothing ran and nothing appeared on the Stage or in the Dynamic Island.
- **A second cause, found in the simulator.** The router caches a decision per composer text. Text typed while Jev was still loading (the first seconds after a cold launch) kept the rules' decision. The rules see a task at 0.77, below the 0.8 threshold, so they guess Keep, and that guess was sent even after Jev was ready. Nobody listened to `IntentEngine.stateDidChange`.
- **No tools.** The local agent had no way to look anything up outside the phone.

### What changed

1. **Policy (spec `intent/00-spec.md` 8.2 rule 2, 8.3, 8.4).**
   - If no computer is paired, or the pairing is not active, and the local agent can run, the task runs on the phone **at once**. The new route is `TaskRoute.phoneUnpaired`, and there is no threshold on the `where` head.
   - The Trace says honestly "On this phone · no computer paired" (zh "在本机做 · 没有配对的电脑"). The Change menu lists both Task · phone and Task · computer. Task · computer is honoured and queued for pairing.
   - A paired computer keeps today's behaviour. A manual Task · computer is never re-routed.
   - When Jev becomes ready, the session drops the cached decision and decides again (`NoteSession.intentEngineChanged`). The mode word and the send then agree with Jev.
2. **Web tools in HiAgent** (`Tools/WebTools.swift`, `Tools/HTMLText.swift`, `Provider/WebTransport.swift`).
   - `web_search` calls the Gravitex Responses API with the built-in `web_search` tool. The model is `gpt-5.4-mini` unless `HiGravitexSearchModel` says otherwise. It returns the answer with inline links replaced by `[n]`, then a numbered "Sources" list, with `utm_*` removed.
   - `web_fetch` reads one http(s) page or PDF as text: HTML stripped, GBK and other charsets decoded, PDFs read with PDFKit. It uses a no-store session with no cookies that never follows redirects by itself; the tool follows at most 5 hops and checks each target before requesting it (never a private host). HTML and text are cut at 1.5 MB, PDFs at 8 MB, and it returns at most 8,000 characters.
   - Both tools are read-only, replay-safe and open-world. Transient failures (timeout, offline, 429, 5xx) are retried twice. A 401, or a 403 whose error names the key, marks the shared key rejected; other 403s leave it alone.
   - Trust and guards are in doc 17 section 14.9: no approval for owner-started runs, an approval for every call in runs started by content from another party, and absent from peer runs. `web_fetch` only reads URLs from the owner's request or this run's search results.
3. **Shared Gravitex credential.** `CardKey` is now `GravitexKey` (`CardKey` remains as an alias, so the cards code is unchanged). It has one Keychain item and one Settings row. `GravitexKey.webTools(transport:)` builds the agent's config from it.
4. **Interruptible tool calls.** `HarnessKernelConfig.interruptibleTools = [web_search, web_fetch]`. A pause cancels a call in flight within 150 ms instead of waiting 20-40 s. The call records nothing and is repeated on resume under the same key. Other tools still finish their call first (doc 17 s4).
5. **Deliverable and presence.**
   - The kernel prompt (static, no user data) tells the agent to search, read the best sources, and save the report once with `capture_note`. The report has a title, plain headings, figures with their dates, and a numbered Sources list cited as `[n]`. The agent then answers in two or three sentences.
   - Figures that the privacy guard redacted, which is often the case for amounts read on the web, are written as placeholders. The phone puts the real values back when it saves the note.
   - The step line shows "Searching the web", "Reading a page", and "Writing the report". "Writing the report" is a status-only step: the model is streaming a `capture_note` call in a run that used the web tools.
   - At the end the Stage shows the short answer with **Open**, which opens the saved report (`HarnessKernel.savedNotes`, newest note that still exists), and Copy.

### Evidence

- **Kit tests.** `scripts/mac.sh test kit` passes. The new suites are `WebSearchWireTests`, `HTMLTextTests`, `WebGuardTests`, `WebToolTests`, `KernelResearchTests` and `OwnerResearchCaseTests` (rules and real Jev). The router and policy tests were updated.
- **Simulator E2E** (`scripts/presence-e2e.sh`, `-HiHarnessScript research`: a scripted model and a scripted web, no network). Run in en and zh-Hans.
  - `testResearchStartsByItselfPausesKillsResumesAndOpensTheReport`:
    1. A plain send starts the task (no menu), and the Live Activity starts.
    2. The card shows "Searching the web".
    3. The card shows "Reading a page", and Pause is pressed during the 8 s page read. The read is cancelled at once ("WEB fetch cancelled").
    4. The app is killed, relaunched, and is still paused.
    5. On Resume, only the page read is repeated and the search is not ("WEB search start: 1").
    6. The card shows "Writing the report", and the run finishes.
    7. Open shows the report with its sources.
    8. Journal: one result per call id, and one report note.
  - `testResearchKeepsGoingWhenTheOwnerLeavesAndComesBack`: Home is pressed mid-run, and the app is reactivated 8 s later. The run finished, and the Stage offers Open.
- **Live in the simulator, opt-in** (`HI_LIVE=1 KB_LANG=zh scripts/presence-e2e.sh testLiveResearchWithRealModelAndWeb`, using the dev build's DeepSeek and Gravitex keys):
  - The task started on the phone by itself, with the Trace line "在本机做 · 没有配对的电脑".
  - It made four real searches and kept running in the background while the app was left (`place=background`). The card showed "正在网上搜索" and then "正在写报告".
  - The run finished in 46 s. Open showed the "康冠科技（001308）调研报告" note with real figures, such as 3.47亿元 of credit impairment; amount placeholders were restored on the phone.
  - The real Dynamic Island was captured from the Home Screen (`XCUIScreen`): the compact island shows the official smiley (dark face) and the working spinner (`l04-island-zh-Hans.png`).
- **Live on the Mac, opt-in** (`HI_LIVE_WEB=1` with the keys from the environment, never printed): `ResearchLiveTests`.
  - One real search took 6.3 s and cited cninfo PDFs. Reading that PDF took 0.6 s and gave 8,097 characters.
  - The whole task on the real kernel (DeepSeek + Gravitex) took 56-85 s, in this order: search, fetch, more searches and fetches, "write_report", `capture_note`. The saved report was 2.5-3.9 k characters with numbered sources.
- **Regression.** `scripts/mac.sh test app` passes. `IntentUITests` passes in en and zh-Hans (`testAppCommandLineShowsApp` failed once in zh-Hans and passed on the rerun; it also passes on the base branch). The original presence E2E `testPauseKillRelaunchResumeFinishesWithoutRepeatingAStep` passes.
- **KeyboardUITests: three Pinyin cases fail on this simulator.** The cases are `testPinyinComposing`, `testPlusWhileComposingKeepsTextAndOpensMenuAbove` and `testTapBlankWhileComposingCommitsAndDismisses`; the error is "pinyin keyboard was not selected". The same failure happens on the unchanged base branch on the same simulator, so it is the simulator setup and not this change. The other KeyboardUITests pass. This stream does not touch the composer.
- **Screenshots and traces** are in `artifacts/r5/research/` (en, zh-Hans, background, live).

### Review follow-ups (2026-12-04)

- **Redirects.** URLSession no longer follows redirects for the web tools (`WebHTTP.session` with a refusing delegate). `web_fetch` follows them itself, at most 5 hops, and checks each `Location` (http(s), not private) before anything is sent; test `redirectsAreFollowedHopByHopAndNeverToAPrivateHost` (127.0.0.1 and 10.0.0.1 are never requested). The allow-list is not applied to hops (doc 17 s14.9 says why).
- **Evidence after compaction.** What `web_fetch` may read comes from every session entry, not the compacted context (`fetchEvidenceSurvivesCompaction`).
- **Pause, then a quick Resume.** A call cut by a pause is tagged (`ActiveRun.markCut`); the listener drops its marker by the tag, and the drive does not send the next request without it. Test `aQuickResumeAfterAPauseStillRepeatsTheCutCall` resumes from inside the cancelled call: the page read is repeated, nothing is lost.
- **Byte caps.** HTML and text 1.5 MB, PDF 8 MB (also when a PDF is sent as octet-stream), and HTML stripping stops when the task is cancelled. A page cut inside a UTF-8 character is still decoded as UTF-8.
- **Contact details.** The owner's phone, email, address and IP go out in a query or URL only when the value is in the owner's request or in this run's search results.
- **Open versus Keep.** The Stage offers neither until the note lookup has finished (an invisible stand-in holds the place), then the button fades in; `keepRun` also refuses while the lookup is pending or when the run saved a note.
- **403.** Only a key error marks the shared key rejected (`a403ThatIsNotAboutTheKeyLeavesTheSharedKeyAlone`).
- **Prompt.** Runs of five spaces from a broken line join are gone; a test keeps it that way.
- **E2E evidence.** `presence-e2e.sh` counts report notes in the `memories` table (the old `.dump` grep also counted the full-text index row, so it printed 2) and prints OK or FAIL.
- **Jev-ready invalidation.** A router test caches the rules' decision, switches the decider to Jev, and shows the cached decision survives without `invalidate()` and becomes task, phone, `phoneUnpaired` with it (`aDecisionCachedFromTheRulesIsDroppedWhenJevBecomesReady`). The app-side hook is the one-line `onReceive` in `V4Root`.

### Open

- Rules-only window: a request sent in the first seconds after a cold launch, before Jev is ready, is still kept as a note. That is the likely path for a cold launch from the Action Button or voice. The rules stay conservative on purpose (task below 0.8 is never started on a guess). Not changed here: making send wait up to about 1 s for a Jev load in progress when the rules give a near-threshold task belongs with the intent and voice streams.
- The Live Activity budget (one step update per 5 s, `PresenceCoalescer`) hides steps shorter than about 5 s. Real search and writing calls take 20-60 s, so they show.
- The expanded island and the Lock Screen card on a real iPhone 18 Pro Max are device checks. The simulator showed the compact island and the in-app mirror (doc 17 G14).
