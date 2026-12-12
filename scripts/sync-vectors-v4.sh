#!/usr/bin/env bash
# Copy the connectivity v2 (wire 4) golden vectors of ANetCore v0.17.1 (read-only source) into
# Packages/ANetKit/Tests/ANetWireTests/Vectors/v017/ and write v017/VERSION (tag + sha256 of each file).
# The v0.16.2 set in Vectors/core stays as pinned by scripts/sync-vectors.sh. Run again only after a deliberate ANetCore bump.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${ANETCORE_DIR:-/data/projs/anet-research/ANetCore}"
DST="$ROOT/Packages/ANetKit/Tests/ANetWireTests/Vectors/v017"
mkdir -p "$DST"
FILES=(
  golden/testdata/vec-push-1.json golden/testdata/vec-standby-1.json golden/testdata/vec-peercred-1.json
  golden/testdata/vec-peercred-2.json golden/testdata/vec-grant-key8-1.json golden/testdata/vec-grant-key8-2.json
  golden/testdata/vec-grant-2.json golden/testdata/ws-frames-v4.json
)
TAG="$(git -C "$SRC" describe --tags --exact-match 2>/dev/null || git -C "$SRC" describe --tags 2>/dev/null || echo unknown)"
{
  echo "ANetCore $TAG"
  for f in "${FILES[@]}"; do
    git -C "$SRC" show "$TAG:$f" > "$DST/$(basename "$f")"
    printf '%s  %s\n' "$(sha256sum "$DST/$(basename "$f")" | cut -d' ' -f1)" "$(basename "$f")"
  done
} > "$DST/VERSION"
echo "synced ${#FILES[@]} files ($TAG)"
