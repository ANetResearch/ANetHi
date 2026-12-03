# TRAIN report: Jev intent model (final)

Branch `jev/ml`, run 2026-12-03. Contract: `docs/design/intent/00-spec.md`. Scripts and how to rerun: `tools/jev/README.md`.
Per-run detail: `runs/bakeoff/report.md` (full bake-off), `runs/prune/*.md` (vocab pruning), `runs/final/tables-*.md`, `runs/final/calibration-gemma3-c6.md`.

## 0. Read this first

- **Rule-selected model (packaged as `/data/projs/anet-ios-models/HiIntent/`): Gemma-3-270M (mirror `unsloth/gemma-3-270m-it`), first 6 of 18 layers, int8, 68.8 MB.**
  val macro-F1 0.981; **gold macro-F1 0.892 (Core ML int8, macOS CPU), below the 0.90 target**; mode ECE on gold 0.068 (> 0.05 target); task precision on gold 0.936 at the 0.8 threshold (< 0.95).
- Targets met by the rule-selected model: package <= 130 MB (68.8 MB int8, 38.7 MB int4), Mac p50 <= 15 ms at L=128 (5.2 ms CPU, 2.5 ms GPU), ECE after calibration on val 0.004, Core ML vs torch mode argmax agreement 1.000 on 500 val rows on CPU/ANE/GPU.
- **Not verified**: iPhone 13 Pro Max latency (no device allowed), the Swift tokenizer port (goldens provided), anything in the app. All Mac numbers are an M-series Mac, not A15.
- **Gold-informed alternative (see section 7)**: the same recipe with 10 layers (`/data/projs/anet-ios-models/HiIntent-gemma3-c10/`, 91.3 MB int8) reaches gold macro-F1 0.926 and gold mode ECE 0.050 with task precision 0.96, i.e. it meets the gold target. I did **not** select on gold (the rule picked 6 layers from validation numbers before any gold number existed for any config), so choosing c10 now is a decision the lead has to take knowingly: it is informed by gold. An Apache-2.0 fallback (Qwen3-0.6B, 4 layers, `HiIntent-qwen3-c4/`, 117.6 MB) scores gold 0.899.
- **Deviations from the brief**: (1) cmax GPU 1 is unusable ("GPU requires reset", `cuInit` error 100, NVRM assertions in dmesg since boot) and GPU 0 is another job's, so **everything was trained on cmax CPU** (192 cores, AMX bf16), no GPU was touched. (2) The DATA stream had not finished when I started (verification was still running); once it finished I ran `split.py`/`stats.py` here and committed the DATA outputs separately. (3) cmax has ~55 KB/s per TCP stream to the outside and via the jump host, so models were fetched with 64 parallel ranged GETs and packages moved cmax -> Mac with parallel scp chunks.

## 1. Prompt wrapper, label tokens, heads

One forward pass over `prefix + serialize(ctx) + suffix`, left padded; hidden state of the last token (the one after `mode:`), final RMSNorm (initialised from the backbone, trainable), then `Linear(H,12)`: rows 0-6 `mode`, 7-8 `where`, 9-11 `affirm`. Every row is initialised from the original LM-head row of one single-token label word. `where` loss only on `task` rows, `affirm` loss only on `reply` rows (masked cross-entropy). The wrapper lives in `jev.json` (`prefix`, `suffix` and the fixed `prefix_ids`/`suffix_ids`, so a literal `<end_of_turn>` typed by the user is never parsed as a special token: the pruned `tokenizer.json` has no `added_tokens`).

| family | prefix | suffix |
|---|---|---|
| Gemma-3 | `<bos><start_of_turn>user\nClassify the intent of this message.\n` (13 ids) | `\n<end_of_turn>\n<start_of_turn>model\nmode:` (8 ids) |
| Qwen3 | `<|im_start|>user\nClassify the intent of this message.\n` (11 ids) | `\n<|im_end|>\n<|im_start|>assistant\nmode:` (8 ids) |

Label words (all single tokens in every tokenizer, with the leading space; ids in `jev.json` `heads[].label_tokens`): mode ` note remind recall chat task reply app`, where ` phone computer`, affirm ` yes no other`.
Wrapped length on the generated corpus: p50 53, p90 79, p99 114, max 223 tokens (Gemma); share > 64 tokens 21.9%, > 128 0.5%, > 256 0%. Over-long inputs keep the first 64 body tokens plus the tail (rule in `jev.json` `truncate`; covered by goldens).

## 2. Vocabulary pruning (spec 6.6)

keep = tokens seen in the generated data (not gold) + all pure-CJK and ASCII pieces of <= 3 chars + the 256 byte alphabet / byte-fallback tokens + template specials + label tokens + BPE merge-parent closure. The pruned tokenizer is the one used for **training, the bake-off and export**.

| backbone | vocab | kept | merges | identical tokenisation vs original | licence |
|---|---:|---:|---:|---:|---|
| Qwen3-0.6B / 1.7B | 151,669 | 52,972 | 151,387 -> 52,713 | 100.0% | Apache-2.0 |
| Gemma-3-270M (unsloth mirror) | 262,145 | 54,132 | 514,906 -> 87,598 | 95.9% (unseen rare pieces split finer; mean tokens +0.27%) | Gemma Terms of Use (not OSI) |

## 3. Bake-off (spec 6.4)

Data: train 20,696 rows / val 2,303 rows (grouped hold-out of the verified generated data; **gold never touched**). Backbones: Qwen3-0.6B, Gemma-3-270M, Qwen3-1.7B (upper bound). Frozen = Jev head on cached last-token hidden states of the pruned model with the (trainable) norm + 12 rows, best of two learning rates. LoRA = Jev+ (r=16, alpha 32, q/k/v/o/gate/up/down of the kept layers, no dropout) + norm + heads, 3 epochs, batch 32, lr 3e-4 (LoRA) / 5e-4 (head), bf16 autocast, CPU. Size = estimated package size with the pruned vocabulary (embedding + linear weights + heads; int8 per-channel, int4 block-32 with fp16 scales); "fits" = int8 <= 130 MB or int4 <= 80 MB. The grid goes below the requested 1/3-depth start because the size target forces it for Qwen (its embedding alone is 54 MB int8).

| backbone | cut | mode | val macro-F1 | where acc | affirm acc | int8 MB | int4 MB | fits target |
|---|---:|---|---:|---:|---:|---:|---:|---|
| gemma3-270m | 4 | frozen | 0.5494 | 0.828 | 0.664 | 57 | 32 | yes |
| gemma3-270m | 6 | frozen | 0.6387 | 0.831 | 0.661 | 68 | 38 | yes |
| gemma3-270m | 8 | frozen | 0.7328 | 0.904 | 0.789 | 79 | 45 | yes |
| gemma3-270m | 10 | frozen | 0.7975 | 0.917 | 0.886 | 91 | 51 | yes |
| gemma3-270m | 12 | frozen | 0.8615 | 0.927 | 0.936 | 102 | 57 | yes |
| gemma3-270m | 14 | frozen | 0.8759 | 0.924 | 0.936 | 113 | 63 | yes |
| gemma3-270m | 16 | frozen | 0.8787 | 0.936 | 0.916 | 124 | 70 | yes |
| gemma3-270m | 18 | frozen | 0.8850 | 0.930 | 0.940 | 135 | 76 | yes |
| gemma3-270m | 4 | lora | 0.9573 | 0.978 | 0.983 | 57 | 32 | yes |
| gemma3-270m | 6 | lora | 0.9737 | 0.981 | 0.987 | 68 | 38 | yes |
| gemma3-270m | 10 | lora | 0.9828 | 0.990 | 0.987 | 91 | 51 | yes |
| gemma3-270m | 14 | lora | 0.9871 | 0.984 | 0.997 | 113 | 63 | yes |
| gemma3-270m | 18 | lora | 0.9880 | 0.981 | 0.990 | 135 | 76 | yes |
| qwen3-0.6b | 4 | frozen | 0.8054 | 0.927 | 0.852 | 117 | 66 | yes |
| qwen3-0.6b | 6 | frozen | 0.7702 | 0.908 | 0.832 | 149 | 84 | no |
| qwen3-0.6b | 8 | frozen | 0.8024 | 0.904 | 0.859 | 180 | 101 | no |
| qwen3-0.6b | 10 | frozen | 0.8332 | 0.882 | 0.876 | 212 | 119 | no |
| qwen3-0.6b | 12 | frozen | 0.8263 | 0.895 | 0.879 | 243 | 137 | no |
| qwen3-0.6b | 14 | frozen | 0.8367 | 0.914 | 0.899 | 275 | 154 | no |
| qwen3-0.6b | 16 | frozen | 0.8367 | 0.901 | 0.883 | 307 | 172 | no |
| qwen3-0.6b | 20 | frozen | 0.8501 | 0.908 | 0.936 | 370 | 207 | no |
| qwen3-0.6b | 24 | frozen | 0.8744 | 0.949 | 0.930 | 433 | 243 | no |
| qwen3-0.6b | 28 | frozen | 0.8721 | 0.959 | 0.926 | 496 | 278 | no |
| qwen3-0.6b | 2 | lora | 0.9605 | 0.962 | 0.983 | 86 | 48 | yes |
| qwen3-0.6b | 4 | lora | 0.9710 | 0.978 | 0.973 | 117 | 66 | yes |
| qwen3-0.6b | 6 | lora | 0.9743 | 0.987 | 0.983 | 149 | 84 | no |
| qwen3-0.6b | 8 | lora | 0.9841 | 0.987 | 0.990 | 180 | 101 | no |
| qwen3-0.6b | 12 | lora | 0.9902 | 0.987 | 0.993 | 243 | 137 | no |
| qwen3-1.7b | 8 | frozen | 0.8532 | 0.908 | 0.906 | 512 | 288 | no |
| qwen3-1.7b | 12 | frozen | 0.8660 | 0.914 | 0.896 | 713 | 401 | no |
| qwen3-1.7b | 16 | frozen | 0.8667 | 0.911 | 0.893 | 915 | 514 | no |
| qwen3-1.7b | 20 | frozen | 0.8509 | 0.908 | 0.893 | 1116 | 627 | no |
| qwen3-1.7b | 24 | frozen | 0.8637 | 0.917 | 0.872 | 1318 | 741 | no |
| qwen3-1.7b | 28 | frozen | 0.8623 | 0.927 | 0.883 | 1519 | 854 | no |
| qwen3-1.7b | 12 | lora | 0.9918 | 0.984 | 0.987 | 713 | 401 | no |

Selection rule (from the brief): among configs that fit, take the smallest within 1.5 macro-F1 points of the best fitting config. Best fitting = Gemma-3-270M cut 18 LoRA 0.9880 (135 MB int8 / 76 MB int4), so the window is >= 0.9730:

| config | macro-F1 | int8 / int4 MB | in window |
|---|---:|---|---|
| Gemma c4 | 0.9573 | 57 / 32 | no |
| **Gemma c6** | **0.9737** | **68 / 38** | **yes, smallest** |
| Gemma c10 | 0.9828 | 91 / 51 | yes |
| Gemma c14 | 0.9871 | 113 / 63 | yes |
| Gemma c18 | 0.9880 | 135 / 76 (int4 only) | yes |
| Qwen3-0.6B c2 / c4 | 0.9605 / 0.9710 | 86 / 48, 117 / 66 | no (Qwen c4 is 0.2 points short) |
| Qwen3-0.6B c6 | 0.9743 | 149 / 84 | does not fit (int4 84 > 80) |

Observations: (a) frozen heads top out at 0.85-0.89 even for 1.7B (0.866) -> a plain Jev head on this task needs the Jev+ LoRA; the LoRA models gain +10 to +30 points at the same size. (b) Depth helps up to ~12 layers then saturates: Qwen3-0.6B c12 0.9902, Qwen3-1.7B c12 0.9918 (upper bound), Gemma c18 0.9880. (c) Gemma beats Qwen at equal *size* (smaller layers, 18 of them fit), Qwen beats Gemma per layer. (d) The "prefer Apache-2.0 within 0.5 points" clause did not trigger: the only Apache candidate near the winner (Qwen c4, 0.9710 vs 0.9737) is outside the 1.5-point window. Gemma ToU is not OSI-open: it permits commercial use but carries use restrictions that must be passed on with redistribution; the lead should have legal read it before shipping Gemma weights.

## 4. Final training, calibration, thresholds

Final model = the chosen config trained on the full train split for 5 epochs (same hyper-parameters, 1,474 s on 24 CPU threads); per-epoch val macro-F1 0.926, 0.960, 0.975, 0.980, 0.981. LoRA merged into the weights before export. Val: macro-F1 0.9811, accuracy 0.9809, where acc 0.971, affirm acc 0.990; per-class F1 note 0.977, remind 0.985, recall 0.984, chat 0.969, task 0.976, reply 0.985, app 0.992.

## Calibration (val, per head)

| head | n | T | ECE before | ECE after | NLL before | NLL after |
|---|---:|---:|---:|---:|---:|---:|
| mode | 2303 | 2.160 | 0.0141 | 0.0041 | 0.094 | 0.062 |
| where | 314 | 2.689 | 0.0258 | 0.0227 | 0.089 | 0.053 |
| affirm | 298 | 2.241 | 0.0086 | 0.0046 | 0.075 | 0.044 |

Per-mode thresholds were chosen on the calibrated val probabilities (smallest t in [0.30, 0.95] with precision >= 0.95 for task, 0.90 for the others, >= 20 supporting rows), then floored at the spec defaults because val is generated by the same LLM as train and is too easy: on val every mode already reaches the precision target at t = 0.30, so the shipped thresholds are the spec defaults.

## Thresholds (val, calibrated probabilities)

| mode | found | shipped | predicted | acted | precision at threshold | coverage |
|---|---:|---:|---:|---:|---:|---:|
| note | 0.3 | 0.6 | 324 | 320 | 0.991 | 0.967 |
| remind | 0.3 | 0.6 | 332 | 329 | 0.985 | 1.003 |
| recall | 0.3 | 0.6 | 335 | 333 | 0.994 | 0.979 |
| chat | 0.3 | 0.5 | 375 | 373 | 0.957 | 1.025 |
| task | 0.3 | 0.8 | 309 | 301 | 0.993 | 0.959 |
| reply | 0.3 | 0.6 | 301 | 299 | 0.987 | 1.003 |
| app | 0.3 | 0.75 | 327 | 323 | 1.000 | 0.985 |

## 5. Core ML export and parity (spec 6.7, 6.8)

mlprogram, iOS18 target, FLOAT16 compute, enumerated shapes [64,128,256] for both Int32 inputs (`input_ids`, `attention_mask`, left padded), outputs `mode`/`where`/`affirm` raw logits, hand-written forward (`handlm.py`; HF tracing is not needed). Quantisation with coremltools: int8 linear symmetric per-channel, int4 block 32.

### HandLM (hand-written forward) vs HF forward, fp32, 200 val rows

max |logit diff| 5.34e-05, mean 1.50e-05, mode argmax agreement 1.000 (vs the bf16-autocast logits of training: max 0.348)

**fp16 hazard found and fixed.** Gemma-3's residual stream reaches ~4e4-1e5 at a few positions (this model: fp32 peak 40,460), above the fp16 limit 65,504; naive fp16 gives NaN (`fp16sim.py`: alpha 1 -> NaN). The export rescales the residual stream by a power of two (alpha 0.125 for this model; exactly equivalent maths: scaled embeddings and post-norm weights, eps of residual-facing norms scaled by alpha^2) and writes RMSNorm as `x/max|x|` first so squares never overflow. alpha too small also hurts (1/64: 13 logits of error), hence the "largest power of two with peak*alpha <= 10000" rule. Qwen3 peaks at ~7e3 and needs no scaling.

## Core ML vs torch (500 val rows, macOS, calibrated probabilities)

| variant | compute units | mode agree | where agree | affirm agree | max abs prob diff (mode) | max abs prob diff (any head) | mean abs prob diff (mode) | macro-F1 Core ML | macro-F1 torch |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| int8 | cpu_only | 1.000 | 0.990 | 1.000 | 0.1707 | 0.1707 | 0.00067 | 0.9875 | 0.9875 |
| int8 | cpu_and_ne | 1.000 | 0.988 | 0.998 | 0.1701 | 0.1701 | 0.00062 | 0.9875 | 0.9875 |
| int8 | cpu_and_gpu | 1.000 | 0.986 | 1.000 | 0.1703 | 0.1703 | 0.00061 | 0.9875 | 0.9875 |
| int4b32 | cpu_only | 0.990 | 0.924 | 0.980 | 0.6928 | 0.6928 | 0.00722 | 0.9795 | 0.9875 |
| int4b32 | cpu_and_ne | 0.990 | 0.922 | 0.980 | 0.6797 | 0.6797 | 0.00713 | 0.9795 | 0.9875 |
| int4b32 | cpu_and_gpu | 0.990 | 0.922 | 0.980 | 0.6843 | 0.6843 | 0.00713 | 0.9795 | 0.9875 |

int8 is the shipping variant: argmax agreement 1.000 on all three compute-unit sets, val-500 macro-F1 identical to torch (0.9875). The 0.17 max probability difference sits on a few borderline rows (agreement is unaffected). int4 block-32 loses 0.8 macro-F1 points and 1% argmax agreement (0.9795 vs 0.9875) and would not run on the ANE anyway: not recommended.

## Latency on the Mac (ms per prediction, median / p90)

| variant | compute units | L=64 | L=128 | L=256 | load s |
|---|---|---:|---:|---:|---:|
| int8 | cpu_only | 3.4 / 3.5 | 5.2 / 5.5 | 10.3 / 15.0 | 0.3 |
| int8 | cpu_and_ne | 14.8 / 14.9 | 27.2 / 27.5 | 53.1 / 61.6 | 12.5 |
| int8 | cpu_and_gpu | 4.5 / 6.9 | 2.5 / 2.6 | 3.1 / 3.4 | 0.3 |
| int4b32 | cpu_only | 4.7 / 5.7 | 5.6 / 5.9 | 9.1 / 21.6 | 0.3 |
| int4b32 | cpu_and_ne | 14.7 / 15.1 | 27.0 / 33.2 | 52.2 / 53.5 | 12.0 |
| int4b32 | cpu_and_gpu | 3.4 / 6.3 | 2.4 / 2.8 | 2.7 / 3.0 | 0.4 |

(Mac, `mac_eval.py lat`, 40 timed predictions after 5 warm-up, random token ids filling the shape. The ANE path is slower than CPU/GPU on this Mac and has a 12-16 s first load (compile). The ANE number on an A15 and the choice of compute units must be measured on the phone: nothing here predicts it. CPU_ONLY 5.2 ms / GPU 2.5 ms at L=128 meet the 15 ms Mac target.)

## 6. Gold evaluation (final report only, nothing was tuned on it)

## Gold (618 rows, shipping variant int8, Core ML on macOS CPU)

macro-F1 0.8917, accuracy 0.8916; where acc 0.944, affirm acc 0.867; ECE (T from val) mode 0.0684, where 0.0389, affirm 0.0977

| note | remind | recall | chat | task | reply | app |
|---:|---:|---:|---:|---:|---:|---:|
| 0.897 | 0.914 | 0.918 | 0.836 | 0.893 | 0.902 | 0.883 | (per-class F1)

Confusion matrix (rows gold, columns predicted):

| gold \ pred | note | remind | recall | chat | task | reply | app |
|---|---:|---:|---:|---:|---:|---:|---:|
| note | 74 | 3 | 1 | 2 | 0 | 3 | 1 |
| remind | 2 | 80 | 1 | 1 | 3 | 0 | 1 |
| recall | 3 | 0 | 78 | 7 | 0 | 0 | 0 |
| chat | 0 | 0 | 2 | 74 | 0 | 9 | 4 |
| task | 2 | 2 | 0 | 1 | 79 | 2 | 3 |
| reply | 0 | 0 | 0 | 2 | 0 | 87 | 1 |
| app | 0 | 2 | 0 | 1 | 6 | 2 | 79 |

With the shipped policy (thresholds + safer fallback + reply needs a stage): macro-F1 0.8904, fallback rate 0.044, tasks started 78 of which wrongly 5 (task precision 0.9358974358974359)

Worst confusions:

- gold `chat` predicted `reply`: 9
    - [answer] 'lol ok but seriously how long for a soft egg'
    - [note] 'good morning'
- gold `recall` predicted `chat`: 7
    - [none] 'Priya是不是更喜欢async updates'
    - [none] '客户说周几可以'
- gold `app` predicted `task`: 6
    - [none] '导出export我的数据'
    - [none] '打开审批' (ocr: '需要审批 在你的电脑上运行 npm test 允许 拒绝')
- gold `chat` predicted `app`: 4
    - [none] 'dark mode是什么'
    - [none] '深色模式是什么'
- gold `task` predicted `app`: 3
    - [none] '删掉 /tmp 里的旧日志'
    - [none] 'open the Q4 approval deck on my laptop'
- gold `remind` predicted `task`: 3
    - [none] '改简历'
    - [none] '预约体检'
- gold `note` predicted `reply`: 3
    - [task_running] '那个 就是 老王说周三开会改下午三点'
    - [task_done] 'gonna try the new ramen place on 4th'
- gold `note` predicted `remind`: 3
    - [none] '这个耳机 以后可能买' (ocr: 'SONY WH-1000XM5 ¥2299 降噪 30小时续航')
    - [none] '咖啡豆快没了'

Accuracy lang:

| lang | n | acc |
|---|---:|---:|
| en | 217 | 0.857 |
| mixed | 125 | 0.936 |
| zh | 276 | 0.899 |

Accuracy via:

| via | n | acc |
|---|---:|---:|
| share | 49 | 0.857 |
| shortcut | 16 | 0.938 |
| typed | 426 | 0.883 |
| voice | 127 | 0.929 |

Accuracy stage:

| stage | n | acc |
|---|---:|---:|
| agent_ask | 25 | 0.960 |
| answer | 41 | 0.854 |
| approval | 26 | 0.962 |
| chat | 19 | 0.947 |
| none | 395 | 0.891 |
| note | 59 | 0.898 |
| task_done | 36 | 0.833 |
| task_running | 17 | 0.824 |

Weaknesses, honestly:
- The gap between val (0.981) and gold (0.892) is large: the generated data is easier and more regular than the hand-written gold set (and the 1.5-point rule chose a shallow 6-layer model; section 7 shows depth closes most of the gap).
- Chat is the weakest class (F1 0.836): `chat` -> `reply` when something is on the stage ("lol ok but seriously how long for a soft egg" with stage `answer`, "good morning" with stage `note`), and `chat` -> `app` for questions *about* settings ("dark mode是什么", "what does dark mode do").
- Own-records questions without a verb are read as chat or note: `recall` -> `chat` ("Priya是不是更喜欢async updates", "客户说周几可以"), `recall` -> `note` ("Anna's number", "老王的号码", "last parking").
- `app` vs `task`: "导出export我的数据", "打开审批" (with an approval screenshot), "那个 回到首页" -> task; "删掉 /tmp 里的旧日志", "open the Q4 approval deck on my laptop" -> app. Short bare imperatives to self: `remind` -> `task` ("改简历", "预约体检", "ping me in 20 minutes").
- Fillers and voice style push `note` to `reply` when the stage is busy ("uh so the plumber said thursday morning" at an approval).
- Calibration: val-fitted temperatures leave gold ECE at 0.068 (mode) / 0.098 (affirm); probabilities are over-confident on out-of-distribution phrasing. The policy still starts 5 wrong tasks out of 78 (task precision 0.936 < 0.95): with val-derived thresholds the "never start a task below its threshold" guarantee is weaker than the contract wants. Do not tune thresholds on gold; get a second, independent validation set or more diverse training data.
- `affirm` is the least reliable head on gold (0.867 accuracy for g6): it is only used to pre-select, as the spec says.
- Zh-only vs en: en 0.857, zh 0.899, mixed 0.936 accuracy; stage `task_done`/`task_running` and `answer` are the weakest stages (0.82-0.85).

## 7. Capacity vs gold (informational, after the choice; NOT used for selection)

Same recipe, 5 epochs each, torch fp32 gold unless marked. Gold numbers are shown so the lead can decide knowingly; picking a row because of its gold number makes that row's gold score an optimistic estimate.

| config | val macro-F1 | gold macro-F1 (torch fp32) | gold macro-F1 (Core ML int8, Mac CPU) | gold mode ECE | int8 / int4 MB | licence |
|---|---:|---:|---:|---:|---|---|
| Gemma c6 (rule-selected) | 0.9811 | 0.8966 | 0.8917 | 0.068 | 68.8 / 38.7 | Gemma ToU |
| Gemma c10 | 0.9861 | 0.9288 | 0.9256 | 0.050 | 91.3 / 51.4 | Gemma ToU |
| Gemma c14 | 0.9876 | 0.9354 | not exported | - | ~113 / ~63 | Gemma ToU |
| Qwen3-0.6B c4 | 0.9734 | 0.8969 | 0.8985 | 0.052 | 117.6 / 66.1 | Apache-2.0 |

Gemma c10 int8 on the Mac: p50 8.3 ms (CPU) / 3.4 ms (GPU) at L=128, Core ML vs torch argmax agreement 1.000, gold task precision 0.96 under the shipped policy, fallback rate 2.9%. Details in `runs/final/tables-gemma3-c10.md`; Qwen fallback in `tables-qwen3-c4.md`.
**Recommendation to the lead:** ship c10 (or c14) int8 unless Gemma's licence is a problem, and then Qwen3-0.6B c4 or a deeper Qwen only if the size target is relaxed (Qwen c8 0.984 val needs ~180 MB int8). If you want an unbiased estimate of the chosen config, hold out a fresh test set; gold has now been looked at for 4 configs.

## 8. Package

`/data/projs/anet-ios-models/HiIntent/` (not in git): `HiIntent.mlpackage` (68.8 MB, int8), `tokenizer.json` (pruned, 2.3 MB), `jev.json` (spec section 5 plus `prefix_ids`, `suffix_ids`, `label_tokens`, `truncate`, `residual_scale`, `norm_eps`, `licence`, `sha256_algo`), `golden-tokens.jsonl` (200 rows: body -> body ids and assembled ids; CJK, emoji, ZWJ sequences, flags, combining marks, full-width, ligatures, RTL, Japanese/Korean, injected `<|im_end|>`/`<start_of_turn>`, URLs, code, 300-char and 500-char texts, empty and media-only), `golden-logits.jsonl` (64 rows: ctx, body, ids, torch fp32 calibrated `probs`, and Core ML int8 CPU `probs_coreml`; tolerance for Swift: mode argmax equal, |dp| < 0.2). Siblings: `HiIntent-gemma3-c10/`, `HiIntent-qwen3-c4/` (same layout). Small goldens, `jev.json` and the training/report scripts are committed under `tools/jev/` (`goldens/`); weights and `tokenizer.json` (> 1 MB) are not.
Sizes: int8 68.8 MB, int4 38.7 MB, fp16 131 MB. Rebuild: README "Training (TRAIN stream)".

## 9. Contract notes for the other streams (spec section 12 additions, written here because I did not change the spec file)

1. `jev.json` carries extra fields beyond spec section 5: `prefix_ids`, `suffix_ids` (fixed ids; the body is tokenised alone with the pruned `tokenizer.json`, no special-token parsing, no BOS), `norm_eps`, `truncate`, `residual_scale` (informational), per-head `label_tokens`, `licence`, `sha256_algo`, `metrics.ece_before_by_head`, `metrics.ece_after_by_head`.
2. Tokenizer: HF `tokenizers` JSON, BPE, **Gemma flavour**: normalizer `Replace " " -> "\u2581"`, pre-tokenizer `Split " " MergedWithPrevious`, `byte_fallback: true`, `unk` id 3, `ignore_merges: false`, no `added_tokens`, no post-processor (the pruned file was edited from the original, ids renumbered, see `prune_vocab.py`). The Swift port must reproduce `golden-tokens.jsonl` exactly (body ids, then assembled ids with the truncation rule). The Qwen fallback uses GPT-2 byte-level pre-tokenisation and a different tokenizer.json.
3. The `where`/`affirm` temperatures are in `jev.json`; the model outputs raw logits.
