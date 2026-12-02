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
gen() { local name="$1"; shift; "$V" "$@" > "$OUT/$name.json"; }
gen coredet coredet
gen identity identity
gen relayauth relayauth
gen pow12 pow -bits 12 -n 3
gen dir dir
gen padme padme
gen hpke hpke
gen bodies bodies
echo "generated into $OUT"
