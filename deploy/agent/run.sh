#!/usr/bin/env bash
# Deploy + start cloudphone-agent on one Redroid device.
# Usage: ./run.sh <serial> [-id ID] [-signaling HOST:PORT] [extra agent flags...]
# Tanpa -id, device id diambil dari Android ID (settings get secure android_id).
set -euo pipefail
SER=${1:?usage: run.sh <serial> [-id ID] [-signaling HOST:PORT]}; shift || true
DIR=$(cd "$(dirname "$0")" && pwd)
ADB=${ADB:-adb}

"$ADB" connect "$SER" >/dev/null 2>&1 || true
if [[ " $* " != *" -id "* ]]; then
  ANDROID_ID=$("$ADB" -s "$SER" shell settings get secure android_id | tr -d '\r')
  set -- "$@" -id "$ANDROID_ID"
fi
"$ADB" -s "$SER" push "$DIR/cloudphone-agent-amd64" /data/local/tmp/cloudphone-agent >/dev/null
"$ADB" -s "$SER" push "$DIR/libsys_core.so" /data/local/tmp/libsys_core.so >/dev/null
"$ADB" -s "$SER" shell 'pkill -f cloudphone-agent 2>/dev/null; chmod 755 /data/local/tmp/cloudphone-agent' || true
timeout 15 "$ADB" -s "$SER" shell "cd /data/local/tmp && LD_LIBRARY_PATH=/data/local/tmp setsid nohup ./cloudphone-agent $* > /data/local/tmp/agent.log 2>&1 < /dev/null &" || true
sleep 2
# shellcheck disable=SC2016  # $(...) sengaja dieksekusi di shell device
timeout 15 "$ADB" -s "$SER" shell 'pgrep -f cloudphone-agent >/dev/null && echo AGENT_RUNNING pid=$(pgrep -f cloudphone-agent | head -1) || echo AGENT_NOT_RUNNING; tail -5 /data/local/tmp/agent.log'
