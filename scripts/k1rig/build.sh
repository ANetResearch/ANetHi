#!/usr/bin/env bash
# Builds anet-hub for the K1 standby rig from an ANetHub worktree (main with H2) with the test-only tag k1rig: the two files under
# hub/ are copied into the worktree (untracked; never commit them to ANetHub) and the binary goes to OUT (linux and darwin/arm64).
# usage: build.sh HUB_WORKTREE OUT
set -euo pipefail
HUB=$1; OUT=$2; HERE="$(cd "$(dirname "$0")" && pwd)"
cp "$HERE/hub/cmd/anet-hub/zz_k1rig.go" "$HUB/cmd/anet-hub/"
cp "$HERE/hub/internal/fedkeys/zz_k1rig.go" "$HUB/internal/fedkeys/"
mkdir -p "$OUT/bin" "$OUT/bin-darwin-arm64"
(cd "$HUB" && go build -tags k1rig -o "$OUT/bin/anet-hub" ./cmd/anet-hub && GOOS=darwin GOARCH=arm64 go build -tags k1rig -o "$OUT/bin-darwin-arm64/anet-hub" ./cmd/anet-hub)
echo "built $OUT/bin/anet-hub and $OUT/bin-darwin-arm64/anet-hub ($(git -C "$HUB" rev-parse --short HEAD))"
