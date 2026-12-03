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

(extended by the TRAIN stream: bake-off, train, calibrate, prune, export.)
