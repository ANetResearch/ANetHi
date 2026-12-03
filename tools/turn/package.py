"""Stage the deliverable directory (not in git):

  python package.py --coreml work/coreml --variant int8 --export export --out /data/projs/anet-ios-models/SmartTurn

  SmartTurn.mlpackage (the shipping variant), variants/ (others), features-spec.json, mel_filters.f32, goldens/,
  LICENSE (BSD-2, Daily), NOTICE, SHA256SUMS
"""
import argparse, hashlib, shutil
from pathlib import Path

NOTICE = """Smart Turn v3.2 (SmartTurn.mlpackage and variants/)

Weights and model code: pipecat-ai/smart-turn (https://github.com/pipecat-ai/smart-turn, commit 4e12f2bbef04e47c348836f57100885f6973a5ae)
and pipecat-ai/smart-turn-v3 (https://huggingface.co/pipecat-ai/smart-turn-v3, revision f766f81d3cfdf7737ac64aad813d91bbfd56bf93),
Copyright (c) 2024-2025, Daily. BSD 2-Clause License (see LICENSE).

The network is a Whisper Tiny encoder (OpenAI; open weights, MIT / Apache-2.0) with an attention-pooling head, fine-tuned by
Daily on the CC-BY-4.0 smart-turn datasets (contributors: Pipecat team, Liva AI, Midcentury, MundoAI, and CC-0 freesound background noise).

These Core ML packages are a conversion of the official smart-turn-v3.2-gpu.onnx (fp32) weights by ANet Hi (tools/turn in the app repo):
fp16 compute, optional weight-only int8 (linear, per-channel). The test data used to evaluate it is pipecat-ai/smart-turn-data-v3.2-test (CC-BY-4.0).
"""


def sha(p):
    h = hashlib.sha256(); h.update(p.read_bytes()); return h.hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--coreml", required=True); ap.add_argument("--variant", default="int8")
    ap.add_argument("--export", required=True); ap.add_argument("--out", required=True)
    ap.add_argument("--license", default=None)
    a = ap.parse_args(); out = Path(a.out); out.mkdir(parents=True, exist_ok=True)
    cm = Path(a.coreml)
    for dst in (out / "SmartTurn.mlpackage", out / "variants"):
        if dst.exists(): shutil.rmtree(dst)
    shutil.copytree(cm / f"SmartTurn-{a.variant}.mlpackage", out / "SmartTurn.mlpackage")
    (out / "variants").mkdir()
    for p in sorted(cm.glob("SmartTurn-*.mlpackage")):
        shutil.copytree(p, out / "variants" / p.name)
    ex = Path(a.export)
    for f in ("features-spec.json", "mel_filters.f32"):
        shutil.copy(ex / f, out / f)
    if (out / "goldens").exists(): shutil.rmtree(out / "goldens")
    shutil.copytree(ex / "goldens", out / "goldens")
    (out / "NOTICE").write_text(NOTICE)
    lines = []
    for p in sorted(out.rglob("*")):
        if p.is_file() and p.name != "SHA256SUMS" and not any(x.startswith(("_", "official", "work", "export")) for x in p.relative_to(out).parts[:1]):
            lines.append(f"{sha(p)}  {p.relative_to(out)}")
    (out / "SHA256SUMS").write_text("\n".join(lines) + "\n")
    print("PACKAGED", len(lines), "files")


if __name__ == "__main__":
    main()
