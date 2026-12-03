| Chinese by dataset (onnx-gpu) | n | acc % | precision | recall | F1 | FPR % | FNR % |
|:--|--:|--:|--:|--:|--:|--:|--:|
| ALL | 929 | 90.53 | 0.899 | 0.918 | 0.908 | 10.75 | 8.25 |
| chirp3_1 | 929 | 90.53 | 0.899 | 0.918 | 0.908 | 10.75 | 8.25 |

| Chinese by lang_syn (onnx-gpu) | n | acc % | precision | recall | F1 | FPR % | FNR % |
|:--|--:|--:|--:|--:|--:|--:|--:|
| ALL | 929 | 90.53 | 0.899 | 0.918 | 0.908 | 10.75 | 8.25 |
| zho|syn | 929 | 90.53 | 0.899 | 0.918 | 0.908 | 10.75 | 8.25 |

| zho ground truth / filler flags | n | correct % (at 0.5) | mean prob |
|:--|--:|--:|--:|
| COMPLETE midfiller=False endfiller=False | 217 | 96.8 | 0.932 |
| COMPLETE midfiller=True endfiller=False | 256 | 87.5 | 0.826 |
| incomplete midfiller=False endfiller=True | 232 | 98.7 | 0.016 |
| incomplete midfiller=True endfiller=False | 118 | 62.7 | 0.401 |
| incomplete midfiller=True endfiller=True | 106 | 98.1 | 0.029 |

| eng ground truth / filler flags | n | correct % (at 0.5) | mean prob |
|:--|--:|--:|--:|
| COMPLETE midfiller=False endfiller=False | 243 | 95.9 | 0.926 |
| COMPLETE midfiller=None endfiller=None | 3056 | 95.9 | 0.942 |
| COMPLETE midfiller=True endfiller=False | 534 | 91.2 | 0.888 |
| incomplete midfiller=False endfiller=False | 3 | 66.7 | 0.388 |
| incomplete midfiller=False endfiller=True | 260 | 99.6 | 0.014 |
| incomplete midfiller=None endfiller=None | 3189 | 94.8 | 0.061 |
| incomplete midfiller=True endfiller=False | 293 | 78.8 | 0.229 |
| incomplete midfiller=True endfiller=True | 242 | 98.3 | 0.023 |
