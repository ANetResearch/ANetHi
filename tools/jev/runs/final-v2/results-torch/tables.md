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
