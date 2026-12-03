"""Numpy-only check of the exported goldens: re-derive features from the raw audio using ONLY features-spec.json
and mel_filters.f32 (i.e. what the Swift port has), compare with the official features.

  python check_goldens.py /data/projs/anet-ios-models/SmartTurn
"""
import json, sys
from pathlib import Path
import numpy as np


def features_from_spec(audio, filt):
    N = 128000
    a = np.asarray(audio, np.float32)
    a = a[-N:] if len(a) > N else np.pad(a, (N - len(a), 0))
    x = a.astype(np.float64)
    x = (x - x.mean()) / np.sqrt(x.var() + 1e-7)
    x = np.pad(x, (200, 200), mode="reflect")
    idx = np.arange(400)[None, :] + 160 * np.arange(801)[:, None]
    win = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(400) / 400)
    p = np.abs(np.fft.rfft(x[idx] * win, axis=1)) ** 2
    m = np.log10(np.maximum(filt.T.astype(np.float64) @ p.T, 1e-10))[:, :-1]
    m = np.maximum(m, m.max() - 8.0)
    return ((m + 4.0) / 4.0).astype(np.float32)


def main(root):
    root = Path(root); g = root / "goldens"
    filt = np.fromfile(root / "mel_filters.f32", dtype="<f4").reshape(201, 80)
    man = json.load(open(g / "manifest.json"))["items"]
    worst = 0.0
    for it in man:
        a = np.fromfile(g / it["audio"], dtype="<f4"); f = np.fromfile(g / it["features"], dtype="<f4").reshape(80, 800)
        assert len(a) == it["audio_samples"]
        d = float(np.abs(features_from_spec(a, filt) - f).max()); worst = max(worst, d)
    print(f"{len(man)} goldens, worst max-abs feature diff {worst:.2e}")
    assert worst < 1e-3


if __name__ == "__main__":
    main(sys.argv[1])
