#!/usr/bin/env bash
# 把端侧模型取到仓库根的 Models/（gitignored）。目前只有 Jev 意图模型：Models/HiIntent/{HiIntent.mlpackage, tokenizer.json, jev.json}。
# 用法：scripts/fetch-models.sh [变体目录名]      缺省 HiIntent（发货版：Gemma-3-270M 10 层 int8）；也可 HiIntent-gemma3-c6（更小的 6 层）/ HiIntent-qwen3-c4（Qwen 变体需要另一种分词器，目前 App 不支持）
# 来源：$HI_MODELS_SRC（缺省 /data/projs/anet-ios-models）。模型由 tools/jev 训练，不进 git。
# 之后：App 构建会把 Models/HiIntent 打进 bundle（project.yml 的可选目录）；scripts/mac.sh sync 会把它带到 Mac。没有它 App 照常构建、意图判别回退到规则。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${HI_MODELS_SRC:-/data/projs/anet-ios-models}/${1:-HiIntent}"
DST="$ROOT/Models/HiIntent"
[[ -f "$SRC/jev.json" && -d "$SRC/HiIntent.mlpackage" && -f "$SRC/tokenizer.json" ]] || { echo "model source incomplete: $SRC" >&2; exit 1; }
want=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["sha256"]["tokenizer.json"])' "$SRC/jev.json")
got=$(sha256sum "$SRC/tokenizer.json" | cut -d' ' -f1)
[[ "$want" == "$got" ]] || { echo "tokenizer.json sha256 mismatch (jev.json says $want, file is $got)" >&2; exit 1; }
# mlpackage：jev.json 的算法（排序后的相对路径，逐行 "<relpath>\0<sha256>\n" 再 sha256）。
python3 - "$SRC" <<'PY'
import hashlib, json, os, sys
src = sys.argv[1]
want = json.load(open(os.path.join(src, "jev.json")))["sha256"]["HiIntent.mlpackage"]
root = os.path.join(src, "HiIntent.mlpackage")
rels = sorted(os.path.relpath(os.path.join(d, f), root) for d, _, fs in os.walk(root) for f in fs)
h = hashlib.sha256()
for r in rels:
    h.update(r.encode() + b"\0" + hashlib.sha256(open(os.path.join(root, r), "rb").read()).hexdigest().encode() + b"\n")
if h.hexdigest() != want:
    sys.exit(f"HiIntent.mlpackage sha256 mismatch: jev.json {want[:12]}..., computed {h.hexdigest()[:12]}...")
PY
mkdir -p "$DST"
rsync -a --delete "$SRC/HiIntent.mlpackage" "$SRC/tokenizer.json" "$SRC/jev.json" "$DST/"
# Gemma Terms of Use 3.1：随模型分发必须附 Notice 文本、条款全文和使用政策（唯一来源 tools/jev/legal，进 bundle 的 HiIntent/ 目录）。
if grep -qi '"licence": *"Gemma' "$DST/jev.json"; then
  cp "$ROOT"/tools/jev/legal/NOTICE.txt "$ROOT"/tools/jev/legal/GEMMA-TERMS-OF-USE.txt "$ROOT"/tools/jev/legal/GEMMA-PROHIBITED-USE-POLICY.txt "$DST/"
fi
echo "Models/HiIntent ready ($(du -sh "$DST" | cut -f1)), model sha $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["sha256"]["HiIntent.mlpackage"][:12])' "$DST/jev.json")"
