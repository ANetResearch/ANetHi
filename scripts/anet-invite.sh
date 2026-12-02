#!/usr/bin/env bash
# anet-invite.sh <aid> <hub-url> [hub-aid] [name]
# Prints the anethi://pair invite (spec 3.2) for a Go node: `anet status` gives its AID and hub. Make the QR with any QR tool.
# The checksum follows PairLink.chk: first 5 bytes of SHA-256("anethi-pair/v1" 00 canonical query without chk), base32 lower.
set -euo pipefail
[ $# -ge 2 ] || { echo "usage: $0 <aid> <hub-url> [hub-aid] [name]" >&2; exit 2; }
python3 -I - "$@" <<'PY'
import sys, hashlib, base64, re
from urllib.parse import quote
aid, hub = sys.argv[1], sys.argv[2]
hubaid = sys.argv[3] if len(sys.argv) > 3 else ""
name = sys.argv[4] if len(sys.argv) > 4 else ""
aid_re = re.compile(r"^b[a-z2-7]{58}$")
if not aid_re.match(aid): sys.exit("anet-invite: not an AID")
if hubaid and not aid_re.match(hubaid): sys.exit("anet-invite: hub-aid is not an AID")
if not re.match(r"^https?://[^/?#@]+$", hub.rstrip("/")): sys.exit("anet-invite: hub-url must be scheme://host[:port]")
hub = hub.rstrip("/")
pairs = [("v", "1"), ("aid", aid), ("hub", hub)]
if hubaid: pairs.append(("hubaid", hubaid))
if name: pairs.append(("n", name[:64]))
enc = lambda s: quote(s, safe="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
canon = "&".join(enc(k) + "=" + enc(v) for k, v in sorted(pairs))
chk = base64.b32encode(hashlib.sha256(b"anethi-pair/v1\0" + canon.encode()).digest()[:5]).decode().lower().rstrip("=")
print("anethi://pair?" + "&".join(enc(k) + "=" + enc(v) for k, v in pairs + [("chk", chk)]))
PY
