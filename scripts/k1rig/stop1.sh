#!/usr/bin/env bash
# Stops one rig hub (h1 or h2) by its recorded PID only.
RUN=$1; n=$2
f="$RUN/$n.pid"; [ -f "$f" ] || exit 0
pid=$(cat "$f")
if [[ "$pid" =~ ^[0-9]+$ ]] && ps -p "$pid" -o command= 2>/dev/null | grep -q anet-hub; then
  kill -TERM "$pid"
  for _ in $(seq 1 50); do ps -p "$pid" > /dev/null 2>&1 || break; sleep 0.1; done
fi
rm -f "$f"
