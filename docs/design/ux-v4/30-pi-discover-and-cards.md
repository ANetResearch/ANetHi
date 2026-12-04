# 30 · Pi Discover research, and watercolor cards for Hi

Status: research, 2026-12-04. No app code changed. Owner request: Home should feel light (轻灵) with little text; study https://pi.ai/discover; fill the blank space with small square watercolor cards generated per event / conversation / spark / note, warm in tone, one brush, varied palette and subject.

Evidence labels: **VERIFIED** (read or seen in a source, URL given) and **INFERRED** (our reading).

Local evidence is in the gitignored `artifacts/cards/`:
- `ref-pi-discover-2024.png`: the iOS Discover screen from the designer's portfolio.
- `ref-pi-discover-art-sheet.png`: 40 of the 116 archived card images.
- `remind.png`, `idea.png`, `talk.png`, `note.png`, `sheet.png`: our four test cards.

`artifacts/brand/` holds the smiley small-size study.

## 1. What Pi Discover is (VERIFIED)

- **Access.** pi.ai is behind Cloudflare and blocks our hosts (Linux: JS challenge; Mac and emax: hard block). Logged-out visitors are redirected to the Framer landing page.
- **Sources used.** Wayback copies of `pi.ai/api/discover` (March–June 2024), the 2026 web bundle and CSS, the designer's portfolio, ustwo's case page, and the App Store screenshots.
- **Structure (2024 feed).** The data:
  - a time-of-day greeting ("Good evening");
  - 32 topics per response, shuffled; 113 distinct topics over 12 snapshots;
  - flags for Daily Moment, Call Pi (voice), a news briefing (off from May 2024) and a referral banner.
- **A topic.** A title of 2–5 words ("Find joy", "Just vent", "Brainstorm ideas", "Practice a big conversation"), one image, a short article in Pi's voice that ends with a question, and 4 related topics.
- **Card layout (2026 web).**
  - A two-column grid with a 16 px gap and a repeating rhythm of 8: small, small, wide, large 2×2, wide, small, small, large.
  - Corners are 20 px. A pressed card scales to 97% on hover and 95% on tap.
  - **Large** cards (at least 320 px tall) carry a white title over the image, on a dark-green gradient `rgba(13,60,38,.7)` fading to transparent.
  - **Small** cards (at least 160 px tall) have the image on top and a cream panel with a serif title below.
  - **Wide** cards have the text on the left and a square thumbnail on the right.
- **iOS 2024.** A sheet with the title "Discover" and a flat-vector hero card, "Daily moment with Pi". Below it, two-column cards: image above, cream panel below, dark-green serif title.
- **Tap.** Tapping a card opens the topic as Pi's first message, with the image on top and related topics below. The input placeholder is "Talk with Pi about this".
- **Frame.**
  - Background cream `#FAF3EA`; text dark green `#1A4631` / `#0D3C26`.
  - Grenette serif for headings, DM Sans for the interface; body 19 px.
  - Pi's replies have no bubble. Loading states are shimmer bars.
- **Daily Moment** was a push check-in with 40% replies within 6 h but only 4% opt-in (designer portfolio).

Sources:
- https://web.archive.org/web/20240310020658/https://pi.ai/api/discover (and later snapshots)
- https://web.archive.org/web/20261031055331/https://pi.ai/_next/static/css/7d749cc3261436d3.css
- https://www.aisling-foley.com/daily-moment
- https://ustwo.com/work/inflection-ai/
- https://apps.apple.com/us/app/pi-your-personal-ai/id6445815935
- https://screensdesign.com/apps/pi-personal-ai-assistant/

## 2. The art is not watercolor, and not one style (VERIFIED by looking at all 116 images)

- **Styles.** A mix of mid-century flat gouache and posters, Hockney / Matisse colour fields, impasto oil, pop art, surreal scenes and a few 3D renders. The palette is warm and saturated (orange, teal, mustard, deep green). The source images are mostly 4:3 (800×602, 1232×928).
- **What holds it together is the frame,** not the art:
  - the same cream panel and dark-green serif;
  - the same corner radius;
  - the same gradient under titles.
- **INFERRED:**
  - The images were made with an image model. 1232×928 is a Midjourney 4:3 size, and no illustrator is credited.
  - The set was last refreshed around February 2024.

## 3. What we take, and what we change

| Pi | Hi |
|---|---|
| Cards are *invitations*: generic topics, the same for everyone | Cards are *keepsakes of the user's own life*: one per moment that matters (an event, a conversation, a spark, a note). A card can also invite: tap and continue it. |
| Many styles, one frame | **One brush, one frame**, varied palette and subject. Owner ask: watercolor, the same strokes, warm. Tested (section 5): one fixed style prompt holds the hand steady across subjects. |
| Short 2–5 word titles, no body on the card | Same. A card carries at most one short line; usually none (the picture is the label). |
| Saturated, dense images edge to edge | Watercolor with **about 40% blank paper inside the image**, so the card itself carries *ma* (Hara's emptiness as a vessel). The Home stays mostly paper; the cards are the only colour. |
| Cream + dark green + serif | Keep our palette: `#F7F8FB` / white paper, `#0D0D0F` ink, red only for "waiting for you". Typography: see section 6, question 4. |

Why this answers "light, not like work": the colour and warmth come from pictures, not from text or UI chrome. A picture is read in a glance (Fukasawa: without thought), and the blank space now holds something (Hara: a vessel, not an absence). The earlier v4 rule "no cards on Home" (10-concept-emptiness C2) is amended:
- no *UI* cards or chips;
- picture cards are allowed;
- at least half the screen is still paper.

## 4. Generation (tested 2026-12-04)

- **Service.** Gravitex, OpenAI-compatible `POST /v1/images/generations`, model `gpt-image-2.6-sunburst` (also `gpt-image-2.5-sunburst` and `-flare` variants). The key is only in `~/.config/anethi/secrets.env`; it is never committed or printed.
- **Cost and speed.** 1024×1024 took 44–69 s per image; 1,756–3,122 image output tokens. The PNG is about 1.7 MB; store it as a 512 px HEIC/JPEG of about 50–80 KB.
- **Style lock (the prompt prefix used):**
  - "Small square watercolor illustration in one consistent hand: loose wet-on-wet washes, soft blooms and visible brush strokes, cold-press paper grain, slightly uneven pigment edges, light pencil underdrawing showing in places."
  - "Warm, gentle, cozy mood; a single quiet subject with generous white paper around it (about 40% blank), no people's faces in detail, no text, no letters, no logos, no frame."
  - Then one line: palette plus subject.
- **Result.** Four subjects (dawn alarm clock, paper boat, two chairs by a window, car in a garage) came out in the same hand, each with its own palette. See `artifacts/cards/sheet.png`.
- **Implications:**
  - Cards are made in the background, never in the input path.
  - A placeholder ("blank paper, a wash blooming in") shows while one is painting.
  - Prompts are built on the phone from the item's *kind and a scene*, never from its text (section 6, question 3).
- **Key handling (owner: "the user may change it, but cannot copy it"):**
  - Dev builds inject the key like DeepSeek (Secrets.xcconfig, gitignored) into the Keychain.
  - Settings shows "Built-in key · Replace with your own"; the key value is never displayed or exported.
  - Caveat: a key inside an app binary can be extracted by a determined person. Before a public release, route image calls through our relay on emax (per-device quota, key never on the phone).

## 5. The smiley (owner item 1)

- **Current state.** The app uses the official `anet-smiley-dark.svg`, byte-identical (`Assets/Brand.xcassets/AnetSmiley`). The light face is not used yet; it belongs on light backgrounds in the app.
- **At 24 pt and below** (Dynamic Island compact and minimal) the network lines and small nodes turn into noise.
- **Proposal (`artifacts/brand/small-simplified.svg`).** A small-size mark, used at 24 pt and below only:
  - the same ring and tail, thicker;
  - the three red corner nodes;
  - the face (two eyes and the smile).
  - It reads at 16 pt.
- **Pixel 16×16 draft.** Noisier; kept as an option.
- **Decision on device:** compare both in the real island before choosing.

## 6. Open questions for the owner

1. Art: watercolor as tested, or Pi-like gouache?
2. Which moments get a card, and how many per day?
3. Privacy: generation sends a *scene* (for example "two chairs by a window, dusty rose") to an outside service. It never sends the note text, names or numbers. On by default with a one-time explanation, or off until turned on?
4. Type: stay with Geist (sans), or add a serif for card titles?
