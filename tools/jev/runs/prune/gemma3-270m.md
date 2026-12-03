# prune_vocab gemma3-270m

- backbone unsloth/gemma-3-270m-it@23cf460f6bb16954176b3ddcc8d4f250501458a9  licence Gemma Terms of Use (not OSI; mirror of google/gemma-3-270m-it)
- vocab 262145 -> 54132 (seen in data 23570, + ASCII<= 3 11297, + CJK<= 3 12246, + merge-parent closure 6766)
- merges 514906 -> 87598
- corpus bodies 48747; sample of 4000: identical to original tokenisation 95.9%; mean tokens 36.6 -> 36.7 (+0.27%)
- wrapped length (prefix 13 + body + suffix 8) tokens: p50 53 p90 79 p99 114 max 223; share > 64: 21.9%, > 128: 0.5%, > 256: 0.00%

label tokens (single token each, with leading space):

| head | label | token | old id | new id |
|---|---|---|---:|---:|
| mode | note | `▁note` | 5433 | 3925 |
| mode | remind | `▁remind` | 16885 | 9746 |
| mode | recall | `▁recall` | 16355 | 9511 |
| mode | chat | `▁chat` | 11184 | 7134 |
| mode | task | `▁task` | 4209 | 3129 |
| mode | reply | `▁reply` | 15148 | 8998 |
| mode | app | `▁app` | 850 | 617 |
| where | phone | `▁phone` | 5154 | 3735 |
| where | computer | `▁computer` | 5194 | 3760 |
| affirm | yes | `▁yes` | 11262 | 7169 |
| affirm | no | `▁no` | 951 | 697 |
| affirm | other | `▁other` | 1032 | 769 |
