# 20 · Guided dictation (交互听写采集)

Status: owner decisions 2026-12-03; implementation is phase 3, after the phase-2 router merges.

The goal is to guide the user to give more information and context by voice. Hi does not answer knowledge questions here. Everything runs on the phone and works offline. Nothing leaves the device until the user's chosen action (Keep, a task, …) does what it always does.

## 1. Owner decisions (binding)

| # | Question | Decision |
|---|---|---|
| 1 | Which scenarios matter | **All equally**: (A) a quick memo or to-do on the move; (B) a long recap after a meeting or call; (C) driving; (D) dictating a task at a desk; (E) an idea before sleep; (F) notes about a person. |
| 2 | How capture starts | **Raise the phone and talk.** No button press after opening the app: it opens listening. Design specifically for the iPhone Action Button and recommend it to users. |
| 3 | Entry points and prompt mode | The lead decides and tries several (section 3). |
| 4 | Follow-up questions | **At most 2** per capture, each skippable. |
| 5 | Audio | **Keep the audio**, within a user-set storage cap (200 MB / 500 MB, default 200 MB); the oldest audio is pruned first and transcripts are never pruned. |
| 6 | Language | **Mixed zh/en** (code-switching inside a sentence, for example 那个 deadline 是周五). |

## 2. Flow

```
open / Action Button / Back Tap / Control / Siri
  -> listening at once (orange privacy dot; one large Stop; "Type instead" small)
  -> on-device ASR (SpeechAnalyzer; zh-CN with an English-term lexicon) + VAD
  -> silence >= 300 ms -> turn decision (section 4)
       not finished -> keep listening, show nothing new
       finished     -> intent decision (Jev, text)
                    -> missing-context check for that mode (offline, section 5)
                         nothing missing -> act (Keep / Remind / Task …), stop
                         missing         -> ask ONE short question (max 2 per capture)
                                            -> listen for the answer -> merge -> repeat check
  -> no speech within 4 s of starting -> stop silently, keep nothing
```

## 3. Entry points (try all; measure which people use)

- **Open the app = listening** (new default "Open to: Listen", with Keyboard as the alternative; reuses the existing launch setting). The first time, a one-line explanation and the mic permission.
- **Action Button / 操作按钮** (iPhone 15 Pro and later; the owner's main entry point, 2026-12-04). Call it "Action Button" in English and "操作按钮" in Chinese (Apple's names). One App Intent / Control, "Ask Hi / 问 Hi", is the core; the button is one trigger of it (rumours say 2027 Pro models may fold the button into Camera Control, so nothing may depend on the button itself).
  - Press → the app opens straight into listening: the mic starts before any UI, with a haptic. Locked: Face ID as the phone is raised, then the same. Target ≤ 1 s from press to listening.
  - Speech ends on its own (section 4), or with a second press, which always wins. A press within about 10 s after an answer continues the same conversation.
  - Once listening has started in the foreground, it keeps going if the screen locks (background audio plus a Live Activity). The answer is shown in the app, or spoken when headphones or CarPlay are connected.
  - **Start while locked, without Face ID: not available to third-party apps.** Apple DTS, forum 856176 (Nov 2026): background recording activation was disabled outside CallKit and PushToTalk; any other route "would be considered a bug". AudioRecordingIntent from the Lock Screen fails with `setActive` 561015905 (forum 836958) or "Target is not foreground" (815725). PushToTalk works while locked, but App Review acceptance for an assistant is doubtful.
    - Plan: ship open-to-listen. Try AudioRecordingIntent on a device for each iOS release. Ask App Review about PushToTalk only if the owner wants it.
  - Settings suggests assigning the button, with a one-step guide (Settings > Action Button > Controls > Hi) and a "press it now to test" check.
- **The owner's iPhone 13 Pro Max has no Action Button.** On that phone:
  - **Back Tap** (Accessibility > Touch > Back Tap: double tap -> the "Capture with Hi" shortcut). Settings shows a one-step guide.
  - The Control Center / Lock Screen control (HiControls already has "录一段").
  - "Hey Siri, 用 Hi 记一下" through App Shortcuts.
- **Spoken vs shown question:** spoken with the on-device voice (AVSpeechSynthesizer) when headphones or CarPlay are the audio route, or when the capture started from the Action Button or Back Tap while the screen was locked. Otherwise shown as one line of text. Automatic, no setting.

## 4. Turn decision ("finished, or pausing to think?")

The scenarios differ (A wants a quick stop, B must never be cut off), so the decision adapts instead of using one fixed silence timeout:

- Audio: Smart Turn v3.2 (BSD-2, about 8 MB, Core ML; tools/turn) on the last 8 s gives p_audio(finished).
- Text: a new Noul head `complete` on the text Jev. It reads the partial transcript ("帮我查一下……嗯，我找找订单号" -> not finished) and gives p_text(finished).
- Fusion: proceed when both are above threshold on two consecutive checks.
  - The silence needed grows with how long the user has been talking: about 0.6 s after a short sentence, up to about 2 s in a multi-minute recap.
  - Fillers (嗯, 那个, um) reset the wait.
- The user can always end with a tap or a second Action Button press, and that always wins.
- Thresholds are tuned on the owner's own recordings (section 7), not on the defaults.

## 5. Missing-context questions (offline templates)

- At most 2 questions per capture.
- Each question is skippable: "不用了", "skip", or silence for 4 s.
- No knowledge answers.

| mode | Missing | Question (en / zh) |
|---|---|---|
| remind | no time | When should I remind you? / 什么时候提醒你？ |
| task | no deliverable or deadline | What should it look like, and by when? / 要做成什么样，什么时候要？ |
| task (computer) | no computer paired | Do it on this phone instead? / 改在这台手机上做吗？ |
| note | a person mentioned without a name, or a new person | Who is this about? / 这是关于谁的？ |
| note (recap, long) | no next step | Any next step to remember? / 有下一步要记住的吗？ |

"Missing" comes from ReminderTime, the slot checks on the transcript, and the decided mode. The question set is closed and listed in the copy tables; nothing is generated.

## 6. Audio retention

- Audio is AAC mono at about 32 kbps, stored next to the entry (about 14 MB per hour, so 200 MB holds about 14 hours).
- Settings > Privacy > "Keep recordings": 200 MB (default) / 500 MB / Off.
  - When over the cap, the oldest audio files are deleted and their transcripts remain.
  - The entry shows "audio removed to save space".
- Audio never leaves the phone and is excluded from iCloud backup.

## 7. Tuning data from the owner

A short script of mixed zh/en phrases, each recorded twice: once finished, once stopped mid-thought with a natural pause. Examples: "帮我查一下那个订单" vs "帮我查一下……嗯", "明天三点跟 Aria 开会" vs "明天三点跟……".
- About 40 pairs; recorded in-app through a debug scene.
- Kept on the phone and copied off only by the owner.
- Used only to set the thresholds of section 4.
