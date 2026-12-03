# tools/jev: Jev intent model, data and training

Contract: `docs/design/intent/00-spec.md` (sections 1-6, clarifications in section 12).
This README covers the **DATA** stream end to end. The TRAIN stream extends it below the line
"Training (TRAIN stream)".

## Layout

| file | role |
|---|---|
| `serialize.py` | `DecisionContext -> body` (spec 4.1, byte-exact; the Swift port must match). `validate()` checks the canonical form |
| `tests/test_serialize.py` | one test per serialisation rule |
| `guideline.py` | the label guideline text (spec 2-3 + clarifications G1-G7). Shared by generator and verifier |
| `contexts.py` | realistic context prior (not uniform), style cards, deterministic shard plan |
| `llm.py` | minimal DeepSeek client. Key only from the process environment, never printed or written |
| `gen.py` | generation with `deepseek-flash` |
| `rows.py` | raw shards -> validated rows, dedupe, language detection |
| `verify.py` | independent relabel with `deepseek-v4-pro`, filter, disagreement report |
| `split.py` | stratified train/val (val 10%), grouped by normalised text; writes `data/sample.jsonl` |
| `stats.py` | `runs/data-report.md` |

## Environment

```
python3 -m venv tools/jev/.venv && tools/jev/.venv/bin/pip install httpx pytest
tools/jev/.venv/bin/python -m pytest tools/jev/tests        # serializer rules
```

Data lives outside git. Set `JEV_DATA` (default `tools/jev/data`, gitignored) and optionally `JEV_RUNS`
(default `tools/jev/runs`; reports `*.md` are committed, `*.jsonl` are ignored).
The full data set sits at `/data/projs/anet-ios-models/jev-data/` on Ink93 and is copied to
`cmax:/data60T/anethi-jev/data/`. `tools/jev/data/sample.jsonl` (200 random rows) is the only committed data.

## Pipeline

All commands run on Ink93 from `tools/jev/`. The key is sourced into the process environment only:

```
export JEV_DATA=/data/projs/anet-ios-models/jev-data
set -a; . ~/.config/anethi/secrets.env; set +a

python gen.py    --per-mode 3500 --contrast 120 --concurrency 16   # 1. generate  -> $JEV_DATA/raw/gen-v1.jsonl
python verify.py --concurrency 16                                  # 2. verify    -> $JEV_DATA/verify/verdicts.jsonl, verified/kept.jsonl, runs/verify/*
python split.py                                                    # 3. split     -> $JEV_DATA/split/{train,val}.jsonl, data/sample.jsonl
python stats.py                                                    # 4. report    -> runs/data-report.md
```

Both `gen.py` and `verify.py` are resumable (append-only files, finished shard ids / body hashes are skipped).
`gen.py --dry-run` prints one prompt per mode without calling the API; `--limit N` is a smoke test.

### 1. Generation (`gen.py`)

A **shard** is one API call. `contexts.make_plan` builds a deterministic list (shard id -> seed):

- `std` shards: target mode + one sampled context (via, stage and age, last and age, agents, attachment types)
  + a style card (language zh 45% / en 30% / mixed 25%; length from 1-4 words to a 420-character paragraph;
  register; persona such as student, PM, parent, engineer, doctor, shop owner, retiree; typos in 15%; voice
  transcript style when via=voice) + the guideline + the per-mode brief with **boundary cases and hard
  negatives**. The model returns ~10 items (`text`, plus `ocr`, `scene`, `link` when media is attached, plus
  its own `where` for task and `affirm` for reply).
- `contrast` shards: short ambiguous utterances ("好的", "ok", "再来一个", "不对"...) written once for a context with
  something on the stage (label `reply`) and once for the same context with `stage=none` (the generator names
  the mode, mostly `chat`). The two rows are kept together, so the same words get different labels under
  different stages.
- The context prior is conditional on the mode: `stage=none` is the most common (about 56%), `reply` is only
  sampled with `stage != none`, media in about 20% of rows (more for `note`, almost none for `app`/`reply`),
  `voice` about 20%, `agents=phone|both` most common.
- Generator: `deepseek-flash`, thinking disabled, temperature 1.0, JSON mode, concurrency 16, 7 retries with
  backoff.

### 2. Verification (`verify.py`)

`deepseek-v4-pro` (reasoning effort low, temperature 0) sees **only** `serialize(ctx)` plus the guideline,
10 messages per call, and returns `mode / where / affirm`. A row is kept when the generator and the verifier
agree on `mode` and, where applicable, on `where` (task) and `affirm` (reply). The report gives the disagreement
rate per mode, the confusion matrix, the where/affirm rates, and 200 sampled disagreements are saved to
`runs/verify/disagreements.sample.jsonl` (ignored by git) for human review. Dedupe happens before verification
and uses normalised text + context (`rows.dedupe`): identical key and label keeps one row, identical key with
conflicting labels drops all of them.

### 3. Split (`split.py`)

Grouped by normalised text (contrast pairs and repeated phrases stay on one side), stratified by mode, val 10%.
Row format:

```json
{"id":"<body sha1[:16]>","ctx":{"via":"typed","stage":"none","stage_age":"old","last":"none","last_age":"old",
 "agents":"phone","att":[],"ocr":"","scene":[],"link":"","text":"..."},
 "mode":"note","where":null,"affirm":null,"lang":"zh","src":"gen-v1"}
```

`lang` is detected from the text (CJK only = zh, Latin only = en, both = mixed). `where` is set only for `task`,
`affirm` only for `reply`; the training code masks the other rows for those heads.

The gold set (`data/gold/`, WP-GOLD) is independent and never read here.

---

## Training (TRAIN stream)

Everything here runs on **cmax, CPU only**: `nvidia-smi` reports "GPU requires reset" for GPU 1 (cuInit fails with error 100,
dmesg shows NVRM assertions since boot) and GPU 0 belongs to another job, so no GPU is used (`CUDA_VISIBLE_DEVICES=""`,
`JEV_DEVICE=cpu`; bf16 autocast on AMX). Work dir `/data60T/anethi-jev` (venv with the system python 3.10, torch/transformers borrowed
read-only through a `.pth` to an existing venv, peft/coremltools/accelerate installed with `pip --no-deps`). The cmax link is slow
(~55 KB/s per TCP stream): models are downloaded on cmax with `pdl.py`-style parallel ranged GETs, packages go cmax -> Mac with
parallel `scp` chunks (Mac reaches cmax directly, key through an agent), never through the Linux box.

| file | role |
|---|---|
| `jevlib.py` | backbone table, prompt wrapper (prefix/suffix per family), label-word candidates, pruned tokenizer wrapper `Tok` (truncation rule), batching, metrics, `JevHead` |
| `prune_vocab.py` | spec 6.6: keep = seen in data + all CJK/ASCII pieces <= 3 + byte alphabet + specials + label tokens + BPE merge-parent closure; writes pruned `tokenizer.json`, `keep_ids.json`, `meta.json` (prefix/suffix ids, label tokens), `extra.pt` (final-norm weight, label rows of the original LM head) |
| `trainlib.py` | `JevNet` (backbone + norm + 12-row head), LoRA wrapper, training loop, cached-hidden-state head training |
| `bakeoff.py`, `bakeoff_report.py` | backbone x layer cut x {frozen Jev head, Jev+ LoRA}; table + selection rule |
| `train.py` | final training (merges LoRA, saves `final.pt` and val logits) |
| `calibrate.py` | per-head temperature (LBFGS on log T), ECE before/after, reliability bins, per-mode thresholds |
| `handlm.py` | hand-written Qwen3/Gemma3 forward + head for Core ML (fp16-safe RMSNorm, residual scale `alpha`, left padding via cumsum positions) |
| `export.py` | HandLM parity check, Core ML conversion (fp16, int8 per-channel, int4 block 32), `jev-*.json`, goldens |
| `predict.py` | reference predictor (Core ML on macOS or torch) + the pure part of the spec 8.2 policy |
| `mac_eval.py`, `evaltools.py` | macOS predict/latency; Linux-side parity and gold scoring |
| `selftest_handlm.py`, `fp16sim.py`, `actscan.py` | numerics checks (fp32 parity, fp16 simulation, activation scan) |
| `torch_eval.py`, `final_report.py`, `package.py` | fp32 logits for comparison, report tables, package assembly on Ink93 |
| `bench_step.py`, `bench_prof.py`, `mk_smoke.py` | CPU step timing / profiling (found the LoRA-dropout bottleneck), smoke checkpoints for the export chain |

Run order for a new run (`--name <run>`): `prune_vocab.py --bb <bb>` -> `bakeoff.py --bb <bb>` -> `bakeoff_report.py` ->
`train.py --bb --cut --mode lora --name <run>` -> `calibrate.py --name <run>` -> `export.py --name <run>` ->
`evaltools.py inputs`, Mac: `mac_eval.py acc|lat`, `evaltools.py parity|gold`. Reports are in `runs/` (`runs/final/report.md` is the summary).

### The prompt and the heads

Prompt = `prefix` + `serialize(ctx)` + `suffix`, e.g. for Qwen3 `<|im_start|>user\nClassify the intent of this message.\n` ... `\n<|im_end|>\n<|im_start|>assistant\nmode:`.
One forward pass, left padded; the hidden state of the last token (`mode:`) goes through the final RMSNorm (initialised from the backbone,
trained) and one `Linear(H, 12)`: rows 0-6 `mode`, 7-8 `where`, 9-11 `affirm`. Each row starts from the LM-head row of one single-token label word
(` note`, ` remind`, ... ` phone`, ` computer`, ` yes`, ` no`, ` other`; recorded in `jev.json`). `where` is trained on `task` rows only and `affirm` on `reply` rows only (masked cross-entropy).
Body longer than the window: first 64 body tokens + the tail (see `jev.json` `truncate`).

### fp16 note (important for anyone re-exporting)

The Gemma-3 residual stream reaches ~1e5 (> fp16 max 65504) at a few positions; Qwen3 about 8e3. `handlm.py` rescales the residual stream by a power of two
`alpha` (exactly equivalent maths: embeddings, post-norm weights / o_proj / down_proj, eps of residual-facing norms) so that the fp32 peak is <= 10000;
`fp16sim.py` shows Gemma NaNs at alpha 1, is fine at 1/4 and 1/16, and loses small activations at 1/64. RMSNorm is written as `x/max|x|` first so squares never overflow.

### Where the model package is (fetch hints)

Not in git (weights, tokenizer > 1 MB). On Ink93: `/data/projs/anet-ios-models/HiIntent/` with `HiIntent.mlpackage`, `tokenizer.json`, `jev.json`,
`golden-tokens.jsonl`, `golden-logits.jsonl` (rule-selected: Gemma-3-270M, 6 layers, int8, 68.8 MB). Alternatives with the same layout:
`HiIntent-gemma3-c10/` (10 layers, 91.3 MB, better on gold, see `runs/final/report.md` section 7) and `HiIntent-qwen3-c4/` (Apache-2.0, 117.6 MB).
`scripts/fetch-models.sh` should rsync `/data/projs/anet-ios-models/HiIntent/` (or the same directory from `cmax:/data60T/anethi-jev/runs/final-g6/export/`,
files `HiIntent-int8.mlpackage` -> `HiIntent.mlpackage`, `jev-int8.json` -> `jev.json`, `tokenizer.json`, goldens) and check `jev.json` `sha256`
(algorithm in `sha256_algo`). Small goldens, `jev.json` and the run reports are committed: `goldens/`, `runs/`.
Working copies on the box: `cmax:/data60T/anethi-jev/runs/{final-g6,final-g10,final-g14,final-q4}/` (checkpoints `final.pt`, `export/`, `macout/`), `Mac:~/work/anethi-jev/<run>/`.
