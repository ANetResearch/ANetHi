"""Export goldens + the feature spec for the Swift port.

  python goldens.py --out $TURN_HOME/export

 - features-spec.json : every constant of the front-end (n_fft, hop, window, mel filter bank 201x80 slaney, ...)
 - mel_filters.f32    : the 201x80 filter bank, float32 little-endian, row-major [freq][mel]
 - goldens/manifest.json + audio_XX.f32 (raw 16 kHz mono float32 clip as fed to the extractor, ORIGINAL length)
   + feat_XX.f32 (official [80,800] float32 row-major [mel][frame]) + reference probabilities (ORT fp32/int8)
20 clips: 8 Chinese, 8 English, 4 other; lengths from <1 s to > 8 s (truncation path).
"""
import argparse, glob, io, json, os, sys
from pathlib import Path
import numpy as np

HOME = Path(os.environ.get("TURN_HOME", "/data60T/anethi-turn"))
sys.path.insert(0, str(Path(__file__).parent))
import features, pins


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--out", required=True)
    a = ap.parse_args(); out = Path(a.out); (out / "goldens").mkdir(parents=True, exist_ok=True)
    import pyarrow.parquet as pq, soundfile as sf, onnxruntime as ort
    flt = features.mel_filters()
    flt.astype("<f4").tofile(out / "mel_filters.f32")
    spec = {
        "sample_rate": 16000, "window_samples": 128000, "window_seconds": 8,
        "window_rule": "keep the last 128000 samples; if shorter, LEFT-pad with zeros to 128000 (audio_utils.truncate_audio_to_last_n_seconds)",
        "normalise_waveform": "x = (x - mean) / sqrt(var + 1e-7) over all 128000 samples, population variance, float32 math ok (padding zeros included)",
        "stft": {"n_fft": 400, "hop": 160, "window": "hann periodic: 0.5 - 0.5*cos(2*pi*n/400), n=0..399",
                 "center": True, "pad": "reflect 200 samples each side (no edge sample repeated)", "frames_before_drop": 801,
                 "drop_last_frame": True, "frames": 800, "power": 2.0, "bins": 201},
        "mel": {"n_mels": 80, "fmin": 0.0, "fmax": 8000.0, "scale": "slaney", "norm": "slaney",
                "file": "mel_filters.f32", "layout": "[201 freq][80 mel] float32 LE; mel[m,t] = sum_f filt[f,m]*power[f,t]"},
        "log": "log10(max(mel, 1e-10)); then x = max(x, max(x over whole [80,800]) - 8.0); then x = (x + 4.0) / 4.0",
        "output": {"name": "input_features", "shape": [1, 80, 800], "dtype": "float32", "layout": "[batch][mel][frame]"},
        "model_output": {"name": "probability", "shape": [1, 1], "decision": "p > 0.5 => turn complete"},
        "reference": "transformers.WhisperFeatureExtractor(chunk_length=8)(audio, sampling_rate=16000, padding='max_length', max_length=128000, truncation=True, do_normalize=True)",
        "pins": {"model": f"{pins.MODEL_REPO}@{pins.MODEL_REV}", "code": f"{pins.CODE_REPO}@{pins.CODE_REV}"},
    }
    json.dump(spec, open(out / "features-spec.json", "w"), indent=1)
    meta = [json.loads(l) for l in open(HOME / "work/meta.jsonl")]
    rng = np.random.default_rng(7)
    by = lambda lang: [i for i, m in enumerate(meta) if m["language"] == lang and not m["synthetic"]] or \
                      [i for i, m in enumerate(meta) if m["language"] == lang]
    pick = []
    for lang, k in (("zho", 8), ("eng", 8)):
        c = by(lang); pick += [int(x) for x in rng.choice(c, k, replace=False)]
    others = [i for i, m in enumerate(meta) if m["language"] in ("jpn", "fra", "deu", "spa")]
    pick += [int(x) for x in rng.choice(others, 4, replace=False)]
    # force length diversity: swap in one very short and two long clips if none present
    ol = lambda i: meta[i]["orig_len"]
    short = [i for i in range(len(meta)) if ol(i) < 24000 and meta[i]["language"] == "zho"][:1]
    long_ = [i for i in range(len(meta)) if ol(i) > 140000 and meta[i]["language"] in ("zho", "eng")][:2]
    pick = pick[:17] + short + long_ if (short and long_) else pick
    want = {i: k for k, i in enumerate(pick)}
    # locate rows
    files = sorted(glob.glob(str(HOME / "hf/hub/datasets--pipecat-ai--smart-turn-data-v3.2-test/snapshots" / pins.DATA_REV / "data/*.parquet")))
    s_cpu = ort.InferenceSession(str(HOME / "art/smart-turn-v3.2-cpu.onnx"), providers=["CPUExecutionProvider"])
    s_gpu = ort.InferenceSession(str(HOME / "art/smart-turn-v3.2-gpu.onnx"), providers=["CPUExecutionProvider"])
    man, off = [], 0
    for p in files:
        f = pq.ParquetFile(p)
        for rg in range(f.metadata.num_row_groups):
            nr = f.metadata.row_group(rg).num_rows
            if any(off <= i < off + nr for i in want):
                rows = f.read_row_group(rg).to_pylist()
                for j, r in enumerate(rows):
                    if off + j in want:
                        k = want[off + j]
                        d, sr = sf.read(io.BytesIO(r["audio"]["bytes"]), dtype="float32", always_2d=True); d = d.mean(1).astype(np.float32)
                        assert sr == 16000
                        ft = features.hf_features(d)
                        d.astype("<f4").tofile(out / "goldens" / f"audio_{k:02d}.f32")
                        ft.astype("<f4").tofile(out / "goldens" / f"feat_{k:02d}.f32")
                        x = ft[None]
                        man.append({"k": k, "id": r["id"], "language": r["language"], "label_complete": r["endpoint_bool"],
                                    "audio_samples": int(len(d)), "audio": f"audio_{k:02d}.f32", "features": f"feat_{k:02d}.f32",
                                    "prob_onnx_fp32": float(s_gpu.run(None, {"input_features": x})[0][0, 0]),
                                    "prob_onnx_int8": float(s_cpu.run(None, {"input_features": x})[0][0, 0])})
            off += nr
    man.sort(key=lambda m: m["k"])
    json.dump({"note": "audio = raw float32 LE mono 16 kHz as fed to the extractor; features = official [80,800] float32 LE [mel][frame]",
               "tolerance": "Swift features should match within 1e-3 max abs (HF numpy vs torch path differ by ~1e-6)",
               "items": man}, open(out / "goldens" / "manifest.json", "w"), indent=1, ensure_ascii=False)
    print("GOLDENS_DONE", len(man), [m["audio_samples"] for m in man])


if __name__ == "__main__":
    main()
