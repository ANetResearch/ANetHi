## Calibration (val, per head)

| head | n | T | ECE before | ECE after | NLL before | NLL after |
|---|---:|---:|---:|---:|---:|---:|
| mode | 2303 | 2.080 | 0.0103 | 0.0035 | 0.061 | 0.041 |
| where | 314 | 2.351 | 0.0149 | 0.0095 | 0.054 | 0.036 |
| affirm | 298 | 2.384 | 0.0077 | 0.0057 | 0.055 | 0.032 |

## Thresholds (val, calibrated probabilities)

| mode | found | shipped | predicted | acted | precision at threshold | coverage |
|---|---:|---:|---:|---:|---:|---:|
| note | 0.3 | 0.6 | 330 | 325 | 0.988 | 0.982 |
| remind | 0.3 | 0.6 | 328 | 322 | 0.997 | 0.982 |
| recall | 0.3 | 0.6 | 342 | 342 | 0.988 | 1.006 |
| chat | 0.3 | 0.5 | 369 | 367 | 0.978 | 1.008 |
| task | 0.3 | 0.8 | 309 | 306 | 0.987 | 0.975 |
| reply | 0.3 | 0.6 | 300 | 297 | 0.993 | 0.997 |
| app | 0.3 | 0.75 | 325 | 325 | 1.000 | 0.991 |

## HandLM (hand-written forward) vs HF forward, fp32, 200 val rows

max |logit diff| 6.53e-05, mean 2.01e-05, mode argmax agreement 1.000 (vs the bf16-autocast logits of training: max 0.257)

## Core ML vs torch (500 val rows, macOS, calibrated probabilities)

| variant | compute units | mode agree | where agree | affirm agree | max abs prob diff (mode) | max abs prob diff (any head) | mean abs prob diff (mode) | macro-F1 Core ML | macro-F1 torch |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| int8 | cpu_only | 1.000 | 0.996 | 1.000 | 0.0547 | 0.0805 | 0.00025 | 0.9875 | 0.9875 |
| int8 | cpu_and_ne | 1.000 | 0.996 | 1.000 | 0.0498 | 0.0849 | 0.00025 | 0.9875 | 0.9875 |
| int8 | cpu_and_gpu | 1.000 | 0.996 | 1.000 | 0.0482 | 0.0865 | 0.00024 | 0.9875 | 0.9875 |
| int4b32 | cpu_only | 0.990 | 0.894 | 0.988 | 0.8346 | 0.8346 | 0.00462 | 0.9859 | 0.9875 |
| int4b32 | cpu_and_ne | 0.990 | 0.894 | 0.988 | 0.8317 | 0.8317 | 0.00457 | 0.9859 | 0.9875 |
| int4b32 | cpu_and_gpu | 0.990 | 0.892 | 0.988 | 0.8316 | 0.8316 | 0.00456 | 0.9859 | 0.9875 |

## Latency on the Mac (ms per prediction, median / p90)

| variant | compute units | L=64 | L=128 | L=256 | load s |
|---|---|---:|---:|---:|---:|
| int8 | cpu_only | 5.3 / 5.3 | 8.3 / 17.8 | 14.9 / 15.1 | 0.4 |
| int8 | cpu_and_ne | 24.2 / 24.3 | 45.2 / 58.9 | 86.4 / 87.4 | 16.0 |
| int8 | cpu_and_gpu | 3.9 / 4.6 | 3.4 / 3.6 | 4.2 / 4.5 | 0.5 |
| int4b32 | cpu_only | 5.3 / 5.4 | 8.3 / 8.3 | 14.8 / 14.9 | 0.4 |
| int4b32 | cpu_and_ne | 24.8 / 25.7 | 43.9 / 45.2 | 87.1 / 90.5 | 16.7 |
| int4b32 | cpu_and_gpu | 4.1 / 4.3 | 3.2 / 3.3 | 4.0 / 4.5 | 0.4 |

## Gold (618 rows, shipping variant int8, Core ML on macOS CPU)

macro-F1 0.9256, accuracy 0.9256; where acc 0.966, affirm acc 0.767; ECE (T from val) mode 0.0497, where 0.0187, affirm 0.1625

| note | remind | recall | chat | task | reply | app |
|---:|---:|---:|---:|---:|---:|---:|
| 0.935 | 0.938 | 0.955 | 0.893 | 0.907 | 0.930 | 0.922 | (per-class F1)

Confusion matrix (rows gold, columns predicted):

| gold \ pred | note | remind | recall | chat | task | reply | app |
|---|---:|---:|---:|---:|---:|---:|---:|
| note | 79 | 3 | 0 | 1 | 0 | 1 | 0 |
| remind | 2 | 83 | 0 | 1 | 2 | 0 | 0 |
| recall | 1 | 0 | 84 | 2 | 0 | 1 | 0 |
| chat | 0 | 0 | 3 | 79 | 0 | 3 | 4 |
| task | 1 | 3 | 0 | 2 | 78 | 2 | 3 |
| reply | 2 | 0 | 0 | 2 | 0 | 86 | 0 |
| app | 0 | 0 | 1 | 1 | 3 | 2 | 83 |

With the shipped policy (thresholds + safer fallback + reply needs a stage): macro-F1 0.9272, fallback rate 0.029, tasks started 78 of which wrongly 3 (task precision 0.9615384615384616)

Worst confusions:

- gold `chat` predicted `app`: 4
    - [none] '通知太多怎么办'
    - [none] 'dark mode是什么'
- gold `app` predicted `task`: 3
    - [none] '导出export我的数据'
    - [none] 'make the text bigger'
- gold `chat` predicted `reply`: 3
    - [answer] 'lol ok but seriously how long for a soft egg'
    - [note] '这个点什么好' (ocr: '招牌 担担面 28 / 红油抄手 22 / 酸辣粉 25 / 冰粉 8')
- gold `task` predicted `app`: 3
    - [none] '删掉 /tmp 里的旧日志'
    - [note] 'delete the old logs in /tmp'
- gold `task` predicted `remind`: 3
    - [none] '帮我把房租交了'
    - [none] '给王总发邮件 把报价发过去'
- gold `note` predicted `remind`: 3
    - [task_done] 'gonna try the new ramen place on 4th'
    - [none] '咖啡豆快没了'
- gold `chat` predicted `recall`: 3
    - [none] '今天几号'
    - [none] '这个驿站营业到几点' (ocr: '菜鸟驿站 取件码 5-3-2218 请于24小时内领取')
- gold `remind` predicted `task`: 2
    - [none] '改简历'
    - [none] 'ping me in 20 minutes'

Accuracy lang:

| lang | n | acc |
|---|---:|---:|
| en | 217 | 0.912 |
| mixed | 125 | 0.968 |
| zh | 276 | 0.917 |

Accuracy via:

| via | n | acc |
|---|---:|---:|
| share | 49 | 0.918 |
| shortcut | 16 | 1.000 |
| typed | 426 | 0.908 |
| voice | 127 | 0.976 |

Accuracy stage:

| stage | n | acc |
|---|---:|---:|
| agent_ask | 25 | 0.920 |
| answer | 41 | 0.878 |
| approval | 26 | 1.000 |
| chat | 19 | 1.000 |
| none | 395 | 0.927 |
| note | 59 | 0.915 |
| task_done | 36 | 0.889 |
| task_running | 17 | 0.941 |

