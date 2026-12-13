#!/usr/bin/env bash
# Stops the rig hubs by their recorded PIDs only.
RUN=$1
for n in h1 h2; do
  f="$RUN/$n.pid"; [ -f "$f" ] || continue
  pid=$(cat "$f")
  if [[ "$pid" =~ ^[0-9]+$ ]] && ps -p "$pid" -o command= 2>/dev/null | grep -q anet-hub; then kill -TERM "$pid"; fi
  rm -f "$f"
done
