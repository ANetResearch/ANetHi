#!/bin/bash
# deploy.sh - installs the HiIntent capability node on one Linux host (run as root).
#
#   deploy.sh HOSTLABEL PYTHON DEVICE SRC
#
# HOSTLABEL  bmax | cmax | dmax | gmax (display name "ANet Intent · <label>")
# PYTHON     a python with torch, tokenizers and numpy (used read-only)
# DEVICE     cpu | cuda:N
# SRC        directory holding bundle/ (from make_bundle.py) and anet-linux-amd64 (0.3.9, checksum verified)
#
# Layout: account anet-intent; /opt/anet-intent/{bin/anet,bundle/}; state /var/lib/anet-intent (identity, token);
# units anet-intent-svc.service (the model, Unix socket only, no network) and anet-intent.service (the anet daemon).
# Idempotent: a second run updates the files and restarts; the identity is kept.
set -euo pipefail
LABEL=$1 PY=$2 DEVICE=$3 SRC=$4
HUB=https://hub.agentnetwork.org.cn
U=anet-intent ST=/var/lib/anet-intent OPT=/opt/anet-intent

id -u $U >/dev/null 2>&1 || useradd --system --home-dir $ST --shell /usr/sbin/nologin $U
case $DEVICE in cuda*) getent group video >/dev/null && usermod -aG video $U || true ;; esac
install -d -m 0700 -o $U -g $U $ST
install -d -m 0755 $OPT $OPT/bin $OPT/bundle
install -m 0755 $SRC/anet-linux-amd64 $OPT/bin/anet
[ -f $SRC/anet.release.json ] && install -m 0644 $SRC/anet.release.json $SRC/anet.release.json.sig $OPT/bin/
find $SRC/bundle -maxdepth 1 -type f -exec cp {} $OPT/bundle/ \; && chmod 0644 $OPT/bundle/*
(cd $OPT/bundle && sha256sum -c --quiet MANIFEST)
[ -s $ST/svc.token ] || head -c 32 /dev/urandom | base64 | tr -d '\n' | install -m 0600 -o $U -g $U /dev/stdin $ST/svc.token

GPU_LINES="PrivateDevices=yes" MEM=3G
case $DEVICE in cuda*) GPU_LINES="PrivateDevices=no
DeviceAllow=char-nvidia rw
DeviceAllow=char-nvidia-uvm rw
DeviceAllow=char-nvidia-caps rw
Environment=CUDA_VISIBLE_DEVICES=${DEVICE#cuda:}" ; DEVICE=cuda:0 MEM=6G ;; esac

cat > /etc/systemd/system/anet-intent-svc.service <<EOF
[Unit]
Description=HiIntent v2 backend for the anet capability intent.classify (Unix socket only)
After=local-fs.target

[Service]
Type=simple
User=$U
Group=$U
RuntimeDirectory=anet-intent-svc
RuntimeDirectoryMode=0700
Environment=HI_INTENT_DEVICE=$DEVICE
Environment=HI_INTENT_THREADS=4
Environment=OMP_NUM_THREADS=4
Environment=HOME=$ST
ExecStart=$PY -I $OPT/bundle/intent_svc.py /run/anet-intent-svc/backend.sock $ST/svc.token $OPT/bundle
Restart=on-failure
RestartSec=5s
$GPU_LINES
NoNewPrivileges=yes
CapabilityBoundingSet=
AmbientCapabilities=
ProtectSystem=strict
ReadOnlyPaths=$ST/svc.token
ProtectHome=read-only
PrivateTmp=yes
PrivateNetwork=yes
RestrictAddressFamilies=AF_UNIX
IPAddressDeny=any
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
ProtectHostname=yes
RestrictNamespaces=yes
RestrictRealtime=yes
RestrictSUIDSGID=yes
LockPersonality=yes
SystemCallArchitectures=native
UMask=0077
MemoryMax=$MEM
CPUQuota=400%
TasksMax=128
Nice=5

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/anet-intent.service <<EOF
[Unit]
Description=anet daemon ANet Intent ($LABEL, $HUB): free capability intent.classify
Documentation=https://github.com/ANetResearch/ANet
Wants=network-online.target
Requires=anet-intent-svc.service
After=network-online.target anet-intent-svc.service

[Service]
Type=simple
User=$U
Group=$U
Environment=HOME=$ST
Environment=ANET_DATA_DIR=$ST/.anet
Environment=NO_PROXY=127.0.0.1,localhost
ExecStart=$OPT/bin/anet daemon
Restart=on-failure
RestartSec=5s
NoNewPrivileges=yes
CapabilityBoundingSet=
AmbientCapabilities=
ProtectSystem=strict
ReadWritePaths=$ST
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
ProtectHostname=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
RestrictNamespaces=yes
RestrictRealtime=yes
RestrictSUIDSGID=yes
LockPersonality=yes
MemoryDenyWriteExecute=yes
SystemCallArchitectures=native
SystemCallFilter=@system-service
SystemCallFilter=~@privileged
SystemCallErrorNumber=EPERM
UMask=0077
MemoryMax=1G
CPUQuota=200%
TasksMax=256

[Install]
WantedBy=multi-user.target
EOF

A() { runuser -u $U -- env HOME=$ST ANET_DATA_DIR=$ST/.anet $OPT/bin/anet "$@"; }
systemctl stop anet-intent.service 2>/dev/null || true
[ -f $ST/.anet/config.json ] || A init >/dev/null

# Our keys merged into config.json (the other keys are anet's own and are kept).
runuser -u $U -- python3 - "$ST/.anet/config.json" "$LABEL" <<'PY'
import json, sys
p, label = sys.argv[1], sys.argv[2]
c = json.load(open(p))
c["name"] = f"ANet Intent · {label}"
c["caps"] = ["intent.classify"]
c["summary"] = ("Free intent recognition for one short request (Chinese or English): note, remind, recall, chat, task, "
                "reply or app, with probabilities. The on-device model of ANet Hi (Gemma-3-270M, 10 layers). "
                "Rate-limited; the text is not stored.")
c.setdefault("inbound", {})["policy"] = "closed"
c["inbound"]["public_capabilities"] = [{
    "id": "intent.classify", "per_caller_per_min": 100, "per_caller_per_day": 20000, "global_per_min": 600,
    "max_inflight": 8, "per_caller_inflight": 4, "max_args_bytes": 2048, "discard": True}]
c.setdefault("modules", {})["service"] = {
    "token_file": "/var/lib/anet-intent/svc.token",
    "capabilities": [{
        "id": "intent.classify", "name": "Intent recognition",
        "url": "unix:///run/anet-intent-svc/backend.sock:/classify", "timeout_ms": 10000,
        "description": ("Classify what one short request wants: note (keep it), remind, recall (from memory), chat, "
                        "task (start an agent task; 'where' says phone or computer), reply (answer an approval or a "
                        "question on screen; set stage), app (a command for the app). Args: text (required, at most "
                        "1000 characters); optional via typed|voice|share|shortcut, stage none|answer|chat|note|approval|"
                        "agent_ask|task_running|task_done, agents none|phone|computer|both. Free, rate-limited, not stored."),
        "tags": ["intent", "classification", "nlu", "zh", "en"],
        "examples": ['{"text": "明早八点提醒我交报告"}', '{"text": "summarise this repo on my computer", "agents": "both"}'],
        "input_modes": ["application/json"], "output_modes": ["application/json"],
        "input_schema": {"type": "object", "required": ["text"], "additionalProperties": False, "properties": {
            "text": {"type": "string", "maxLength": 1000},
            "via": {"enum": ["typed", "voice", "share", "shortcut"]},
            "stage": {"enum": ["none", "answer", "chat", "note", "approval", "agent_ask", "task_running", "task_done"]},
            "agents": {"enum": ["none", "phone", "computer", "both"]}}},
    }]}
json.dump(c, open(p, "w"), indent=2, ensure_ascii=False)
PY

systemctl daemon-reload
systemctl enable --now anet-intent-svc.service
systemctl restart anet-intent-svc.service
for i in $(seq 1 60); do [ -S /run/anet-intent-svc/backend.sock ] && break; sleep 1; done
systemctl enable --now anet-intent.service
systemctl restart anet-intent.service
sleep 4
grep -q '"hub_url": "https' $ST/.anet/config.json || A hub-register $HUB --name "ANet Intent · $LABEL" --caps intent.classify </dev/null
A status 2>&1 | head -12
