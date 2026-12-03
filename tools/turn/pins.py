"""Pinned upstream revisions. Everything in tools/turn resolves artefacts through these."""
MODEL_REPO = "pipecat-ai/smart-turn-v3"
MODEL_REV = "f766f81d3cfdf7737ac64aad813d91bbfd56bf93"          # 2026-01-07
MODEL_FILES = ["smart-turn-v3.2-cpu.onnx", "smart-turn-v3.2-gpu.onnx",
               "README.md", "benchmarks/smart-turn-v3.2-cpu.md", "benchmarks/smart-turn-v3.2-gpu.md"]
CODE_REPO = "https://github.com/pipecat-ai/smart-turn.git"
CODE_REV = "4e12f2bbef04e47c348836f57100885f6973a5ae"            # 2026-11-09
DATA_REPO = "pipecat-ai/smart-turn-data-v3.2-test"
DATA_REV = "dfc179241fee65b0efe81ca37786f41ce26f38ec"            # 31,527 clips, CC-BY-4.0
DATA_FALLBACK_REPO = "pipecat-ai/smart-turn-data-v3.1-test"
DATA_FALLBACK_REV = "22b4ec796d222da74beac14245603fba7653ac3f"
SAMPLE_RATE = 16000
WINDOW_S = 8
