# tools/turn: Smart Turn v3.2 -> Core ML (turn-completion model for guided dictation)

Contract: the lead's guided-dictation sketch. The turn model decides, after >= 300 ms of silence and on the last
<= 8 s of 16 kHz mono audio, whether the speaker has **finished** or is only pausing to think.
Model: `pipecat-ai/smart-turn-v3` v3.2 (BSD-2-Clause, Whisper-Tiny encoder + attention pooling + MLP, ~8 M params,
23 languages incl. Chinese). **Not used:** Qwen-Audio-Jev (CC BY-NC-SA weights).
Results and decisions: `runs/<name>/report.md`.

Pins (single source: `pins.py`)

| artefact | pin |
|---|---|
| weights `pipecat-ai/smart-turn-v3` | `f766f81d3cfdf7737ac64aad813d91bbfd56bf93` (files `smart-turn-v3.2-{cpu,gpu}.onnx`) |
| code `github.com/pipecat-ai/smart-turn` | `4e12f2bbef04e47c348836f57100885f6973a5ae` |
| test set `pipecat-ai/smart-turn-data-v3.2-test` | `dfc179241fee65b0efe81ca37786f41ce26f38ec` (31,527 clips, CC-BY-4.0); fallback v3.1-test `22b4ec79...` (not needed) |

## Files

| file | role |
|---|---|
| `pins.py`, `download.py` | pinned fetch of model files, code (git) and test set |
| `features.py` | the official front-end (HF `WhisperFeatureExtractor`, 8 s window) **and** `mel_numpy()`, an independent spec implementation (what Swift reproduces); `check_spec()` |
| `model.py` | plain-PyTorch re-implementation (names identical to upstream `SmartTurnV3Model`), trace-friendly |
| `onnx_to_torch.py` | maps the official fp32 ONNX initialisers into `model.py`, asserts parity with ORT (5.96e-8) |
| `extract.py` | decodes the test set once, caches official features (`feats.f32`), 8 s windows and metadata |
| `eval_ref.py` | scores an ONNX or torch model on the cached features (sharded, 1 thread/process) -> metrics per language and dataset |
| `convert.py` | torch -> Core ML mlprogram (iOS 18); variants fp32 (diagnostic), fp16, int8, int4b32, pal6; `--from-fp16` derives the compressed variants from an existing fp16 package (used on the Mac) |
| `emulate.py` | decompresses each package's weights with coremltools and scores the **whole** test set with them in torch (Linux cannot predict); weight-exact, fp32 activations |
| `prep_mac.py`, `mac_predict.py` | Mac side: 500-clip parity subset, real Core ML predict, latency per compute unit |
| `goldens.py` | feature spec json + mel filter bank + 20 goldens (raw audio -> official features -> reference probabilities) for the Swift tests |
| `probes.py` | spec-vs-HF probability parity and trailing-silence sweep |
| `report.py` | tables for the report from probability files |

## Reproduce

```
# cmax (CPU only; never GPUs):  export CUDA_VISIBLE_DEVICES="" HF_HOME=/data60T/anethi-turn/hf TURN_HOME=/data60T/anethi-turn
python download.py                                  # model files, code @pin, test set (4.8 GB)
python extract.py --procs 48                        # features cache (8 GB feats.f32 + 8 GB audio8.i16), ~2 min
python eval_ref.py --name onnx-cpu --onnx art/smart-turn-v3.2-cpu.onnx
python eval_ref.py --name onnx-gpu --onnx art/smart-turn-v3.2-gpu.onnx      # the fp32 reference, weights source
python onnx_to_torch.py --onnx art/smart-turn-v3.2-gpu.onnx --out art/smartturn_v3.2_fp32.pt
python convert.py --weights art/smartturn_v3.2_fp32.pt --out art/coreml --variants fp32,fp16,int8,int4b32,pal6
python emulate.py --coreml art/coreml --out art/emu ; for v in fp16 int8 int4b32 pal6; do python eval_ref.py --name emu-$v --torch art/emu/$v.pt; done
python prep_mac.py --out macdata ; python goldens.py --out export ; python probes.py --out work/probes.json
# Mac (predict + latency only; coremltools venv; no simulator):
python mac_predict.py parity --pkg coreml/SmartTurn-int8.mlpackage --units CPU_ONLY --data macdata --out macout
python mac_predict.py bench  --pkg coreml/SmartTurn-int8.mlpackage --data macdata --out macout
# anywhere (numpy only):
python report.py --work <dir> --out <dir>
```

Hosts: the cmax link goes through emax and is slow (~100 KB/s); the Linux <-> Mac link is ~50-100 KB/s. That is why the
Mac gets only the fp16 package (`convert.py --from-fp16` re-derives int8/int4 there; weight files were verified
byte-identical to the cmax ones; pal6 uses k-means and is *not* reproducible bit for bit) and a 500-clip parity subset
(float16 features, lossless for the fp16-compute models) instead of the 4 GB full feature set.

## Model package contract (`/data/projs/anet-ios-models/SmartTurn/`, not in git)

* `SmartTurn.mlpackage` = the shipping variant (see report). Input `input_features` float32 `[1, 80, 800]`, output
  `probability` float32 `[1, 1]`; decision `p > 0.5` (upstream; tune per language, see report).
* `features-spec.json` + `mel_filters.f32` (201x80) = everything needed to reproduce the front-end in Swift.
* `goldens/` = 20 clips: raw float32 audio, official features, reference probabilities (`manifest.json`).
* `LICENSE` (BSD-2, Daily), `NOTICE`, `SHA256SUMS`. Repo: `THIRD-PARTY-NOTICES.md` entry.
