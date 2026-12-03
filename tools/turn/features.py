"""The official smart-turn v3 front-end, exactly as upstream inference.py / audio_utils.py:

  audio (16 kHz mono float32) -> keep last 8 s, or LEFT-pad with zeros to 8 s (128000 samples)
  -> WhisperFeatureExtractor(chunk_length=8)(..., padding="max_length", max_length=128000, truncation=True,
                                             do_normalize=True)
  -> float32 [80, 800]

`mel_numpy()` is an independent numpy re-statement of that pipeline (the spec the Swift port follows);
`check_spec()` asserts it matches the HF extractor.
"""
import numpy as np

SR = 16000
N = 8 * SR


def window8(audio):
    a = np.asarray(audio, dtype=np.float32)
    if len(a) > N:
        return a[-N:]
    if len(a) < N:
        return np.pad(a, (N - len(a), 0))
    return a


_fe = None


def hf_features(audio):
    """Official path. Returns [80, 800] float32."""
    global _fe
    if _fe is None:
        from transformers import WhisperFeatureExtractor
        _fe = WhisperFeatureExtractor(chunk_length=8)
    out = _fe(window8(audio), sampling_rate=SR, return_tensors="np", padding="max_length",
              max_length=N, truncation=True, do_normalize=True)
    return out.input_features.squeeze(0).astype(np.float32)


def mel_filters():
    """Slaney-scale, slaney-normalised 80-band filter bank, 0..8000 Hz, n_fft=400 -> [201, 80]."""
    from transformers.audio_utils import mel_filter_bank
    return mel_filter_bank(num_frequency_bins=201, num_mel_filters=80, min_frequency=0.0, max_frequency=8000.0,
                           sampling_rate=SR, norm="slaney", mel_scale="slaney").astype(np.float32)


def mel_numpy(audio, filters=None):
    """Independent spec implementation (float64 internally). Steps match the Whisper extractor:
    1 window8; 2 x=(x-mean)/sqrt(var+1e-7) over all 128000 samples (population variance, zero padding included);
    3 reflect-pad 200 each side; 4 frames of 400 with hop 160, periodic Hann; 5 |rFFT|^2 -> 801 frames, drop last;
    6 mel = filters^T @ power; 7 log10(max(mel,1e-10)); 8 max(x, max(x)-8); 9 (x+4)/4."""
    f = mel_filters() if filters is None else filters
    x = window8(audio).astype(np.float64)
    x = (x - x.mean()) / np.sqrt(x.var() + 1e-7)
    x = np.pad(x, (200, 200), mode="reflect")
    n_frames = 1 + (len(x) - 400) // 160                      # 801
    idx = np.arange(400)[None, :] + 160 * np.arange(n_frames)[:, None]
    win = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(400) / 400)  # periodic hann
    p = np.abs(np.fft.rfft(x[idx] * win, axis=1)) ** 2          # [801, 201]
    m = f.astype(np.float64).T @ p.T                             # [80, 801]
    m = np.log10(np.maximum(m, 1e-10))[:, :-1]
    m = np.maximum(m, m.max() - 8.0)
    return ((m + 4.0) / 4.0).astype(np.float32)


def check_spec(n=5):
    rng = np.random.default_rng(1)
    for L in (16000, 50000, 128000, 150000, 3000):
        a = (rng.standard_normal(L) * 0.1).astype(np.float32)
        d = np.abs(hf_features(a) - mel_numpy(a)).max()
        print("len", L, "max abs diff hf vs numpy spec", d)
        assert d < 2e-4
