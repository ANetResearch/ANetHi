# Verify report (gen-v1, deepseek-flash vs deepseek-v4-pro)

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
