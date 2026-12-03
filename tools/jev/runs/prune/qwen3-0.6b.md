# prune_vocab qwen3-0.6b

- backbone Qwen/Qwen3-0.6B@c1899de289a04d12100db370d81485cdf75e47ca  licence Apache-2.0
- vocab 151669 -> 52972 (seen in data 24809, + ASCII<= 3 9845, + CJK<= 3 15267, + merge-parent closure 2984)
- merges 151387 -> 52713
- corpus bodies 48747; sample of 4000: identical to original tokenisation 100.0%; mean tokens 35.7 -> 35.7 (+0.00%)
- wrapped length (prefix 11 + body + suffix 8) tokens: p50 50 p90 76 p99 111 max 219; share > 64: 18.0%, > 128: 0.3%, > 256: 0.00%

label tokens (single token each, with leading space):

| head | label | token | old id | new id |
|---|---|---|---:|---:|
| mode | note | `Ġnote` | 5185 | 4452 |
| mode | remind | `Ġremind` | 23974 | 14020 |
| mode | recall | `Ġrecall` | 19091 | 12109 |
| mode | chat | `Ġchat` | 6236 | 5190 |
| mode | task | `Ġtask` | 3383 | 3046 |
| mode | reply | `Ġreply` | 9851 | 7536 |
| mode | app | `Ġapp` | 906 | 876 |
| where | phone | `Ġphone` | 4540 | 3971 |
| where | computer | `Ġcomputer` | 6366 | 5288 |
| affirm | yes | `Ġyes` | 9834 | 7527 |
| affirm | no | `Ġno` | 902 | 872 |
| affirm | other | `Ġother` | 1008 | 972 |
