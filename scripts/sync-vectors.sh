#!/usr/bin/env bash
# Copy the ANetCore golden vector files (read only source) into Packages/ANetKit/Tests/ANetWireTests/Vectors/core/
# and write Vectors/VERSION (tag + sha256 of each file). Run again only after a deliberate ANetCore bump.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${ANETCORE_DIR:-/data/projs/anet-ref/ANetCore}"
DST="$ROOT/Packages/ANetKit/Tests/ANetWireTests/Vectors"
mkdir -p "$DST/core"
FILES=(
  seal/testdata/rfc9180-a2-1.json seal/testdata/vec-sealed-2a.json seal/testdata/vec-sealed-2b.json
  seal/testdata/vec-sealed-2c.json seal/testdata/vec-sealed-preview-1.json seal/testdata/vec-enckeys-2.json
  seal/testdata/vec-dack-1.json identity/testdata/vec-kel-2a.json identity/testdata/vec-kel-2b.json
  identity/testdata/vec-kel-2n.json identity/testdata/vec-recovery-1.json identity/testdata/vec-ksn-1.json
  relayauth/testdata/vec-session-1.json dirbox/testdata/vec-dir-1.json regpow/testdata/vec-regpow-1.json
  evidence/testdata/vec-ev2-1.json golden/testdata/index.json
)
TAG="$(git -C "$SRC" describe --tags 2>/dev/null || echo unknown)"
{
  echo "ANetCore $TAG"
  for f in "${FILES[@]}"; do
    cp "$SRC/$f" "$DST/core/$(basename "$f")"
    printf '%s  %s\n' "$(sha256sum "$SRC/$f" | cut -d' ' -f1)" "$(basename "$f")"
  done
} > "$DST/VERSION"
echo "synced ${#FILES[@]} files ($TAG)"
