#!/usr/bin/env bash
# Build tools/anetvec (Go, offline) and write Packages/ANetKit/Tests/ANetWireTests/Vectors/generated/*.json.
# tools/anetvec/go.mod carries no replace; this script writes an untracked go.work pointing at $ANETCORE_DIR.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GO="${GO:-/home/ink/.local/go/bin/go}"
ANETCORE_DIR="${ANETCORE_DIR:-/data/projs/anet-ref/ANetCore}"
RIG="${RIG:-${TMPDIR:-/tmp}/anetvec-bin}"
OUT="$ROOT/Packages/ANetKit/Tests/ANetWireTests/Vectors/generated"
mkdir -p "$RIG" "$OUT"
cd "$ROOT/tools/anetvec"
export GOPROXY=off GOWORK="$ROOT/tools/anetvec/go.work"
printf 'go 1.26.6\n\nuse .\n\nreplace github.com/ANetResearch/ANetCore => %s\n' "$ANETCORE_DIR" > go.work
"$GO" build -o "$RIG/anetvec" .
V="$RIG/anetvec"
"$V" coredet > "$OUT/coredet.json"
"$V" identity > "$OUT/identity.json"
"$V" relayauth > "$OUT/relayauth.json"
"$V" pow -bits 12 -n 3 > "$OUT/pow12.json"
"$V" dir > "$OUT/dir.json"
"$V" padme > "$OUT/padme.json"
"$V" enckeys > "$OUT/enckeys.json"
"$V" delegate > "$OUT/delegate.json"
"$V" result > "$OUT/result.json"
"$V" hpke > "$OUT/hpke.json"
"$V" kelmutate > "$OUT/kelmutate.json"
echo "generated into $OUT"
