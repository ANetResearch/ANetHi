# 34 · Documents for agent output (owner item 9, round 6; stream `docs`, branch `p7/docs`)

Owner, 2026-12-06: "Reports must support HTML and Markdown documents with proper renderers; HTML supports full-screen interaction."

## 1. Model

- **A kept note can carry one document**, Markdown or HTML. It is the note's one asset with the new role `MemoryItem.Asset.Role.document`
  (`mime` `text/markdown` or `text/html`). `NoteDocument` (HiCore `Documents/NoteDocument.swift`) reads it off a `MemoryItem`.
- **Storage.** `DocumentStore.write` puts the file in the vault files area at `files/docs/<memory id>.<md|html>`, written atomically with
  `completeFileProtectionUntilFirstUserAuthentication`, the class the app already uses for its other attachments (card pictures): a run that
  finishes in the background, after the first unlock, can still save its report. The vault folder is excluded from backup as before.
  `Vault.delete` removes the file with the note.
- **Cap: 2 MiB** of UTF-8 (`DocumentStore.maxBytes`). A long research report is 5 to 40 KB; an HTML report with inline CSS, JS and a chart
  rarely passes 300 KB. Over the cap, or empty: the tool fails with a short reason and nothing is saved.
- **Replaced, not duplicated.** The file name is the memory id, so writing again replaces it in place; a rewrite in the other format deletes
  the old file; `DocumentStore.attach` keeps exactly one `.document` asset.
- **Search and memory_read.** The note's `contentText` is the document's plain text (Markdown without its syntax; the page text of an HTML
  document, scripts and styles removed), so search, `memory_read`, Memory rows and citations read text, not `#` and `|`, without opening
  the file. `title` is the agent's title, else the page's
  `<title>`, else the first words.
- **Remote content** for an HTML document is blocked unless the owner allows it for that document (vault `kv`, key `doc.remote.<id>`).

## 2. Agent

- `capture_note` gains `format` (`text` default, `markdown`, `html`) and `replace_id`. One tool, not a second `save_document`: the Stage's
  Open (`HarnessKernel.savedNotes`), the "Writing the report" step and the T4 card rule already key on `capture_note`, and a second tool
  would have to be taught to all of them.
- `replace_id` rewrites a document note **the agent wrote** (`entry == .agent`, `sourceApp == hi-agent`, has a document); the owner's own
  notes and plain agent notes are refused. It keeps the title unless a new one is given. `savedNotes` reports the rewritten id, so the
  Stage's Open works after a rewrite run too.
- Kernel prompt (static, audited for user data as before): research reports are saved as `format "markdown"` with `##` headings, a Markdown
  table when comparing items or years, and a `## Sources` section with one numbered source per line (`[1] Title, https://...`) cited as
  `[n]`. Only when the owner asks for an interactive, visual or web-page report: `format "html"`, one self-contained page (all CSS and JS
  inline, no external scripts, styles, fonts, images or requests), readable on a phone in light and dark. A change to a saved report uses
  `replace_id`.
- The scripted research E2E (`ResearchScript`) now saves a Markdown report with a table; `PresenceE2EUITests` checks the Peek shows the
  document and Open shows its sources.

## 3. Rendering

### Markdown (native SwiftUI)

- **Parser: in repo, no third-party code.** apple/swift-markdown was the first choice, but the build Mac cannot reach GitHub (SwiftPM
  resolution times out), and a vendored swift-cmark is a C target for every stream to build. So: an in-repo block parser
  (`HiCore/Documents/Markdown.swift`: CommonMark blocks, setext and ATX headings, fenced and indented code, nested block quotes with lazy
  lines, nested ordered and bullet lists, GFM task items, GFM tables with alignment and escaped pipes, link reference definitions, HTML
  blocks reduced to text, numbered sources). Soft line breaks between CJK characters add no space. Nesting is capped at 24 levels (a
  hostile document cannot overflow the stack). Nothing to add to THIRD-PARTY-NOTICES; check-deps stays green.
- **Round 7 (doc 36 "markdown")**: the inline parser is in repo too (`MarkdownInline.swift`; Foundation's `AttributedString(markdown:)`
  missed emphasis next to CJK punctuation and cannot hold open constructs while streaming): CJK-friendly emphasis, strong, `~~strike~~`,
  code spans, inline and reference links, autolinks, bare URLs, `[n]` and `[text][label]` resolving to their sources, footnotes
  (`[^1]`), `<br>`, entities; only http(s) and mailto links are live (no javascript:, file:, app URLs). Mixed media: images and videos
  become `.media` blocks (`MarkdownMedia.swift`), a bare URL alone on a line a `.linkCard`; `MarkdownStreaming` settles a streaming text;
  `MarkdownCache` parses each text once; `MarkdownPlain` gives the inline and plain densities for every other place model text shows.
- **View** (`App/Sources/Documents/MarkdownView.swift`): top-level blocks in a `LazyVStack` (a long report builds what is on screen); inline
  strings parsed once in an `InlineCache` warmed off the main actor. Type (round 7): one style table, `MarkdownStyle.swift`, on the doc 35
  scale: h1 22 / h2 17 / h3 15 Medium, body 17, tables 13, code Geist Mono 12, sources and captions 13 muted with `[n]` in Mono 12; all
  relative to Dynamic Type (capped at AX3). A6 holds: links are medium weight, never underlined or coloured. Tables and code blocks scroll
  sideways; table columns are sized from their longest cell (56 to 240 pt) and wrap inside. Task items are a 16 pt square with a 12 pt
  check. Images (lazy, full screen with zoom), videos (poster, full-screen AVPlayer) and link cards (no fetch) follow doc 36; remote
  media load only for agent documents (`entry == .agent`), only over https, through an ephemeral session. Every text run is selectable.
  Colours are `Color.sh` tokens, so light and dark follow the system. Links open in an in-app Safari view (`SFSafariViewController`, its
  own process: no cookies or data shared with Hi).

### HTML (WKWebView, full screen)

- JavaScript on; `WKWebsiteDataStore.nonPersistent()`; **no script message handlers** (a page can never call into Hi); no new windows;
  pinch zoom always allowed (`ignoresViewportScaleLimits`); no link previews, data detectors, AirPlay or picture in picture.
- **Network blocked by default, three layers:**
  1. A `WKContentRuleList` that blocks every URL except `about:`, `data:` and `blob:`: documents and sub-frames (iframes), images,
     style sheets and CSS `url()`, fonts, scripts, fetch and XHR, WebSocket, media, pings and every redirect hop. It is compiled before
     the first load; if it cannot be compiled the page is not shown (fail closed).
  2. A Content-Security-Policy `<meta>` inserted first in `<head>` (`default-src 'none'`, inline script and style allowed, `connect-src
     'none'`, data/blob only for images, fonts, media and frames). A page's own policy can only narrow it.
  3. A document-start script in every frame removes `RTCPeerConnection` and friends (WebRTC ICE does not go through the content blocker)
     and `sendBeacon`.
- **Navigation:** only the document itself and its in-page anchors load in place, plus data:/blob: (and, when remote is allowed, http(s))
  sub-frames. Script-initiated navigations, form posts and redirects go nowhere. A link the owner **taps** opens outside the web view, in the
  Safari view.
- **Remote content per document:** More, Allow remote content (then Block remote content). Allowed: no rule list, no CSP, no hardening
  script, still a non-persistent store and still no handlers. The choice is kept per note.

### The full-screen viewer (`DocumentScreen`, entry point `DocumentViewer`)

- One thin bar (52 pt, in the safe area): Close (X), the title, Share, More (Print or save as PDF; for a web page Allow / Block remote
  content). It hides while reading down and returns on the way up or near the top (not with VoiceOver on). Content scrolls under it.
- **Close:** the X, a pull down past the top of the document, a drag down on the bar, or the VoiceOver escape gesture.
- **Share / export:** the share sheet with the document as a file named after the title (`<title>.md` or `.html`), so Save to Files keeps
  a readable name; the temporary copy is removed when the sheet finishes.
- **Print / PDF:** the system print panel (Save to Files as PDF is in it). HTML prints the live page (`viewPrintFormatter`); Markdown prints
  its HTML rendering (`MarkdownHTML`, escaped; images and videos print as caption and address, nothing is fetched).
- **One entry point:** `DocumentViewer.shared.open(memoryID:vault:)` (async, returns false when the note has no readable document). It
  presents from the top-most view controller, over full screen (a Peek drawer stays underneath and shows through during the pull down).
  SwiftUI's own `.fullScreenCover` on the root cannot present while a drawer (sheet) is up, which is exactly when Peek opens it. Other
  streams (history rows, the Stage) call this one function; nothing in the Stage files changed.

## 4. Peek

- A note with a document shows (`DocumentPeek`): the title (18 semibold), the first lines (14 muted, at most 5), **Open** (full screen) and,
  for Markdown, **Read here / Hide** (the same renderer inline in the drawer), plus a mono caption MARKDOWN or WEB PAGE. A web page is only
  read full screen. A note whose file is gone says so.
- `EntryPeekDrawer` checks the vault first: any row that opens a note with a document shows the document. The menu's Peek drawer now
  scrolls like Home's, so inline reading works from Memory too.

## 5. Tests and evidence

- **HiCore** `MarkdownTests` (21): blocks, soft and hard breaks with CJK, code, quotes, nested and task lists, tables, every sources form,
  citations to links, link scheme filter, code spans untouched, print HTML escaping, hostile nesting, previews, document write / replace /
  delete / cap / per-document remote choice.
- **HiAgent** `DocumentToolTests` (7): Markdown and HTML reports saved as documents, replay, rewrite replaces and refuses the owner's notes,
  cap, plain notes unchanged, schema, prompt.
- **App** `DocumentViewerTests`: CSP placement, the in-place navigation matrix, the rule list compiles, export names, a missing file does
  not open, and the fixture page in a real sandboxed `WKWebView`: script runs, every network probe fails, WebRTC is gone.
- **UI** `DocumentUITests`: Markdown Peek, inline read (table), full screen, bar hides and returns, sources at the end, share sheet, close;
  HTML full screen: "Remote: blocked" from fetch, XHR, WebSocket, an image, a CSS url() and an iframe, a button's script runs twice, More
  shows Print and Allow remote content, share sheet, drag down closes; HTML Peek opens full screen; dark screens.
- Runs (2026-12-06, simulator iOS 27.2): kit `MarkdownTests` 21/21, `DocumentToolTests` + `HiToolTests` + `KernelResearchTests` 20/20;
  app `DocumentViewerTests` 6/6; `DocumentUITests` 4/4 in en and zh-Hans on an iPhone 14 Plus (428 pt) and an iPhone 13 mini (375 pt);
  `PresenceE2EUITests.testResearchStartsByItselfPausesKillsResumesAndOpensTheReport` (zh-Hans) passes with the Markdown report.
- Screenshots: `/data/projs/anet-ios/artifacts/docs/` (`doc-<scene>-<light|dark>.<en|zh>.<428|375>.png`).

## 6. Device checks (iPhone 18 Pro Max)

See the stream report. Open items: printing on device (the simulator has only the print simulator); the Safari view and Save to Files on
device; a live research run producing a Markdown report with the new prompt.
