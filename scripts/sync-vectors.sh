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
# RELAYAUTH-3 lives in a Go test file (golden/relayauth_v3_test.go): extract its rows (action, signer, method, path, body hex, preimage, sig hex).
python3 -I - "$SRC/golden/relayauth_v3_test.go" "$DST/core/relayauth-3.json" <<'PY'
import json, re, sys
src = open(sys.argv[1], encoding="utf-8").read()
consts = dict(re.findall(r'^\s*(ra3\w+)\s*=\s*"([^"]*)"', src, re.M))
consts["ra3TS"] = re.search(r'ra3TS\s*=\s*(\d+)', src).group(1)
def lit(expr):
    out = ""
    for part in [p.strip() for p in expr.split("+")]:
        out += part[1:-1] if part.startswith('"') else consts[part]
    return out
rows = []
for m in re.finditer(r'\{relayauth\.Action(\w+),\s*"(\w[\w-]*)",\s*"(\w+)",\s*((?:"[^"]*"|ra3\w+)(?:\s*\+\s*(?:"[^"]*"|ra3\w+))*),\s*"([0-9a-f]*)",\s*"([^"]*)",\s*"([0-9a-f]{128})"\}', src, re.S):
    const, signer, method, path, body, pre, sig = m.groups()
    action = re.search(r'Action%s\s*=\s*"(\w+)"' % const, open(sys.argv[1].replace("golden/relayauth_v3_test.go", "relayauth/relayauth.go"), encoding="utf-8").read()).group(1)
    rows.append({"action": action, "signer": signer, "method": method, "path": lit(path), "body": body, "preimage": pre, "sig": sig})
out = {"id": "RELAYAUTH-3", "source": "golden/relayauth_v3_test.go ra3Rows", "agent_aid": consts["ra3AgentAID"], "peer_aid": consts["ra3PeerAID"],
       "hub_aid": consts["ra3HubAID"], "ts": int(consts["ra3TS"]), "rows": rows}
assert len(rows) >= 20, len(rows)
json.dump(out, open(sys.argv[2], "w"), indent=1)
PY
printf '%s  %s\n' "$(sha256sum "$DST/core/relayauth-3.json" | cut -d' ' -f1)" relayauth-3.json >> "$DST/VERSION"
echo "synced ${#FILES[@]} files ($TAG)"
