| variant | units | n | max abs diff vs onnx-fp32 | mean abs diff | decision agree vs onnx-fp32 (0.5) | max abs diff vs onnx-int8 | agree vs onnx-int8 | acc % on 500 |
|:--|:--|--:|--:|--:|--:|--:|--:|--:|
| fp16 | CPU_AND_GPU | 500 | 0.00433 | 0.00021 | 100.00% (0 differ) | 0.92850 | 94.80% | 92.80 |
| fp16 | CPU_AND_NE | 500 | 0.08566 | 0.00144 | 99.80% (1 differ) | 0.92684 | 94.60% | 92.60 |
| fp16 | CPU_ONLY | 500 | 0.03958 | 0.00105 | 100.00% (0 differ) | 0.92428 | 94.80% | 92.80 |
| int4b32 | CPU_AND_GPU | 500 | 0.78024 | 0.04118 | 96.00% (20 differ) | 0.92191 | 93.60% | 92.40 |
| int4b32 | CPU_AND_NE | 500 | 0.76261 | 0.04109 | 96.00% (20 differ) | 0.92125 | 93.60% | 92.40 |
| int4b32 | CPU_ONLY | 500 | 0.76261 | 0.04109 | 96.00% (20 differ) | 0.92125 | 93.60% | 92.40 |
| int8 | CPU_AND_GPU | 500 | 0.09841 | 0.00375 | 100.00% (0 differ) | 0.93160 | 94.80% | 92.80 |
| int8 | CPU_AND_NE | 500 | 0.07669 | 0.00392 | 100.00% (0 differ) | 0.92895 | 94.80% | 92.80 |
| int8 | CPU_ONLY | 500 | 0.11136 | 0.00404 | 99.80% (1 differ) | 0.92721 | 95.00% | 92.60 |
| (onnx-int8 vs onnx-fp32) | - | 500 | 0.92845 | 0.04983 | 94.80% | - | - | 91.60 |
| emu-fp16 (weights-exact emulation, all clips) | torch fp32 | 31,527 | 0.01104 | 0.00013 | 99.99% | - | - | 93.71 |
| emu-int4b32 (weights-exact emulation, all clips) | torch fp32 | 31,527 | 0.96029 | 0.03885 | 96.35% | - | - | 92.81 |
| emu-int8 (weights-exact emulation, all clips) | torch fp32 | 31,527 | 0.23772 | 0.00331 | 99.71% | - | - | 93.69 |
| emu-pal6 (weights-exact emulation, all clips) | torch fp32 | 31,527 | 0.57245 | 0.00751 | 99.29% | - | - | 93.66 |
