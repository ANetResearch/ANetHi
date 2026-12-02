# UX v3 / 01 — Pi (pi.ai) interaction-logic study

Date: 2026-12-02. Purpose: extract Pi's interaction design logic for ANet Hi's v3 "big conversational note" home.

## 0. Evidence quality (read first)

- pi.ai, pi.ai/talk, pi.ai/discover all returned HTTP 403 to WebFetch. No first-hand page or screenshot was obtainable from the web tools.
- Only secondary text was reachable. Nothing fetched describes Pi's type sizes, weights, leading, colours or motion timings. Anything on those is INFERRED (from recollection of the product plus design reasoning) and must be checked against real screenshots before it is treated as a spec.
- Tags: **VERIFIED** = stated in a fetched page (URL given). **INFERRED** = recollection or design reasoning, not confirmed here.
- Action for the owner/designer: open pi.ai on the phone and take 6 screenshots (first screen, mid-thread, voice listening, voice speaking, side menu, voice picker). That would close every INFERRED item in section 1 and 5.

## 1. Layout (first screen, type, bubbles, chrome)

| Claim | Tag | Source |
|---|---|---|
| Interface is clean, minimal, sleek, "seamless navigation" | VERIFIED (blogger, vague) | https://hiteshshetty.substack.com/p/my-experience-with-pi-an-ai-app-not |
| ustwo designed it by "stripping away common UI conventions in favour of intentional, emotional flow"; goal: calm, curious, human, low friction, safe space for reflection | VERIFIED | https://ustwo.com/work/inflection-ai/ |
| Text conversation is the default mode; voice is a switch from the conversation screen | VERIFIED | https://screensdesign.com/showcase/pi-personal-ai-assistant |
| First open to first message in under ~30 s; account creation framed as "save your conversation history", not a gate | VERIFIED | same screensdesign page |
| Pi's replies are set as large, open, left-aligned text on the page with no bubble and no avatar-per-message; the user's lines are visually quieter (smaller or a soft pill) | INFERRED (recollection) | not fetched |
| Warm off-white / soft-tone background, generous margins, one column, few lines per screen, a single input at the bottom with a mic/voice affordance | INFERRED | not fetched |
| Chrome is minimal: a small menu button top-left, little else; no persistent toolbar | INFERRED | not fetched |

Design takeaway (INFERRED but low risk): Pi's "grandness" comes from making the assistant's sentence the hero object: big, un-boxed, lots of air, nothing competing. Hi should do the same with Geist at display size. Hi's own voice/lines are the large text; the user's input is the quiet counterpart.

## 2. Conversation logic

| Claim | Tag | Source |
|---|---|---|
| One conversation per user: Pi spokesperson says users cannot "restart" a conversation except by using different login credentials | VERIFIED (via search summary of press) | search result for Inflection press coverage (Yahoo/Business Insider, https://ca.news.yahoo.com/ai-chatbot-called-pi-designed-165950735.html) |
| Pi asks follow-up / clarifying questions before answering; reviewer finds it more intimate but slow when you want a direct answer | VERIFIED | https://digitaltrends.com/mobile/pi-ai-chatbot-amazing-android-app-hands-on |
| Remembers name, location, preferences, past requests, follows up on them later | VERIFIED (single user, 2 weeks) | https://hiteshshetty.substack.com/p/my-experience-with-pi-an-ai-app-not |
| A second source says Pi is "purely session-based" with no memory — conflicts with the above | VERIFIED but unreliable | https://www.datastudios.org/post/pi-ai-mobile-vs-web-features-differences-and-performance-in-2025 |
| "Discover" is a curated hub of conversation starters / topics that solves the blank-page problem; volume can overwhelm | VERIFIED | https://screensdesign.com/showcase/pi-personal-ai-assistant ; https://ustwo.com/work/inflection-ai/ |
| Voice/tone: empathetic, inquisitive, consistently kind, cautious, non-judgmental | VERIFIED | https://ustwo.com/work/inflection-ai/ |
| Average session ~33 min, 1M+ DAU (Mar 2024): the continuous-thread model drives long, conversational sessions | VERIFIED | ustwo page; Axios https://www.axios.com/2024/03/07/inflection-ai-chatgpt-openai-comparison |
| Pi speaks first with a greeting and a few tappable starter prompts on an empty thread | INFERRED | not fetched |
| Replies are short (1-3 sentences), end with a question; text streams in progressively, not as a wall | INFERRED | not fetched |
| Older messages scroll up and stay in the one thread; no thread list | INFERRED (consistent with the one-conversation fact above) | |
| No images, camera, screenshot or file upload; paste only. Web search is silent, no citations | VERIFIED | datastudios page above |

Takeaway: Pi = ONE endless thread with a warm persona. That is the same structural idea as Hi's endless note, so the v2 structure is right; the difference is presentation (big, spoken-feeling lines) and pacing (short turns, one question at a time).

## 3. Voice

| Claim | Tag | Source |
|---|---|---|
| "Call Pi" voice mode, first voice chat feature launched in-market for a chatbot | VERIFIED | https://ustwo.com/work/inflection-ai/ |
| Voice mode becomes a full-screen, minimalist experience | VERIFIED | screensdesign page |
| Gentle wave animation = listening; a distinct abstract animation = thinking; a separate speaking animation exists | VERIFIED (not described in detail) | screensdesign page |
| Voice picker is a bottom sheet with a grid of options; 4 voices at launch, 6 later (incl. two British accents); playback speed adjustable (1x control) | VERIFIED | screensdesign page; https://www.maginative.com/article/pi-now-lets-you-talk-back-and-forth-with-ai-like-you-would-with-a-friend |
| Hearing the reply "feels more intimate than reading" | VERIFIED (reviewer opinion) | Digital Trends link above |
| Mic permission asked without a warm-up screen | VERIFIED | screensdesign page |
| On desktop, voice lives at the /talk route | VERIFIED | datastudios page |
| While voice is on, text is typed-or-spoken interchangeably; transcript visible on exit | INFERRED | |

Takeaway: voice is a MODE of the same page, not a separate feature: full-screen, almost no chrome, one animated form with three states (listening / thinking / speaking). Hi's capture is the inverse (user speaks a lot, Hi mostly listens), so reuse the three-state single-form idea, not the call metaphor.

## 4. Navigation

| Claim | Tag | Source |
|---|---|---|
| Profile settings include share-Pi and Discord link; voice and speed reachable from the conversation screen | VERIFIED | screensdesign page |
| Discover is a separate section from the chat | VERIFIED | same |
| A side drawer/menu from the top-left holding Discover, profile, settings, feedback; history is not a list because there is one thread | INFERRED | |
| Menu structure was not described in any fetched source | VERIFIED gap | |

Takeaway: settings are one hop away and visually silent. The owner's "swipe left reveals a few tabs and a settings icon" fits this pattern; Hi should make the page the product and the tab layer a thin sliver.

## 5. Motion and feel

Nothing quantified was found. All below is INFERRED, derived from the VERIFIED "calm, curious, human" brief and the three-state voice animation:
- Text streams in at a human reading cadence; a soft pulse (not a three-dot chatbot indicator) while thinking.
- Slow, low-amplitude, eased motion; no bounces; transitions fade/translate a few px.
- Calm comes from: one thing on screen at a time, long measure-free line breaks, no timestamps, no badges, no counters, silence by default.
- Warmth comes from copy (short, kind, a question) more than from decoration.

## 6. What NOT to copy

- Companion persona, "toxic positivity" complaint (Trustpilot via search result) and questions before every answer: Hi is a capture/recall/command tool; default to a one-line acknowledgement, not a follow-up question. The Digital Trends reviewer already flags clarifying questions as slow.
- Single-thread "cannot restart" : Hi must keep day structure and fast search (recall); keep a quiet day rhythm, not a reset.
- Discover feed of topics: Hi has no content to push; replace with 2-3 contextual nudges from the user's own memory (or nothing).
- No uploads, no citations: Hi's whole value is attachments (voice, screenshot, photo) and cited recall.
- Warm/coloured palette and any playful illustration/emoji: conflicts with shadcn neutral, no emoji, Lucide only. Warmth must come from type, whitespace, copy and motion.
- Voice "call" metaphor and 6 persona voices: Hi does not need a talking persona to ship; read-aloud/voice reply is optional later.
- Engagement goals (33-min sessions): Hi should optimise for seconds-to-capture.

## 7. Other references (only what transfers)

Evidence here is thin: one search returned iA Writer only; the rest are INFERRED from general knowledge and should be spot-checked.

- **iA Writer focus mode** (VERIFIED, https://ia.net/writer/support/editor/focus-mode; https://ia.net/writer/support/basics/settings/settings-iphone; https://ia.net/?p=15120): dims everything except the current sentence/paragraph, optional typewriter scrolling that keeps the active line vertically centred; type choices include a duospace design; max line length 64/72/80 chars; a CJK typography-language setting. Transfers: dim older lines to a quiet tone, active line large and centred-ish; cap measure around 60-70 characters; handle CJK line breaking explicitly (needed for zh-Hans). Caveat (VERIFIED, App Store review): re-centring on tap makes text jump; do not auto-scroll on tap.
- **Arc Search "Browse for Me"** (INFERRED): one large answer sheet, sources collapsed under it as a quiet row. Transfers: Hi's Ask answer as big text with citations as a small footer row.
- **Things / Bear quick entry** (INFERRED): a blank field is focused immediately, one keystroke to file. Transfers: opening Hi lands on the cursor/mic with zero choices.
- **Granola** (INFERRED): you type sparse notes, the product enriches them after; raw vs enhanced is shown by tone (your text darker, machine text lighter). Transfers: user text vs Hi's text distinguished by weight/tone, not boxes.
- **Teenage Engineering-style typographic UIs** (INFERRED): a single mono accent for status/metadata, huge sans for content, strict grid. Transfers: Geist Mono for tiny metadata (time, source), Geist at display size for content.

## 8. Concrete recommendations for Hi v3 (derived; mostly INFERRED, testable on device)

1. Page = one column, no cards, no rail. Hi's lines at display size (about 28-34 pt Geist, weight 400-500, leading about 1.25, tight tracking about -0.5%); the user's captured items quieter (about 17-20 pt, secondary tone). Measure about 60-66 characters on a 6.7 inch phone, 24 pt side margins. Older content steps down in tone, not in size, so the page does not feel cluttered.
2. Hi speaks first only with one short line (greeting or one contextual line from memory), never a menu of chips. At most 2 quiet text suggestions below, as plain text lines, no pills.
3. Replies are short; text is revealed line by line (about 40-60 ms per word, instant under Reduce Motion), thinking state is a single slow pulse of the Hi mark's neutral dot, not three dots.
4. Day breaks as a single small mono date label with air above, not dashed rules.
5. Input is the only chrome: a bottom text line with a mic; recording flips the screen to a near-empty live-transcript state (large live text, red dot only) and returns to the same note.
6. Left swipe (owner's ask) reveals a thin layer with 3-4 tab words and a settings icon (Lucide), the page slides aside with a few points of parallax; no tab bar by default.
7. Language: UI English by default; zh-Hans switchable; speech-recognition language is a separate setting; set CJK line-breaking and a slightly looser leading (about 1.4) for Chinese.
8. Calm = silence: no badges, counters, timestamps on every item; haptics only on capture-commit.

## 9. Open items

- Obtain real Pi screenshots from the owner to confirm sections 1 and 5.
- ustwo (https://ustwo.com/work/inflection-ai/) is the UX/product design partner for the Pi iOS app (VERIFIED); a separate brand-identity agency was not found (INFERRED: possibly different; the "svrgn" Inflection post found is an unrelated venture firm).
