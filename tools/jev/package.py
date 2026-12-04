"""在 Ink93 上组装 /data/projs/anet-ios-models/HiIntent/（不进 git）并把小 goldens 放进 tools/jev/goldens/。
前提：export 目录已在 Mac 上（mac_verify.sh 拉过去的），小文件通过 cmax 取。

python package.py --run final --variant int8 --gold-f1 0.93 [--out /data/projs/anet-ios-models/HiIntent]
前提：cmax 上 runs/<run>/export/HiIntent-<variant>.mlpackage 已同步到 Mac 的 ~/work/anethi-jev/<run>/export/（Mac 能直连 cmax；Ink93 经 JEV_CMAX_SSH 取小文件）。
同时把 tools/jev/legal/* 放进包（Gemma Terms of Use 3.1：Notice 文本随模型分发）。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import subprocess
from pathlib import Path

import os

HERE = Path(__file__).resolve().parent
# ssh to the training host; override when a ControlMaster wrapper is used (JEV_CMAX_SSH="ssh -o ControlPath=... cmax")
CMAX_SSH = os.environ.get("JEV_CMAX_SSH", "ssh cmax")
# scratch dir for the Mac round trip (golden-logits inputs/outputs)
TMP = Path(os.environ.get("JEV_TMP", "/tmp"))
# mac_eval.py on the Mac, relative to ~/work/anethi-jev
MAC_EVAL = os.environ.get("JEV_MAC_EVAL", "mac_eval.py")


def sh(cmd, **kw):
    return subprocess.run(cmd, shell=True, check=True, capture_output=True, text=True, **kw).stdout


def sha_dir(p: Path) -> str:
    if p.is_file():
        return hashlib.sha256(p.read_bytes()).hexdigest()
    h = hashlib.sha256()
    for f in sorted(x for x in p.rglob("*") if x.is_file()):
        h.update(str(f.relative_to(p)).encode() + b"\0" + hashlib.sha256(f.read_bytes()).hexdigest().encode() + b"\n")
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--run", default="final")
    ap.add_argument("--variant", default="int8", help="int8 | int4b32 | fp16, or int8multi = the multi-function package HiIntent-int8multi.mlpackage (one static function per shape)")
    ap.add_argument("--gold-f1", type=float, required=True)
    ap.add_argument("--out", default="/data/projs/anet-ios-models/HiIntent")
    ap.add_argument("--no-repo-goldens", action="store_true")
    a = ap.parse_args()
    out = Path(a.out)
    # small files: cmax by default; JEV_SRC_DIR (+ JEV_CMAX_SSH="ssh mac") reads them from the Mac's export copy when cmax is unreachable
    R = os.environ.get("JEV_SRC_DIR", f"/data60T/anethi-jev/runs/{a.run}/export")
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    # 模型包：Mac -> 这里（局域网）
    sh(f"rsync -a mac:work/anethi-jev/{a.run}/export/HiIntent-{a.variant}.mlpackage/ {out}/HiIntent.mlpackage/")
    multi = a.variant.endswith("multi")
    base_variant = a.variant[: -len("multi")] if multi else a.variant
    for f in ("tokenizer.json", f"jev-{base_variant}.json", "golden-tokens.jsonl", "golden-logits.jsonl"):
        data = sh(f"{CMAX_SSH} 'cat {R}/{f}'")
        (out / ("jev.json" if f.startswith("jev-") else f)).write_text(data)
    j = json.load(open(out / "jev.json"))
    if multi:
        j["functions"] = {str(L): f"L{L}" for L in j["shapes"]}
        j["quant"] = base_variant
    j["metrics"]["gold_macro_f1"] = a.gold_f1
    j["metrics"]["ece_after_by_head"] = j["metrics"]["ece_after"]
    j["metrics"]["ece_after"] = j["metrics"]["ece_after_by_head"]["mode"]
    j["metrics"]["ece_before_by_head"] = j["metrics"].pop("ece_before")
    j["sha256"] = {"HiIntent.mlpackage": sha_dir(out / "HiIntent.mlpackage"), "tokenizer.json": sha_dir(out / "tokenizer.json")}
    json.dump(j, open(out / "jev.json", "w"), indent=1, ensure_ascii=False)
    # golden-logits：补上 Core ML（该变体、CPU_ONLY）在 Mac 上的概率
    rows = [json.loads(l) for l in open(out / "golden-logits.jsonl")]
    inp = "\n".join(json.dumps({"id": str(i), "ids": r["ids"]}) for i, r in enumerate(rows)) + "\n"
    (TMP / "gl-in.jsonl").write_text(inp)
    sh(f"scp -q {TMP}/gl-in.jsonl mac:work/anethi-jev/{a.run}/gl-in.jsonl")
    sh(f"ssh mac 'cd ~/work/anethi-jev && venv/bin/python {MAC_EVAL} acc {'--multi ' if multi else ''}--pkg {a.run}/export/HiIntent-{a.variant}.mlpackage --pad-id {j['pad_id']} --inp {a.run}/gl-in.jsonl --out {a.run}/gl-out.jsonl --units cpu_only'")
    outl = [json.loads(l) for l in sh(f"ssh mac 'cat ~/work/anethi-jev/{a.run}/gl-out.jsonl'").splitlines()]
    import math

    def sm(x, t):
        m = max(x)
        e = [math.exp((v - m) / t) for v in x]
        s = sum(e)
        return [v / s for v in e]

    temps = {h["name"]: h["temperature"] for h in j["heads"]}
    with open(out / "golden-logits.jsonl", "w") as f:
        for r, o in zip(rows, outl):
            r["probs_coreml"] = {h: sm(o[h], temps[h]) for h in ("mode", "where", "affirm")}
            r["logits_coreml"] = {h: o[h] for h in ("mode", "where", "affirm")}
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    # Gemma 条款要求：Notice 文本 + 条款全文随模型分发
    if "gemma" in j.get("licence", "").lower():
        for f in sorted((HERE / "legal").glob("*")):
            shutil.copy(f, out / f.name)
    # 小 goldens 入库
    gd = HERE / "goldens"
    gd.mkdir(exist_ok=True)
    for f in ([] if a.no_repo_goldens else  ("golden-tokens.jsonl", "golden-logits.jsonl", "jev.json", "tokenizer.json")):
        if (out / f).stat().st_size < 900_000 or f == "jev.json":
            shutil.copy(out / f, gd / f)
    print("package at", out, {p.name: p.stat().st_size for p in out.iterdir() if p.is_file()})
    print("size of mlpackage MB", sum(f.stat().st_size for f in (out / "HiIntent.mlpackage").rglob("*") if f.is_file()) / 1e6)


if __name__ == "__main__":
    main()
