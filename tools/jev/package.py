"""在 Ink93 上组装 /data/projs/anet-ios-models/HiIntent/（不进 git）并把小 goldens 放进 tools/jev/goldens/。
前提：export 目录已在 Mac 上（mac_verify.sh 拉过去的），小文件通过 cmax 取。

python package.py --run final --variant int8 --gold-f1 0.93 [--out /data/projs/anet-ios-models/HiIntent]
"""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import subprocess
from pathlib import Path

S = Path("/tmp/claude-1001/-data-projs-anet-ios/1c091f57-9ad8-401f-91d3-5cbc1d28b7e6/scratchpad")
HERE = Path(__file__).resolve().parent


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
    ap.add_argument("--variant", default="int8")
    ap.add_argument("--gold-f1", type=float, required=True)
    ap.add_argument("--out", default="/data/projs/anet-ios-models/HiIntent")
    ap.add_argument("--no-repo-goldens", action="store_true")
    a = ap.parse_args()
    out = Path(a.out)
    R = f"/data60T/anethi-jev/runs/{a.run}/export"
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    # 模型包：Mac -> 这里（局域网）
    sh(f"rsync -a mac:work/anethi-jev/{a.run}/export/HiIntent-{a.variant}.mlpackage/ {out}/HiIntent.mlpackage/")
    for f in ("tokenizer.json", f"jev-{a.variant}.json", "golden-tokens.jsonl", "golden-logits.jsonl"):
        data = sh(f"{S}/cx 'cat {R}/{f}'")
        (out / ("jev.json" if f.startswith("jev-") else f)).write_text(data)
    j = json.load(open(out / "jev.json"))
    j["metrics"]["gold_macro_f1"] = a.gold_f1
    j["metrics"]["ece_after_by_head"] = j["metrics"]["ece_after"]
    j["metrics"]["ece_after"] = j["metrics"]["ece_after_by_head"]["mode"]
    j["metrics"]["ece_before_by_head"] = j["metrics"].pop("ece_before")
    j["sha256"] = {"HiIntent.mlpackage": sha_dir(out / "HiIntent.mlpackage"), "tokenizer.json": sha_dir(out / "tokenizer.json")}
    json.dump(j, open(out / "jev.json", "w"), indent=1, ensure_ascii=False)
    # golden-logits：补上 Core ML（该变体、CPU_ONLY）在 Mac 上的概率
    rows = [json.loads(l) for l in open(out / "golden-logits.jsonl")]
    inp = "\n".join(json.dumps({"id": str(i), "ids": r["ids"]}) for i, r in enumerate(rows)) + "\n"
    Path(S / "gl-in.jsonl").write_text(inp)
    sh(f"scp -q {S}/gl-in.jsonl mac:work/anethi-jev/{a.run}/gl-in.jsonl")
    sh(f"ssh mac 'cd ~/work/anethi-jev && venv/bin/python mac_eval.py acc --pkg {a.run}/export/HiIntent-{a.variant}.mlpackage --pad-id {j['pad_id']} --inp {a.run}/gl-in.jsonl --out {a.run}/gl-out.jsonl --units cpu_only'")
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
