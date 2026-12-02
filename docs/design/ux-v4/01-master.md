# ANet Hi UX v4: the interaction master

Status: research doc, 2026-12-02. No code changed. Companion to ux-v3 spec/contract.

Evidence labels used throughout:
- VERIFIED: wording or fact read in a fetched source (URL given).
- INFERRED: my extrapolation, or background knowledge not re-confirmed in this session. Treat as hypothesis and check the primary text before quoting publicly.

Research limits: several primary pages returned 403 (Quartz, Rappler, MoMA, BusinessWorld) or were paywalled (Design Anthology). Quotes below come only from pages that opened. Where a famous line is widely attributed but I could not open it, it is marked INFERRED.

---

## 1. The pick

**Primary master: Naoto Fukasawa (深澤直人).**
**Secondary: Kenya Hara (原研哉)** for emptiness and the margin around the task.
**Motion supplement (not a master): Yugo Nakamura (中村勇吾)**, one idea only (section 4, principle 11).

### Scorecard (1 to 5; weights reflect the owner's brief)

| Candidate | Zen minimalism | Focus on current task | Interaction LOGIC (not style) | Fits iPhone conversational app | Fame | Weighted note |
|---|---|---|---|---|---|---|
| Naoto Fukasawa | 4 | 5 | 5 | 5 | 5 | Behaviour-first. He designs what the hand and body already do. |
| Kenya Hara | 5 | 3 | 3 | 3 | 5 | Best on emptiness; mostly a visual and communication theorist. Weak on gesture and flow. |
| Yugo Nakamura | 3 | 3 | 4 | 4 | 3 | Strong on motion logic; stated outlook is "fun, playful", and fame is lower outside Japan. |
| Hiroshi Ishii | 2 | 3 | 4 | 2 | 4 | Tangible Bits needs physical objects. Little transfers to a glass slab. |
| Takram (Kinya Tagawa) | 3 | 3 | 4 | 3 | 3 | Method and prototyping culture, not a single interaction doctrine. I did not fetch Takram primary material, so this score is INFERRED. |

### Why Fukasawa

1. He is the one candidate whose core doctrine is itself an interaction logic: design should correspond to what people do unconsciously, so the object needs no instruction. That is what "no menus to learn, swipe right to open the menu" asks for.
2. His effect is focus by disappearance. The best object is not noticed; the task is. This is the owner's "let the user focus on the current task" in the owner's own terms.
3. He is famous enough to satisfy "a famous master": MUJI wall-mounted CD player (in MoMA's collection per one secondary source), Super Normal with Jasper Morrison, INFOBAR, Herman Miller / Muji / Issey Miyake collaborations.
4. His rule is testable. "Does the user have to think?" can be run as a hallway test on a build.
5. It resolves the v3 complaint. v3 is loud: big Hi, underlined text actions, a strip entering from the wrong side, citation clutter. All of these ask the user to read and decide. Fukasawa's rule says to remove the need to decide.

### Why Hara as secondary

Fukasawa tells you how to act (behaviour); Hara tells you what to leave around it (emptiness as readiness). Hara's "empty vessel" gives the principled answer to "how much history should show". Almost none: the page stays a receptive vessel for the present.

Rejected as primary: Ishii (physical-object centred), Nakamura (playful, and his own stated aim is to be amused and provoked, which is the opposite of calm), Takram (not a single doctrine).

---

## 2. Source notes

### Fukasawa
- designboom interview, VERIFIED: https://www.designboom.com/?p=5671
  - "the design of an object corresponds to our unconscious movements and the environment that surrounds us."
  - "and that is the idea behind 'without thought.'"
  - "I like when a project doesn't sell my name or my characteristic, when it is just an object that happens to be there" ... "not anonymous, just natural."
  - "what you've missed initially is the essence of what design is all about." (said of noticing a good design only once you use it)
- Wallpaper interview, VERIFIED: https://wallpaper.com/design-interiors/naoto-fukasawa-things-in-themselves-interview
  - "people naturally behave unconsciously, which means they don't care about endless different options"
  - "Good design doesn't appeal to people's conscious behaviour."
  - "you don't need to be aware of its beauty or its ease of use"
- Japanese write-up quoting the designboom interview, VERIFIED as reported by the page, original JP wording not independently checked: https://blakecrosley.com/ja/blog/design-philosophy-naoto-fukasawa
  - 「考えるには時間が必要です。感じることは一瞬でできます」 ("Thinking takes time; feeling takes an instant.")
  - Studio slogan 「行為に溶けるデザイン」 ("design that dissolves into the act").
  - MUJI CD player (1999): the pull cord borrows the pull-chain of a kitchen ventilation fan, so people operate it without instructions. The page itself calls this paraphrase.
- Book: 『デザインの輪郭』 contains a chapter 「行為に溶けるデザイン」 (VERIFIED by search listing, text not read): https://www.nipponsteel.com/company/publications/quarterly-nssmc/pdf/2016_15_18_19.pdf (interview: lasting objects live in people's unconscious). Further reading: Kyoto University `traverse` interview framing his view ecologically (affordance-adjacent; link only, not verified): https://repository.kulib.kyoto-u.ac.jp/dspace/bitstream/2433/259593/1/traverse_12_23.pdf
- Without Thought programme: Metropolis page https://metropolismag.com/programs/without-thought/ (found by search, not read). Workshops are reported to run since 1999 (secondary, unverified).

### Hara
- Philstar, VERIFIED: https://www.philstar.com/ystyle/2018/10/26/1863116/pretty-vacant
  - "I think Muji exists to advise people that 'This is enough' or 'This will do.'"
  - "Emptiness is a universal concept."
  - "But when you perfect that, it's like air."
- MUJI UK story, VERIFIED: https://uk.muji.eu/pages/muji-stories/the-art-of-simple-design.html
  - "Because it is empty, there's a possibility for it to be filled." Emptiness lets people find their own way to use an object.
- Search snippets on the empty vessel (secondary, not read in full): Quartz https://qz.com/quartzy/1140182/mujis-design-philosophy-is-emptiness-not-minimalism-says-kenya-hara reports Hara distinguishing emptiness from minimalism; the paraphrase "To offer an empty vessel is to pose a single question and to be wholly ready to accept the huge variety of answers" and the flag / tea-room examples come via the search summaries (INFERRED attribution until the book is checked). Book: Designing Design (Lars Müller, 2007) https://lars-mueller-publishers.com/designing-design ; WHITE (2008).

### Nakamura (motion only)
- Mynavi interview, VERIFIED (JP): https://news.mynavi.jp/techplus/article/20101223-kotobanodesign5/3
  - 「表面的な動きをデザインするということは、その裏側にある原動力をきちんと認識できている、ということでもある。」
  - 「僕自身は、表面的な動きと原動力の関係性そのものをデザインしていると考えています」
- Design Note Mae interview, VERIFIED (JP): https://designnotemae.substack.com/p/14-cce
  - 「あまり余計なことをしない方がいいという感覚がありますが」(on NHK Design Ah!)
  - 「スコーンと何か抜いたら意外と良いなみたいなことって色々ありますよね。」
- Self-statement, VERIFIED: https://designcommittee.jp/en/member/nakamura_yugo.html ("fun, beautiful, interesting, and exciting"). Basis for not choosing him as the calm primary.

### Ishii
- Tangible Media vision page, VERIFIED: https://tangible.media.mit.edu/vision ("Painted Bits" = GUI; TUI = physical embodiment of digital information). I could not verify the often-cited foreground/background-of-attention language from the CHI '97 paper (the PDF link 404ed). Any use of it is INFERRED.

---

## 3. How the master treats the themes you asked about

| Theme | Fukasawa (primary) | Hara (secondary) |
|---|---|---|
| Emptiness / negative space | Space is where behaviour happens; the object "happens to be there" (VERIFIED). | Emptiness is receptivity: "Because it is empty, there's a possibility for it to be filled." (VERIFIED) |
| Attention and focus | The object leaves attention free for the act: "you don't need to be aware of its beauty or its ease of use" (VERIFIED). | "It's like air" (VERIFIED). Perfection is not noticing. |
| Past / history | INFERRED: Super Normal objects carry the history in their wear, not in labels. The past is a trace on the object, not a display. | INFERRED: the vessel is re-emptied for each use (tea ceremony logic). |
| Hierarchy | One thing is the act; everything else dissolves into it (「行為に溶ける」, reported). | "This is enough" (VERIFIED): stop when sufficient. |
| Affordance and gesture | Use the movement the body already makes; no manual (CD player cord, reported). | n/a |
| Motion and time | "Feeling takes an instant" (reported): response must be felt at once, not read. | INFERRED: slowness and stillness as respect. |
| Sound / haptics | Not covered in what I could read. The cord pull is a tactile cue with an audible result (INFERRED from product). | Hara's later HAPTIC work (INFERRED, not read). |
| Failure states | Not covered in sources. INFERRED from "not anonymous, just natural": a failure should be as ordinary and unalarming as the success. | n/a |

---

## 4. Twelve principles, as testable rules for Hi

Each: principle, source status, Hi rule, test.

**P1. Design for the act the body already performs.**
Source: "corresponds to our unconscious movements" (VERIFIED, designboom).
Rule: the primary gestures are the iOS ones people already do: swipe right from the left edge for the menu, swipe down to dismiss, tap-and-hold to speak. No custom gestures, no onboarding tips.
Test: a first-time tester opens the menu within 5 seconds with no hint. Fail if any coach mark is needed.

**P2. The object shows how it is used; no instruction text.**
Source: CD player pull cord, no manual (reported; INFERRED as principle).
Rule: no "swipe to...", "tap here to..." strings. The composer's field and mic are recognisable by shape; empty-state copy is a greeting, not a manual.
Test: grep the UI strings for imperative help text; allowed list is empty.

**P3. Menu on the left, entered from the left.**
Source: owner request plus P1 (INFERRED application).
Rule: the menu is a left-edge panel. Swipe right from the edge or tap one icon, top-left, to open. Content shifts right by the panel width (or dims). Swipe left, tap outside, or choose an item to close. The right edge is reserved for nothing.
Test: edge swipe from x < 20 pt opens it; no right-side strip exists in the view tree.

**P4. One thing at a time: only the present is drawn.**
Source: "design that dissolves into the act" (reported); "This is enough" (VERIFIED).
Rule: the screen has exactly one primary layer, the current turn: what the user is saying, or the answer being shown, or the approval being asked. Everything else is secondary (P5) or absent.
Test: at any moment a screenshot has at most one element with primary weight (type size or contrast). Count them.

**P5. The past is a trace, not a display.**
Source: INFERRED (Super Normal wear marks; re-emptied vessel).
Rule: history has three tiers. Now: full. Just before: one line, low contrast. Older: collapsed into a single quiet line or reachable only via the menu. Completed commands become one-word receipts. Earlier Ask exchanges fold to their question; the answer reopens on tap.
Test: after 20 turns the first screen shows at most the current turn plus one trace line.

**P6. Emptiness is the default state, not a loading state.**
Source: "Because it is empty, there's a possibility for it to be filled." (VERIFIED).
Rule: an idle screen is a small greeting and the composer, with real margins around them. No cards, suggestions chips, or stats filling the space.
Test: idle screen has no more than 3 visible elements besides the system chrome.

**P7. Hierarchy by weight, not by decoration.**
Source: INFERRED from "not anonymous, just natural" and "it's like air".
Rule: primary = Geist at body size, full foreground. Secondary = same size or smaller, muted-foreground. Tertiary = hidden until asked. No underlines, boxes, colour, or bold for secondary items. Brand red stays reserved.
Test: remove all colour; the hierarchy must still read.

**P8. Decide for the user where there is no real choice.**
Source: "they don't care about endless different options" (VERIFIED, Wallpaper).
Rule: trust levels, redaction and queueing behave by default. Surface a choice only when it changes consequences (approval of an action, unpaired send). Settings holds the rest.
Test: count taps for the common path (speak, send, see answer): must be 1 gesture plus 1 release.

**P9. Citations are footnotes, not furniture.**
Source: INFERRED (P4, P7).
Rule: in the answer text show small superscript-style markers only. Tapping one opens a single sheet or inline expansion for that source with title, date, a two-line excerpt. No "[1] [2]" row and no caption links under the answer. Mark sources with one small icon for kind (note, voice, screenshot, etc.), not text.
Test: an answer with 3 sources adds zero extra lines below it until a marker is tapped.

**P10. Response is felt at once; processing is shown as a state, not a screen.**
Source: "Thinking takes time; feeling takes an instant." (reported).
Rule: every touch gets an immediate change within one frame (press state). Long work (Ask) shows a single quiet indicator inside the response position, then the text streams in. No blocking sheets for waiting.
Test: press-to-visual-change under 100 ms; Ask shows nothing but the indicator until the first token.

**P11. Motion has a cause the user can feel.**
Source: Nakamura, "the relationship between surface motion and its driving force" (VERIFIED, JP).
Rule: every transition is driven by something the user did (a drag, a release, a send). The menu follows the finger and settles with physics; content that was sent moves toward where it is going. No decorative loops. One duration/easing family from Motion tokens.
Test: for each animation, name the cause. If none, delete it.

**P12. Failures are ordinary and quiet.**
Source: INFERRED from "not anonymous, just natural" (VERIFIED quote, extended application).
Rule: failure states look like the normal line of the thread in muted text with one verb, and keep the user's words intact. Unpaired tasks say "Queued" plainly and stay queued. Never imply sent when not sent. No red banners or alerts, except where data could be lost.
Test: kill the network and mic permission; the user's input remains, and the result is one line.

### Extra (optional) rules

**P13. Sound and haptics are a pair with the act (INFERRED).** One light haptic on commit (send, approve), one on mic engage/release; no sound by default. The CD-player cord is a tactile act with an audible result; Hi needs only the tactile half.
**P14. No signature (VERIFIED quote).** The app should not sell itself in the UI: brand mark appears once, small, in the menu header, not on the main page.

---

## 5. Mapping the owner's feedback to rules

| Owner feedback | Rule |
|---|---|
| Menu on the left, swipe right | P1, P3 |
| History need not all show; primary/secondary | P4, P5, P7 |
| Zen-like minimalism, focus on the current task | P4, P6, P8 |
| Citations too ugly | P9, P7 |
| Consistent aesthetic with shadcn / transitions.dev / morphicons | P7, P11 (tokens already exist in HiDesign) |

---

## 6. Reference works to study

1. **MUJI wall-mounted CD player, Fukasawa, 1999.** Pull the cord, the fan-like spin starts and the music plays. No labels; the interaction is borrowed from a fan chain. Study how one gesture carries the whole product. (Reported VERIFIED via https://blakecrosley.com/ja/blog/design-philosophy-naoto-fukasawa.)
2. **Super Normal (Fukasawa with Jasper Morrison, Tokyo 2006; book Lars Müller).** About 200 ordinary objects chosen because daily use proved them. Study as a catalogue of "nothing to notice" and for the way wear becomes a record. (Reported VERIFIED via the same page.)
3. **KDDI INFOBAR, 2003, Fukasawa; UI by Yugo Nakamura.** A phone whose colour-block keys and simple UI made it feel like a tool, not a computer. The Nakamura UI credit is from search snippets (reported); worth a look as the one place both men's work meets. (INFERRED importance.)
4. **NHK "Design Ah!" (デザインあ), Nakamura as interaction/direction.** Subtraction as a method ("sometimes removing something makes it better", VERIFIED quote above). Short, quiet, rule-driven motion; good model for Hi's micro-motion.
5. **MUJI advertising and "Horizon" / "Landscape" campaigns, Hara.** An ad as an empty vessel: the viewer supplies the meaning. Study the margin, not the picture. (INFERRED campaign details; Hara's vessel concept is in the Quartz and MUJI UK sources above.)

---

## 7. Open checks before the owner reads this

- Read Hara's Designing Design chapter on emptiness for exact wording of the vessel quote (currently secondary).
- Confirm the 『デザインの輪郭』 passages (行為に溶けるデザイン; 考えない) for a JP quotation in the in-app About page, if used.
- Takram not researched from primary sources. Revisit only if the team wants a prototype-method reference.
- Nothing here has been user-tested. The tests in section 4 are proposals for QA.
