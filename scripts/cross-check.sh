#!/usr/bin/env bash
# L2 cross-check (spec 8.2 A2): the Swift wire layer against the Go reference, both ways, against the locally built anetvec only.
#   emit   (Mac, swift test CrossTests)   Swift identity seals to a Go-held key; Swift signs a delegation and a completion
#   verify (Linux, anetvec)               Go opens the Swift envelope, verifies both signed bodies; Go seals to the Swift key and signs bodies of its own
#   check  (Mac, swift test CrossTests)   Swift opens the Go envelope and verifies the Go-signed bodies
# Exit status is 0 only if every step passes. No ANet service is contacted.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GO="${GO:-/home/ink/.local/go/bin/go}"
ANETCORE_DIR="${ANETCORE_DIR:-/data/projs/anet-ref/ANetCore}"
HOST="${ANETHI_MAC:-mac}"
REMOTE_DIR="${ANETHI_REMOTE_DIR:-work/anethi}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/anet-cross.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
NOW="${ANET_CROSS_NOW:-$(date +%s%3N)}"

echo "== build anetvec"
cd "$ROOT/tools/anetvec"
export GOPROXY=off GOWORK="$ROOT/tools/anetvec/go.work"
printf 'go 1.26.6\n\nuse .\n\nreplace github.com/ANetResearch/ANetCore => %s\n' "$ANETCORE_DIR" > go.work
"$GO" build -o "$WORK/anetvec" .
V="$WORK/anetvec"

echo "== sync to the Mac"
"$ROOT/scripts/mac.sh" sync >/dev/null
swift_phase() {
  ssh "$HOST" "cd ~/$REMOTE_DIR/Packages/ANetKit && mkdir -p ../../build/cross && ANET_CROSS_PHASE=$1 ANET_CROSS_DIR=\$HOME/$REMOTE_DIR/build/cross ANET_CROSS_NOW=$NOW swift test --filter CrossTests 2>&1" | sed 's/\x1b\[[0-9;]*m//g' | tee "$WORK/swift-$1.log" | grep -E 'error|✘|✔ Test crossCheck|Test run with' || true
  grep -q '✔ Test crossCheck() passed' "$WORK/swift-$1.log" || { echo "FAIL: Swift phase $1"; tail -30 "$WORK/swift-$1.log"; exit 1; }
}

echo "== Swift emit"
ssh "$HOST" "rm -rf ~/$REMOTE_DIR/build/cross; mkdir -p ~/$REMOTE_DIR/build/cross"
swift_phase emit
scp -q "$HOST:$REMOTE_DIR/build/cross/swift.json" "$WORK/swift.json"

echo "== Go verifies what Swift produced"
py() { python3 -c "import json,sys; d=json.load(open('$WORK/swift.json')); print($1)"; }
"$V" openenv -sk "$(py "d['env']['sk']")" -aid "$(py "d['env']['aid']")" -env "$(py "d['env']['envelope']")" -nb "$(py "d['env']['nb']")" -na "$(py "d['env']['na']")" \
  -now "$NOW" -hubkel "$(py "d['hub_kel']")" > "$WORK/go-open.json" || { echo "FAIL: Go cannot open the Swift envelope"; cat "$WORK/go-open.json"; exit 1; }
python3 - "$WORK/go-open.json" "$WORK/swift.json" <<'PY'
import json,sys
o=json.load(open(sys.argv[1])); s=json.load(open(sys.argv[2]))
assert o["ok"] and o["from"]==s["aid"] and o["ix"]=="ix-swift-1" and o["body"]==s["env"]["body"] and o["layers"]==1, o
print("Go opened the Swift envelope: from", o["from"][:16], "ix", o["ix"])
PY
"$V" verifydelegate -kel "$(py "d['kel']")" -wire "$(py "d['delegate']['wire']")" -now "$NOW" | tee "$WORK/go-del.json" | grep -E '"(ok|goal)"'
"$V" verifyresult -kel "$(py "d['kel']")" -wire "$(py "d['result']['wire']")" -ix "$(py "d['result']['ix']")" -taskdoc "$(py "d['result']['taskdoc']")" \
  -provider "$(py "d['aid']")" -day "$(py "d['result']['day']")" -now "$NOW" | tee "$WORK/go-res.json" | grep -E '"ok"'

echo "== Go produces for Swift"
"$V" sealto -pub "$(py "d['enc_pub']")" -aid "$(py "d['aid']")" -now "$NOW" > "$WORK/sealto.json"
"$V" signbodies -now "$NOW" > "$WORK/signbodies.json"
python3 - "$WORK" <<'PY'
import json,sys
w=sys.argv[1]
json.dump({"sealto":json.load(open(w+"/sealto.json")),"signbodies":json.load(open(w+"/signbodies.json"))},open(w+"/go.json","w"))
PY
scp -q "$WORK/go.json" "$HOST:$REMOTE_DIR/build/cross/go.json"

echo "== Swift check"
swift_phase check
echo "CROSS-CHECK PASS (Swift seals -> Go opens, Go seals -> Swift opens, Swift signs -> Go verifies, Go signs -> Swift verifies)"
