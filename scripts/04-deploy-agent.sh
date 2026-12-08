#!/usr/bin/env bash
# Deploy agent-deploy package to every Redroid device.
# Usage: ./04-deploy-agent.sh <agent-deploy-dir> [count] [signaling-url]
#
# Tiap device WAJIB punya -id unik. Tanpa itu semua agent memakai device_id
# yang sama dan dashboard hanya menampilkan satu device.
set -euo pipefail

DEPLOY_DIR=${1:?usage: $0 <agent-deploy-dir> [count] [signaling-url]}
COUNT=${2:-6}
SIGNALING=${3:-}
HOST_BASE_PORT=${HOST_BASE_PORT:-5566}   # ADB device-1 di host

[ -x "$DEPLOY_DIR/run.sh" ] || { echo "run.sh tidak ada di $DEPLOY_DIR" >&2; exit 1; }

cd "$DEPLOY_DIR"
for i in $(seq 1 "$COUNT"); do
  SERIAL="127.0.0.1:$((HOST_BASE_PORT + i - 1))"
  adb connect "$SERIAL" >/dev/null 2>&1 || true
  echo "##### $SERIAL -> redroid-$i #####"
  if [ -n "$SIGNALING" ]; then
    ./run.sh "$SERIAL" -id "redroid-$i" -signaling "$SIGNALING"
  else
    ./run.sh "$SERIAL" -id "redroid-$i"
  fi
done
