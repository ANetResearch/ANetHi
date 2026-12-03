# MODEL-V2 report: shipping Gemma-3-270M cut 10 (c10) on the shared serializer

Branch `p2/model2`. Contract: `docs/design/intent/00-spec.md`. Earlier report: `runs/final/report.md` (TRAIN). Tools and how to rerun: `tools/jev/README.md`.

## 0. Read this first

**STATUS: partly incomplete, because the Mac was unusable for most of this run.** From about 18:45 CST the Mac (`ssh mac`) could not fork: user `ink` was at `kern.maxprocperuid` (4000; one diagnostic that got through showed 4204 processes, 3325 of them the same iOS 27.2 simruntime command, i.e. a runaway simulator process of some other stream). Almost every ssh session failed with `exec request failed on channel 0` / `fork failed`. I did not kill other workers' processes. What exists and what does not:

| done | not done (needs the Mac) |
|---|---|
| serializer unified, Python passes the Swift golden byte for byte (42 Python tests) | Core ML numbers for val / gold / gold-B of the *retrained* c10 (below: torch fp32 HandLM numbers instead, labelled as such) |
| 10 of 23,000 bodies changed, so c10 retrained (CPU, identical recipe) and recalibrated | latency of the retrained weights (below: the same architecture with the first c10 weights, measured earlier; latency does not depend on weight values) |
| Core ML export (int8, single enumerated-shape package and multi-function package) from the retrained weights; HandLM vs HF fp32 parity 8.5e-5 | `golden-logits` Core ML probabilities (`probs_coreml`), hence the committed goldens/fixtures for c10 and the Swift tests (`scripts/mac.sh test kit/app`, `build-sim`) were not run |
| shape-strategy investigation of the 85 ms GPU anomaly (Mac, measured before the outage) | the package swap in `/data/projs/anet-ios-models` (C) was **not** done on purpose: the Swift fixtures would break without the new Core ML goldens |
| Gemma Terms of Use notice, pass-through, in-app licences screen | |
| gold-B evaluation (torch fp32) | |

If this report is not updated by a later commit, run `tools/jev/package.py --run v2-g10 --variant int8multi` after the Mac recovers (steps in README).

- **Model**: Gemma-3-270M (`unsloth/gemma-3-270m-it` mirror), first 10 of 18 layers, LoRA r16 merged, int8 per-channel, 91.3 MB (92.0 MB as the multi-function package). Same recipe as `final-g10` (5 epochs, lr 3e-4 / 5e-4, CPU, 24 threads, 26 min), trained on the train rows re-serialised with the unified serializer. `tokenizer.json` is byte-identical to the c6 one.
- **Honesty about the gold numbers**: c10 was chosen (lead decision A) after its gold score was known, so `gold` below is contaminated and over-optimistic. The clean estimate is **gold-B** (416 rows written and reviewed by another worker; used here only for this report, no threshold, shape or packaging decision looked at it).
- **Headline (torch fp32, not yet Core ML)**: val 0.987, gold 0.927 (contaminated), **gold-B 0.961 macro-F1**; under the shipped policy gold-B starts 56 tasks of which **5 are wrong (task precision 0.911)**, gold 81 / 4 wrong (0.951). The 0.95 task-precision target is **not met on the clean set**: with spec-default thresholds the guarantee "never start a task below its threshold" does not give 95% precision on text it has not seen. Thresholds were not touched (they were not chosen on gold or gold-B; val is too easy to give a principled change).
- **The 85 ms cpuAndGPU anomaly is explained and fixable** (section 5): with `EnumeratedShapes` the GPU re-specialises the graph every time the input shape changes (about 145 ms per switch); three static shapes in one multi-function package make GPU 3-4 ms and the Neural Engine 1.5 ms at L=64 with no switch penalty, CPU 3.5 ms instead of 5.3. The runtime was extended (optional `functions` in `jev.json`, `JevDecider` loads one function per shape); that Swift change has **not been compiled or run** (Mac outage).

## 0.1 Core ML results and the shipping decision (lead, 2026-12-03, after the Mac recovered)

Core ML, multi-function int8 package of the retrained weights (`HiIntent-int8multi`, weight.bin sha256 `ffd48567…`), Mac M5 Pro, scored with `evaltools.py gold` against the same labels:

| set | units | macro-F1 | policy macro-F1 | tasks started | wrongly | task precision |
|---|---|---:|---:|---:|---:|---:|
| val (2303) | CPU_ONLY | 0.9870 | 0.9857 | 303 | 1 | 0.997 |
| gold (618, contaminated) | CPU_ONLY | 0.9289 | 0.9291 | 80 | 3 | 0.963 |
| **gold-B (416)** | CPU_ONLY | **0.9590** | 0.9540 | 56 | 5 | **0.911** |
| val / gold / gold-B | CPU_AND_NE | identical to CPU_ONLY to 3 decimals (policy F1 on val 0.9861) | | | | |

Core ML matches the torch fp32 numbers above (gold-B 0.959 vs 0.961); CPU and Neural Engine give the same decisions.

Resident memory (process RSS on the Mac, Python + Core ML, base 76 MB), after load + one predict:

| units | one function (L64) | all three functions |
|---|---:|---:|
| CPU_ONLY | 288 MB | 529 MB (each function adds ~120 MB: weights are **not** shared on CPU) |
| CPU_AND_NE | 384 MB | 409 MB (shared); first load ~5 s per function (ANE compile, cached by the OS afterwards) |

**Decision (lead):**
- Ship the **single enumerated-shape int8 package on CPU_ONLY**: about 5 ms per decision, one copy of the weights.
- The multi-function package saves milliseconds nobody perceives. It either triples CPU memory or needs the Neural Engine, which costs about 100 MB more and a slow first compile.
- The `functions` support in `JevConfig`/`JevDecider` stays (compiled and kit-tested) for a later A15 measurement on the Neural Engine.

**Task precision 0.911 on gold-B** is below the 0.95 target. The 5 wrong starts are guideline-borderline rather than harmful:
- "订三月去东京的机票", "book flights for March" and "检查一下备份有没有跑": labelled remind.
- "send it to Aria" after a finished task: labelled reply.
- "how do I clean up my Downloads folder on a Mac": labelled chat.

A started task is visible on the Stage, can be changed for 5 s, and every side effect still needs approval at risk >= 1. Thresholds stay at the spec defaults until real usage gives a principled basis.

## 1. What changed in the data path

1. `tools/jev/serialize.py` now follows spec section 12 DECISION-CORE exactly (trim and fold NBSP / U+3000, trim before turning newlines into ` / `, att merged and canonicalised, scene deduplicated). `tests/test_serialize.py::test_matches_swift_golden` runs `Packages/HiKit/Tests/HiIntentTests/Fixtures/serialize-golden.jsonl` (65 cases) byte for byte.
2. Re-serialising every train and val row with the new function: **10 bodies change** (9 of 20,696 train, 1 of 2,303 val). All ten are OCR text that ended with a newline: the old function left a dangling ` /` (`ocr="... / Wed /"`), the new one does not. No NBSP / U+3000 occurs in the generated data.
3. Because training bodies changed, c10 was retrained with the same recipe and recalibrated (`v2-g10`). Effect: val macro-F1 0.9861 -> 0.9870, gold (torch fp32) 0.9288 -> 0.9272, mode temperature 2.08 -> 2.13. That is noise-level, as expected for 10 rows, and shows the retrain did not hurt.
4. `golden-tokens.jsonl` regenerated (1 of 200 bodies differs: the full-width test text now has U+3000 folded to a space). The `withKnownIssue` marker in `serializerMatchesGoldenBodies` is removed and the end-to-end golden loop no longer skips rows.

## 2. Results

### Summary (torch fp32 HandLM on CPU; NOT Core ML)

| set | n | macro-F1 | accuracy | where acc | affirm acc | ECE mode | ECE where | ECE affirm | policy macro-F1 | fallback rate | tasks started | wrongly | task precision |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| val | 2303 | 0.9870 | 0.9870 | 0.990 | 0.993 | 0.003 | 0.004 | 0.006 | 0.9865 | 0.008 | 303 | 1 | 0.997 |
| gold | 618 | 0.9272 | 0.9272 | 0.966 | 0.856 | 0.043 | 0.028 | 0.078 | 0.9275 | 0.028 | 81 | 4 | 0.951 |
| goldb | 416 | 0.9613 | 0.9615 | 0.947 | 0.967 | 0.025 | 0.048 | 0.055 | 0.9564 | 0.014 | 56 | 5 | 0.911 |

### Per-class F1 (mode head)

| set | note | remind | recall | chat | task | reply | app |
|---|---:|---:|---:|---:|---:|---:|---:|
| val | 0.989 | 0.986 | 0.993 | 0.978 | 0.979 | 0.985 | 0.998 |
| gold | 0.934 | 0.943 | 0.966 | 0.893 | 0.901 | 0.926 | 0.929 |
| goldb | 0.962 | 0.946 | 0.991 | 0.966 | 0.922 | 0.967 | 0.975 |

### Per-class F1 under the shipped policy (thresholds + safer fallback + reply needs a stage)

| set | note | remind | recall | chat | task | reply | app |
|---|---:|---:|---:|---:|---:|---:|---:|
| val | 0.988 | 0.985 | 0.994 | 0.980 | 0.979 | 0.985 | 0.995 |
| gold | 0.945 | 0.943 | 0.977 | 0.878 | 0.906 | 0.926 | 0.917 |
| goldb | 0.955 | 0.946 | 0.983 | 0.966 | 0.903 | 0.967 | 0.975 |

### Confusion matrix, val (in-distribution, 2,303 rows; the same rows fit T) (rows gold, columns predicted)

| gold \ pred | note | remind | recall | chat | task | reply | app | row recall |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| note | 326 | 1 | 0 | 3 | 1 | 0 | 0 | 0.985 |
| remind | 1 | 322 | 0 | 2 | 2 | 1 | 0 | 0.982 |
| recall | 0 | 0 | 337 | 1 | 0 | 2 | 0 | 0.991 |
| chat | 1 | 0 | 0 | 360 | 1 | 2 | 0 | 0.989 |
| task | 0 | 2 | 1 | 5 | 306 | 0 | 0 | 0.975 |
| reply | 0 | 0 | 1 | 1 | 1 | 295 | 0 | 0.990 |
| app | 0 | 0 | 0 | 0 | 0 | 1 | 327 | 0.997 |
| precision | 0.994 | 0.991 | 0.994 | 0.968 | 0.984 | 0.980 | 1.000 | |

### Confusion matrix, gold (618 rows; CONTAMINATED: c10 was chosen after seeing gold) (rows gold, columns predicted)

| gold \ pred | note | remind | recall | chat | task | reply | app | row recall |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| note | 78 | 2 | 0 | 3 | 0 | 1 | 0 | 0.929 |
| remind | 0 | 83 | 0 | 2 | 2 | 1 | 0 | 0.943 |
| recall | 1 | 0 | 84 | 3 | 0 | 0 | 0 | 0.955 |
| chat | 0 | 0 | 2 | 79 | 0 | 5 | 3 | 0.888 |
| task | 1 | 3 | 0 | 1 | 77 | 2 | 5 | 0.865 |
| reply | 3 | 0 | 0 | 0 | 0 | 87 | 0 | 0.967 |
| app | 0 | 0 | 0 | 0 | 3 | 2 | 85 | 0.944 |
| precision | 0.940 | 0.943 | 0.977 | 0.898 | 0.939 | 0.888 | 0.914 | |

### Confusion matrix, gold-B (clean: written after the choice, never used for any decision) (rows gold, columns predicted)

| gold \ pred | note | remind | recall | chat | task | reply | app | row recall |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| note | 63 | 1 | 0 | 2 | 0 | 0 | 0 | 0.955 |
| remind | 0 | 53 | 0 | 0 | 3 | 2 | 0 | 0.914 |
| recall | 0 | 0 | 57 | 0 | 0 | 0 | 1 | 0.983 |
| chat | 0 | 0 | 0 | 57 | 1 | 1 | 0 | 0.966 |
| task | 2 | 0 | 0 | 0 | 53 | 0 | 2 | 0.930 |
| reply | 0 | 0 | 0 | 0 | 1 | 59 | 0 | 0.983 |
| app | 0 | 0 | 0 | 0 | 0 | 0 | 58 | 1.000 |
| precision | 0.969 | 0.981 | 1.000 | 0.966 | 0.914 | 0.952 | 0.951 | |

### Accuracy slices, gold

- lang: en 0.908 (n=217), mixed 0.968 (n=125), zh 0.924 (n=276)
- via: share 0.918 (n=49), shortcut 0.938 (n=16), typed 0.915 (n=426), voice 0.969 (n=127)
- stage: agent_ask 1.000 (n=25), answer 0.854 (n=41), approval 1.000 (n=26), chat 1.000 (n=19), none 0.932 (n=395), note 0.915 (n=59), task_done 0.806 (n=36), task_running 1.000 (n=17)

### Accuracy slices, goldb

- lang: en 0.960 (n=149), mixed 0.962 (n=79), zh 0.963 (n=188)
- via: share 0.952 (n=83), shortcut 1.000 (n=5), typed 0.954 (n=240), voice 0.989 (n=88)
- stage: agent_ask 1.000 (n=13), answer 0.939 (n=33), approval 1.000 (n=15), chat 0.917 (n=24), none 0.959 (n=269), note 1.000 (n=20), task_done 0.952 (n=21), task_running 1.000 (n=21)

### Worst confusions, gold

- gold `chat` predicted `reply`: 5
    - [answer] 'lol ok but seriously how long for a soft egg'
    - [answer] '这个bug是什么原因' (ocr: 'TypeError: undefined is not an object (e')
    - [note] '这个点什么好' (ocr: '招牌 担担面 28 / 红油抄手 22 / 酸辣粉 25 / 冰粉 8')
- gold `task` predicted `app`: 5
    - [none] '删掉 /tmp 里的旧日志'
    - [none] 'open the Q4 approval deck on my laptop'
    - [note] 'delete the old logs in /tmp'
- gold `app` predicted `task`: 3
    - [none] '导出export我的数据'
    - [none] 'make the text bigger'
    - [none] '导出我的数据'
- gold `task` predicted `remind`: 3
    - [none] 'start a return for the package on Amazon'
    - [none] '帮我把房租交了'
    - [none] '给王总发邮件 说明延期'
- gold `chat` predicted `app`: 3
    - [none] 'dark mode是什么'
    - [none] '深色模式是什么'
    - [none] '怎么切换语言'
- gold `reply` predicted `note`: 3
    - [answer] 'this is the error' (ocr: 'Traceback (most recent call last): KeyEr')
    - [answer] '就是这个报错' (ocr: 'Error: ENOENT: no such file or directory')
    - [task_done] 'use this logo' (ocr: 'Northwind')
- gold `note` predicted `chat`: 3
    - [none] 'good spot for the offsite'
    - [none] '咖啡豆快没了'
    - [none] 'B3'
- gold `recall` predicted `chat`: 3
    - [none] 'Priya是不是更喜欢async updates'
    - [none] 'does Priya prefer async updates or standups'
    - [none] '嗯 我停在哪来着'

### Worst confusions, goldb

- gold `remind` predicted `task`: 3
    - [none] '订三月去东京的机票'
    - [none] '检查一下备份有没有跑'
    - [none] 'book flights for March'
- gold `task` predicted `note`: 2
    - [answer] '总结这段文字：本季度用户增长放缓，主要原因是获客成本上升，渠道效率下降，同时老用户留存略有改善。'
    - [none] '帮我 summarize 这个 thread：Aria: 周四可以 / Kevin: 周四我 OOO / Aria: 那周五 10点 / Kevin: ok'
- gold `note` predicted `chat`: 2
    - [none] '这篇不错'
    - [none] 'out of milk again'
- gold `remind` predicted `reply`: 2
    - [chat] 'dont forget keys'
    - [chat] '回复房东'
- gold `task` predicted `app`: 2
    - [none] '帮我回她 说收到了' (ocr: 'Aria 15:21 周四的会改到下午4点了 / Me 15:22 好的 / A')
    - [none] '把这页 translate 成中文' (ocr: '7.2 Either party may terminate this Agre')
- gold `reply` predicted `task`: 1
    - [task_done] 'send it to Aria'
- gold `recall` predicted `app`: 1
    - [none] '审批里现在有什么'
- gold `chat` predicted `task`: 1
    - [none] 'how do I clean up my Downloads folder on a Mac'

### Calibration (val, per head)

| head | n | T | ECE before | ECE after | NLL before | NLL after |
|---|---:|---:|---:|---:|---:|---:|
| mode | 2303 | 2.128 | 0.0097 | 0.0035 | 0.065 | 0.042 |
| where | 314 | 2.477 | 0.0090 | 0.0044 | 0.060 | 0.035 |
| affirm | 298 | 2.268 | 0.0082 | 0.0063 | 0.061 | 0.036 |

### Thresholds (val, calibrated probabilities)

| mode | found on val | shipped | predicted | acted | precision at threshold | coverage |
|---|---:|---:|---:|---:|---:|---:|
| note | 0.3 | 0.6 | 328 | 326 | 0.997 | 0.985 |
| remind | 0.3 | 0.6 | 325 | 324 | 0.994 | 0.988 |
| recall | 0.3 | 0.6 | 339 | 338 | 0.994 | 0.994 |
| chat | 0.3 | 0.5 | 372 | 369 | 0.973 | 1.014 |
| task | 0.3 | 0.8 | 311 | 303 | 0.997 | 0.965 |
| reply | 0.3 | 0.6 | 301 | 300 | 0.983 | 1.007 |
| app | 0.3 | 0.75 | 327 | 326 | 1.000 | 0.994 |

### Core ML vs torch fp32 (500 val rows, calibrated probabilities)

| compute units | mode agree | where agree | affirm agree | max abs prob diff (mode) | mean abs prob diff (mode) | macro-F1 Core ML | macro-F1 torch |
|---|---:|---:|---:|---:|---:|---:|---:|


Notes on reading the tables: the val temperatures and thresholds were fitted on val, so val ECE is in-sample. Gold-B ECE (0.025 mode) is the honest calibration number. The policy columns apply spec thresholds (note .6, remind .6, recall .6, chat .5, task .8, reply .6, app .75), the "safer of the top two" fallback and "reply is impossible with an empty stage".

## 3. Weaknesses, honestly

- **Task precision under the policy is below 0.95 on unseen text** (gold-B 0.911, 5 of 56). The wrong starts on gold-B are `remind -> task` for bare imperatives ("book flights for March", "订三月去东京的机票", "检查一下备份有没有跑") `reply -> task` ("send it to Aria" with a finished task) and `chat -> task` ("how do I clean up my Downloads folder on a Mac"). The spec's own labelling rule (GOLD-REVIEW (c)) makes these `remind` unless the user addresses the assistant, which is exactly the line the model blurs. The safety net is the policy (a task below 0.8 is never started) and the app's draft/approval step before anything with an effect; I did not raise the task threshold because no principled evidence exists (val cannot show it, gold and gold-B are not allowed to tune it).
- `task` is the weakest class on both sets (F1 0.90 / 0.92), mostly confused with `app` (deleting files, "open the Q4 approval deck on my laptop", "帮我回她 说收到了" with a chat screenshot) and with `remind`.
- `chat` vs stage: with something on the stage, a question about it is read as `reply` ("lol ok but seriously how long for a soft egg", "这个点什么好" with a menu screenshot) and questions *about* settings as `app` ("dark mode是什么", "怎么切换语言").
- Questions about own records phrased without a verb: `recall -> chat` ("Priya是不是更喜欢async updates", "嗯 我停在哪来着"). Short notes read as chat: "咖啡豆快没了", "good spot for the offsite", "out of milk again".
- Stage `task_done` is the weakest stage on gold (0.81), `answer` 0.85.
- `affirm` is the least reliable head (gold accuracy 0.856); it only pre-selects, as the spec says.
- The big gap val (0.987) vs gold (0.927): the generated training and val data are more regular than hand-written text. Gold-B (0.961) shows the real gap is smaller than gold suggested, but gold-B was written by the same family of annotators and is not a user sample: **no number here is a measurement on real user text**.
- fp16 / int8: the Gemma residual stream peaks at 86,474 in fp32 for this model, so the export scales it by 1/16 (largest power of two with peak <= 10000, see TRAIN report section 5). HandLM fp32 vs HF fp32 max logit difference 8.5e-5.

## 4. Calibration

See the calibration tables in section 2 (val, per head). Temperatures are in `jev.json`; thresholds are the spec defaults (every mode already reaches the precision target at 0.30 on val).

## 5. Latency and the 85 ms cpuAndGPU anomaly (Mac)

**Source of these numbers**: measured on the Mac with the c10 weights of the first run (`final-g10`), architecture identical to the retrained model, 91.3 MB int8. Random gold-row lengths (p50 of the bucket 64, about 10% of requests in the 128 bucket, in random order), 200 calls after warm-up, Python `coremltools` predict (a few tenths of a ms of overhead). The Mac was shared and busy (load average 14-23 while measuring), so absolute values are a little pessimistic. Not an iPhone: the A15 numbers are still unmeasured.

| strategy | units | load s | first call 64 / 128 / 256 (ms) | steady p50 L=64 / 128 / 256 (ms) | mixed lengths p50 / p90 / mean (ms) |
|---|---|---:|---|---|---|
| enum | cpu_only | 0.5 | 23.7 / 14.4 / 21.4 | 5.31 / 8.8 / 15.24 | 5.66 / 14.57 / 7.97 |
| enum | cpu_and_gpu | 0.59 | 195.6 / 149.1 / 146.6 | 3.1 / 3.41 / 4.19 | 3.65 / 144.37 / 31.01 |
| enum | cpu_and_ne | 17.53 | 85.2 / 57.1 / 98.7 | 24.12 / 44.88 / 88.08 | 23.64 / 42.6 / 28.56 |
| enum | all | 17.13 | 2154.8 / 405.9 / 289.6 | 6.23 / 6.9 / 10.76 | 9.81 / 336.19 / 83.75 |
| enumfine | cpu_only | 0.48 | 21.7 / 14.4 / 21.5 | 5.31 / 8.3 / 14.94 | 5.38 / 12.73 / 7.53 |
| enumfine | cpu_and_gpu | 0.59 | 180.5 / 157.3 / 149.0 | 3.46 / 7.3 / 9.04 | 4.48 / 147.2 / 34.49 |
| enumfine | cpu_and_ne | 17.86 | 107.5 / 79.4 / 133.0 | 25.09 / 45.45 / 87.2 | 29.67 / 54.44 / 36.44 |
| fixed | cpu_only | 1.48 | 16.3 / 14.3 / 21.2 | 3.56 / 6.52 / 12.94 | 3.54 / 3.66 / 3.85 |
| fixed | cpu_and_gpu | 1.28 | 133.4 / 175.1 / 167.5 | 3.08 / 3.46 / 4.38 | 4.19 / 5.2 / 4.38 |
| fixed | cpu_and_ne | 13.7 | 2.9 / 3.1 / 6.1 | 1.45 / 2.19 / 4.19 | 1.39 / 1.84 / 1.47 |
| fixed | all | 16.77 | 207.3 / 5.6 / 6.0 | 1.68 / 2.52 / 4.98 | 1.47 / 1.92 / 1.57 |
| multi | cpu_only | 2.06 | 28.4 / 14.0 / 20.7 | 3.55 / 6.5 / 13.13 | 3.53 / 3.64 / 3.84 |
| multi | cpu_and_gpu | 2.15 | 276.9 / 194.6 / 178.4 | 3.06 / 3.35 / 4.13 | 4.1 / 4.73 / 4.06 |
| multi | cpu_and_ne | 14.46 | 8.8 / 6.3 / 5.6 | 1.47 / 2.23 / 4.14 | 1.46 / 1.51 / 1.53 |
| multi | all | 15.07 | 22.6 / 5.0 / 5.1 | 1.47 / 2.23 / 4.14 | 1.38 / 1.51 / 1.46 |
| range | cpu_only | 0.41 | 11.2 / 9.2 / 16.2 | 5.31 / 8.43 / 15.21 | 5.95 / 8.09 / 6.45 |
| range | cpu_and_gpu | - | - | - | failed: process aborted: MPSGraphExecutable.mm failed assertion 'MLIR pass manager faile |
| range | cpu_and_ne | 4.81 | 13.5 / 9.2 / 16.5 | 5.94 / 8.62 / 16.42 | 5.65 / 7.37 / 6.23 |


What this shows:

- **Cause of the anomaly.** With `EnumeratedShapes` the GPU path (MPSGraph) re-specialises the graph whenever the input shape changes: a request in the 128 bucket after one in the 64 bucket costs about 145 ms (p50 of the 128-bucket requests in the mixed run is 144 ms), while repeating one shape is 3-4 ms. A stream of real requests alternates between 64 and 128, so the average looks like 30-85 ms. The Neural Engine with enumerated shapes is simply slow (24 / 45 / 88 ms at L=64 / 128 / 256: the model is not placed on the ANE), and `all` is erratic (first call 2.2 s, mixed p90 336 ms). `enumfine` (six buckets) is no better; `range` (RangeDim) falls back to CPU speed on the ANE and **aborts the process** on the GPU (MPSGraph assertion `MPSCommonRuntimeCanonicalization`), so it is not usable.
- **Static shapes fix all of it.** Three separate fixed-shape packages, or one **multi-function package** (`ct.utils.MultiFunctionDescriptor`, functions `L64`, `L128`, `L256`, weights shared so the package is 92.0 MB, not 3 x 91 MB): mixed-length p50 / p90: CPU 3.5 / 3.6 ms, GPU 4.1 / 4.7 ms, ANE 1.46 / 1.51 ms, `all` 1.4 / 1.5 ms. No shape-switch penalty on any unit. First call per function: GPU 180-280 ms (graph build), ANE 5-9 ms after a 14 s load (compile), CPU 14-28 ms.
- **Shipping choice.** The package built for shipping is the multi-function one (`HiIntent-int8multi`, `jev.json` has `"functions": {"64":"L64","128":"L128","256":"L256"}`). The default compute unit stays `cpuOnly` (3.5 ms mixed; the Mac target is 15 ms), so nothing about the app's behaviour depends on the ANE. Whether `cpuAndNeuralEngine` is also fast on the A15 and what the first-launch ANE compile costs on a phone must be measured on the device (`-HiFixture jev-bench`); nothing here predicts it. The Mac ANE load (14 s) is a one-off compile that Core ML caches.
- **Risk of this choice**: it needs the runtime change below. If it turns out to be a problem on device, the single enumerated-shape package (`HiIntent-int8.mlpackage`, same `jev.json` without `functions`) works with the old runtime unchanged.

Runtime change (`Packages/HiKit/Sources/HiIntent/JevConfig.swift`, `JevDecider.swift`, one test): optional `functions` in `jev.json` (shape -> function name; validated: one per shape); when present `JevDecider` loads the compiled model once per shape with `MLModelConfiguration.functionName` and `run` picks the function of the padded shape; without it nothing changes. **Not yet compiled or tested** (see status).

## 6. Licence (lead decision D)

Added to `THIRD-PARTY-NOTICES.md` (bilingual) and to the in-app Licences drawer (Gemma 3 row plus the notice and the Prohibited Use Policy pointer, en and zh-Hans in `V4Pages.xcstrings`), full texts under `tools/jev/legal/` (Gemma Terms of Use, last modified 2026-04-01 on the page copied 2026-12-03; Prohibited Use Policy, last modified 2024-02-21; one-line `NOTICE.txt`). `fetch-models.sh` and `package.py` put these three files next to the weights, so they travel inside the app bundle folder `HiIntent/`. **What the closed-source app must do** (Terms section 3.1/3.2; summary, not legal advice, please have counsel read it):

1. Shipping the fine-tuned model inside the app is a *Distribution* of a *Model Derivative*. Allowed commercially; conditions: (a) give each recipient a copy of the Terms (bundle file + in-app notice with the link), (b) accompany the files with a Notice text file reading "Gemma is provided under and subject to the Gemma Terms of Use found at gemma.ai/resources/terms" (done), (c) say prominently that the files were modified (done: `NOTICE.txt`, notices file, in-app text).
2. **Use-restriction pass-through** (the part code cannot do): the app's own Terms of Use / EULA must contain, as an enforceable provision, the restrictions of the Gemma Prohibited Use Policy for the model, and users must be told. The in-app Licences screen is notice only; the product's Terms of Use text must carry the clause. This is open for the product owner.
3. The app code stays closed: the Terms cover the model files, not the code that calls them, and allow additional terms that do not conflict. Do not use Google's or Gemma's name as the product name or imply endorsement.
4. Google may restrict use it believes violates the Terms and can terminate for breach (then all copies must be deleted). Re-check the Terms and the Appendix list of covered models on every model update. The Terms also treat models distilled from Gemma outputs as Model Derivatives.
5. Fallback with no such conditions: Qwen3-0.6B cut 4 (Apache-2.0, 117.6 MB, gold 0.899) from the first TRAIN report.

## 7. Package and where things are

- `cmax:/data60T/anethi-jev/runs/v2-g10/`: `final.pt`, `calibration.json`, `export/` (`HiIntent-int8.mlpackage`, `HiIntent-int8multi.mlpackage`, fp16, int4b32, `jev-*.json`, goldens without Core ML probabilities), `shapes/`, `evalin/`, `macout/` (torch logits). Copied on Ink93 scratch only; **`/data/projs/anet-ios-models/HiIntent` is still the c6 package** (see status).
- Committed here: `tools/jev/serialize.py` + tests, shape / eval / report tools, `tools/jev/legal/`, this report and `results-torch/`, `train.log`.
- `jev.json` for the shipping package is `export/jev-int8.json` plus `"functions"` (made by `package.py --variant int8multi`).

## 8. Reproduce

```
cmax:  train.py --bb gemma3-270m --cut 10 --mode lora --epochs 5 --name v2-g10   (CUDA_VISIBLE_DEVICES= JEV_DEVICE=cpu JEV_THREADS=24)
       calibrate.py --name v2-g10 ; export.py --name v2-g10 ; export_shapes.py --name v2-g10 --variants multi enum
       evaltools.py inputs --name v2-g10 --split <split> --gold gold.reviewed.jsonl goldb.reviewed.jsonl <split>/val.jsonl --gold-name gold goldb valall --out runs/v2-g10/evalin
Mac:   mac_eval.py acc [--multi] ... ; mac_shapes.sh ... (one process per variant:units)
cmax:  evaltools.py parity|gold ... ; report_v2.py --dir results --out tables.md ; shapes_report.py
Ink:   package.py --run v2-g10 --variant int8multi --gold-f1 <gold-b macro-F1>
```
