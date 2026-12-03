## Calibration (val, per head)

| head | n | T | ECE before | ECE after | NLL before | NLL after |
|---|---:|---:|---:|---:|---:|---:|
| mode | 2303 | 2.160 | 0.0141 | 0.0041 | 0.094 | 0.062 |
| where | 314 | 2.689 | 0.0258 | 0.0227 | 0.089 | 0.053 |
| affirm | 298 | 2.241 | 0.0086 | 0.0046 | 0.075 | 0.044 |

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

## HandLM (hand-written forward) vs HF forward, fp32, 200 val rows

max |logit diff| 5.34e-05, mean 1.50e-05, mode argmax agreement 1.000 (vs the bf16-autocast logits of training: max 0.348)

## Core ML vs torch (500 val rows, macOS, calibrated probabilities)

| variant | compute units | mode agree | where agree | affirm agree | max abs prob diff (mode) | max abs prob diff (any head) | mean abs prob diff (mode) | macro-F1 Core ML | macro-F1 torch |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| int8 | cpu_only | 1.000 | 0.990 | 1.000 | 0.1707 | 0.1707 | 0.00067 | 0.9875 | 0.9875 |
| int8 | cpu_and_ne | 1.000 | 0.988 | 0.998 | 0.1701 | 0.1701 | 0.00062 | 0.9875 | 0.9875 |
| int8 | cpu_and_gpu | 1.000 | 0.986 | 1.000 | 0.1703 | 0.1703 | 0.00061 | 0.9875 | 0.9875 |
| int4b32 | cpu_only | 0.990 | 0.924 | 0.980 | 0.6928 | 0.6928 | 0.00722 | 0.9795 | 0.9875 |
| int4b32 | cpu_and_ne | 0.990 | 0.922 | 0.980 | 0.6797 | 0.6797 | 0.00713 | 0.9795 | 0.9875 |
| int4b32 | cpu_and_gpu | 0.990 | 0.922 | 0.980 | 0.6843 | 0.6843 | 0.00713 | 0.9795 | 0.9875 |

## Latency on the Mac (ms per prediction, median / p90)

| variant | compute units | L=64 | L=128 | L=256 | load s |
|---|---|---:|---:|---:|---:|
| int8 | cpu_only | 3.4 / 3.5 | 5.2 / 5.5 | 10.3 / 15.0 | 0.3 |
| int8 | cpu_and_ne | 14.8 / 14.9 | 27.2 / 27.5 | 53.1 / 61.6 | 12.5 |
| int8 | cpu_and_gpu | 4.5 / 6.9 | 2.5 / 2.6 | 3.1 / 3.4 | 0.3 |
| int4b32 | cpu_only | 4.7 / 5.7 | 5.6 / 5.9 | 9.1 / 21.6 | 0.3 |
| int4b32 | cpu_and_ne | 14.7 / 15.1 | 27.0 / 33.2 | 52.2 / 53.5 | 12.0 |
| int4b32 | cpu_and_gpu | 3.4 / 6.3 | 2.4 / 2.8 | 2.7 / 3.0 | 0.4 |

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

