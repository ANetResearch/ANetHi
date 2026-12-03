## Calibration (val, per head)

| head | n | T | ECE before | ECE after | NLL before | NLL after |
|---|---:|---:|---:|---:|---:|---:|
| mode | 2303 | 2.502 | 0.0205 | 0.0057 | 0.123 | 0.074 |
| where | 314 | 3.281 | 0.0194 | 0.0098 | 0.119 | 0.063 |
| affirm | 298 | 2.893 | 0.0197 | 0.0132 | 0.104 | 0.054 |

## Thresholds (val, calibrated probabilities)

| mode | found | shipped | predicted | acted | precision at threshold | coverage |
|---|---:|---:|---:|---:|---:|---:|
| note | 0.3 | 0.6 | 332 | 331 | 0.970 | 1.000 |
| remind | 0.3 | 0.6 | 335 | 327 | 0.972 | 0.997 |
| recall | 0.3 | 0.6 | 334 | 332 | 0.985 | 0.976 |
| chat | 0.3 | 0.5 | 367 | 363 | 0.959 | 0.997 |
| task | 0.3 | 0.8 | 306 | 298 | 0.997 | 0.949 |
| reply | 0.3 | 0.6 | 301 | 299 | 0.983 | 1.003 |
| app | 0.3 | 0.75 | 328 | 327 | 0.997 | 0.997 |

## HandLM (hand-written forward) vs HF forward, fp32, 200 val rows

max |logit diff| 5.77e-05, mean 1.80e-05, mode argmax agreement 1.000 (vs the bf16-autocast logits of training: max 0.340)

## Core ML vs torch (500 val rows, macOS, calibrated probabilities)

| variant | compute units | mode agree | where agree | affirm agree | max abs prob diff (mode) | max abs prob diff (any head) | mean abs prob diff (mode) | macro-F1 Core ML | macro-F1 torch |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| int8 | cpu_only | 1.000 | 0.998 | 0.994 | 0.0437 | 0.0461 | 0.00039 | 0.9823 | 0.9823 |
| int8 | cpu_and_ne | 1.000 | 1.000 | 0.996 | 0.0391 | 0.0409 | 0.00033 | 0.9823 | 0.9823 |
| int8 | cpu_and_gpu | 1.000 | 1.000 | 0.996 | 0.0399 | 0.0437 | 0.00033 | 0.9823 | 0.9823 |

## Latency on the Mac (ms per prediction, median / p90)

| variant | compute units | L=64 | L=128 | L=256 | load s |
|---|---|---:|---:|---:|---:|
| int8 | cpu_only | 5.9 / 6.0 | 9.0 / 9.1 | 16.0 / 16.2 | 0.3 |
| int8 | cpu_and_ne | 14.9 / 14.9 | 26.1 / 35.8 | 49.8 / 50.1 | 14.9 |
| int8 | cpu_and_gpu | 3.5 / 5.3 | 2.2 / 2.7 | 2.8 / 3.0 | 0.3 |

## Gold (618 rows, shipping variant int8, Core ML on macOS CPU)

macro-F1 0.8985, accuracy 0.8981; where acc 0.966, affirm acc 0.856; ECE (T from val) mode 0.0523, where 0.0205, affirm 0.0823

| note | remind | recall | chat | task | reply | app |
|---:|---:|---:|---:|---:|---:|---:|
| 0.921 | 0.907 | 0.917 | 0.824 | 0.903 | 0.922 | 0.895 | (per-class F1)

Confusion matrix (rows gold, columns predicted):

| gold \ pred | note | remind | recall | chat | task | reply | app |
|---|---:|---:|---:|---:|---:|---:|---:|
| note | 76 | 3 | 0 | 2 | 0 | 2 | 1 |
| remind | 0 | 78 | 2 | 4 | 3 | 1 | 0 |
| recall | 4 | 1 | 77 | 6 | 0 | 0 | 0 |
| chat | 0 | 0 | 1 | 75 | 0 | 8 | 5 |
| task | 1 | 2 | 0 | 2 | 79 | 1 | 4 |
| reply | 0 | 0 | 0 | 1 | 0 | 89 | 0 |
| app | 0 | 0 | 0 | 3 | 4 | 2 | 81 |

With the shipped policy (thresholds + safer fallback + reply needs a stage): macro-F1 0.8874, fallback rate 0.047, tasks started 75 of which wrongly 3 (task precision 0.96)

Worst confusions:

- gold `chat` predicted `reply`: 8
    - [answer] 'lol ok but seriously how long for a soft egg'
    - [note] 'good morning'
- gold `recall` predicted `chat`: 6
    - [none] '有没有同款的收据在我这' (ocr: '瑞幸咖啡 生椰拿铁 ¥16.00 2024-11-05')
    - [none] 'what are my todos'
- gold `chat` predicted `app`: 5
    - [none] '通知太多怎么办'
    - [none] 'dark mode是什么'
- gold `app` predicted `task`: 4
    - [none] '导出export我的数据'
    - [none] 'export my data'
- gold `task` predicted `app`: 4
    - [none] '删掉 /tmp 里的旧日志'
    - [none] 'open the Q4 approval deck on my laptop'
- gold `remind` predicted `chat`: 4
    - [none] '一小时后叫我'
    - [task_running] 'watch tonight'
- gold `recall` predicted `note`: 4
    - [none] 'Priya是不是更喜欢async updates'
    - [task_running] '老王的号码'
- gold `app` predicted `chat`: 3
    - [none] 'go home' (ocr: 'ANet Hi Memory Ask Settings')
    - [none] 'approvals'

Accuracy lang:

| lang | n | acc |
|---|---:|---:|
| en | 217 | 0.853 |
| mixed | 125 | 0.960 |
| zh | 276 | 0.906 |

Accuracy via:

| via | n | acc |
|---|---:|---:|
| share | 49 | 0.918 |
| shortcut | 16 | 0.875 |
| typed | 426 | 0.883 |
| voice | 127 | 0.945 |

Accuracy stage:

| stage | n | acc |
|---|---:|---:|
| agent_ask | 25 | 1.000 |
| answer | 41 | 0.902 |
| approval | 26 | 0.846 |
| chat | 19 | 0.947 |
| none | 395 | 0.901 |
| note | 59 | 0.864 |
| task_done | 36 | 0.889 |
| task_running | 17 | 0.824 |

