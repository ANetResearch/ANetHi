# Jev intent data report (gen-v1)

Synthetic data generated with deepseek-flash, relabelled by deepseek-v4-pro. No user data. Full data is not in git (see tools/jev/README.md).

## Funnel

- generator calls (shards): 2402, items returned: 23455
- rows after expansion and validity filters: 24655
- after dedupe (normalised text + context; conflicting labels dropped): 24610 (exact dups 45, conflicting keys 0)
- kept after independent verification: 22999
- train: 20696, val: 2303

| mode | raw rows | deduped | kept | train | val | kept/deduped |
|---|---:|---:|---:|---:|---:|---:|
| note | 3427 | 3406 | 3307 | 2976 | 331 | 97.1% |
| remind | 3428 | 3428 | 3277 | 2949 | 328 | 95.6% |
| recall | 3416 | 3416 | 3395 | 3055 | 340 | 99.4% |
| chat | 3886 | 3875 | 3632 | 3268 | 364 | 93.7% |
| task | 3490 | 3490 | 3138 | 2824 | 314 | 89.9% |
| reply | 3500 | 3497 | 2978 | 2680 | 298 | 85.2% |
| app | 3508 | 3498 | 3272 | 2944 | 328 | 93.5% |

## Cost

- generator tokens: prompt 6,378,541 (cache hit 5,712,256), completion 899,955
- verifier tokens: see runs/verify/report.md and data/verify/verdicts.jsonl (usage logged in verify run output)

## Verification

- raw rows after expand + dedupe + repeat cap: 24398 (in 24655, exact dups 45, conflicting keys dropped 0, repeats beyond cap dropped 212)
- verified: 24397, not verified (missing verdict): 1
- kept (all applicable labels agree): 22999 (94.3%)

| mode | verified | mode disagree | rate | kept |
|---|---:|---:|---:|---:|
| note | 3406 | 99 | 2.9% | 3307 |
| remind | 3428 | 151 | 4.4% | 3277 |
| recall | 3415 | 20 | 0.6% | 3395 |
| chat | 3860 | 228 | 5.9% | 3632 |
| task | 3490 | 65 | 1.9% | 3138 |
| reply | 3473 | 65 | 1.9% | 2978 |
| app | 3325 | 53 | 1.6% | 3272 |

where disagreement (among rows where mode agreed): 287/3425 = 8.4%

affirm disagreement (among rows where mode agreed): 430/3408 = 12.6%

## Confusion (rows = generator label, cols = verifier label)

| gen \ ver | note | remind | recall | chat | task | reply | app |
|---|---:|---:|---:|---:|---:|---:|---:|
| note | 3307 | 23 | 0 | 51 | 12 | 12 | 1 |
| remind | 19 | 3277 | 0 | 19 | 113 | 0 | 0 |
| recall | 5 | 2 | 3395 | 5 | 2 | 4 | 2 |
| chat | 26 | 15 | 57 | 3632 | 116 | 7 | 7 |
| task | 2 | 5 | 2 | 27 | 3425 | 24 | 5 |
| reply | 10 | 0 | 20 | 13 | 13 | 3408 | 9 |
| app | 1 | 1 | 14 | 8 | 6 | 23 | 3272 |


## Mix of the final data (train + val)

### language (detected from text)

| mode | zh | en | mixed |
|---|---:|---:|---:|
| note | 41.4% | 29.3% | 29.3% |
| remind | 44.3% | 29.9% | 25.8% |
| recall | 48.2% | 28.2% | 23.6% |
| chat | 46.3% | 32.8% | 21.0% |
| task | 38.0% | 28.6% | 33.4% |
| reply | 55.0% | 28.7% | 16.3% |
| app | 47.1% | 26.2% | 26.7% |

### via

| mode | typed | voice | share | shortcut |
|---|---:|---:|---:|---:|
| note | 42.0% | 28.0% | 21.6% | 8.4% |
| remind | 48.0% | 34.7% | 3.3% | 14.1% |
| recall | 64.6% | 21.9% | 2.5% | 11.0% |
| chat | 66.4% | 23.8% | 2.1% | 7.8% |
| task | 62.9% | 23.5% | 5.1% | 8.5% |
| reply | 73.5% | 22.1% | 0.6% | 3.8% |
| app | 60.6% | 22.6% | 1.4% | 15.4% |

### stage

| mode | none | answer | chat | note | approval | agent_ask | task_running | task_done |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| note | 52.9% | 12.2% | 8.3% | 3.4% | 6.7% | 3.8% | 8.5% | 4.2% |
| remind | 63.4% | 10.7% | 4.3% | 4.7% | 4.0% | 1.6% | 7.7% | 3.7% |
| recall | 53.9% | 11.9% | 6.8% | 5.2% | 4.7% | 4.2% | 7.1% | 6.1% |
| chat | 64.2% | 8.9% | 6.1% | 5.3% | 2.3% | 3.1% | 6.4% | 3.8% |
| task | 54.0% | 10.7% | 9.9% | 6.5% | 3.0% | 3.8% | 6.8% | 5.4% |
| reply | 0.0% | 26.4% | 12.0% | 9.3% | 25.7% | 10.2% | 6.3% | 10.1% |
| app | 41.0% | 11.2% | 7.6% | 15.8% | 4.1% | 5.1% | 7.3% | 7.9% |

### attachments

| mode | media | no media |
|---|---:|---:|
| note | 50.6% | 49.4% |
| remind | 16.5% | 83.5% |
| recall | 9.7% | 90.3% |
| chat | 17.5% | 82.5% |
| task | 21.3% | 78.7% |
| reply | 3.5% | 96.5% |
| app | 2.1% | 97.9% |

### last (previous mode)

| mode | none | note | remind | recall | chat | task | reply | app |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| note | 19.5% | 16.2% | 7.1% | 6.7% | 21.5% | 23.7% | 3.7% | 1.7% |
| remind | 18.9% | 19.4% | 9.2% | 10.2% | 17.8% | 16.8% | 5.2% | 2.6% |
| recall | 23.3% | 14.6% | 7.1% | 8.7% | 21.4% | 18.6% | 4.7% | 1.6% |
| chat | 19.8% | 17.6% | 7.0% | 7.0% | 23.3% | 19.8% | 4.2% | 1.3% |
| task | 20.7% | 14.7% | 7.2% | 9.6% | 22.5% | 18.8% | 4.7% | 1.7% |
| reply | 13.4% | 14.2% | 4.5% | 8.7% | 22.7% | 32.3% | 3.2% | 1.1% |
| app | 18.3% | 16.1% | 12.8% | 8.9% | 17.8% | 17.0% | 5.5% | 3.6% |

### agents

| mode | none | phone | computer | both |
|---|---:|---:|---:|---:|
| note | 12.8% | 45.6% | 3.3% | 38.3% |
| remind | 9.8% | 45.5% | 7.2% | 37.5% |
| recall | 14.3% | 46.2% | 2.9% | 36.6% |
| chat | 10.8% | 45.3% | 6.3% | 37.5% |
| task | 11.3% | 50.5% | 3.1% | 35.1% |
| reply | 7.2% | 54.4% | 6.5% | 31.8% |
| app | 13.8% | 43.4% | 6.5% | 36.3% |

where (task rows): phone 1368, computer 1770

affirm (reply rows): yes 777, no 583, other 1618

### reply: affirm by stage

| stage | yes | no | other |
|---|---:|---:|---:|
| answer | 156 | 101 | 529 |
| chat | 77 | 40 | 239 |
| note | 65 | 26 | 186 |
| approval | 282 | 231 | 252 |
| agent_ask | 100 | 91 | 114 |
| task_running | 36 | 47 | 104 |
| task_done | 61 | 47 | 194 |

### text length (Unicode scalars of the normalised msg)

| scalars | note | remind | recall | chat | task | reply | app |
|---|---:|---:|---:|---:|---:|---:|---:|
| 0-5 | 434 | 35 | 2 | 312 | 10 | 474 | 195 |
| 6-10 | 115 | 146 | 189 | 469 | 96 | 789 | 936 |
| 11-20 | 631 | 548 | 716 | 688 | 404 | 733 | 1161 |
| 21-40 | 1019 | 1071 | 1135 | 1045 | 929 | 660 | 719 |
| 41-80 | 761 | 954 | 886 | 571 | 920 | 274 | 217 |
| 81-160 | 267 | 381 | 384 | 428 | 632 | 48 | 44 |
| 161-240 | 80 | 142 | 83 | 119 | 147 | 0 | 0 |
| 241+ | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

texts that appear with more than one mode (context-dependent labels): 646

empty-text rows (media only): 432
