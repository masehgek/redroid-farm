#!/usr/bin/env bash
# Deploy Redroid Farm dari nol di VPS kosong (Ubuntu 24.04, root, KVM tersedia).
# Usage: sudo ./scripts/00-bootstrap.sh [jumlah_device=2]
#
# Env opsional:
#   SIGNALING=wss://host/register_agent   # signaling server cloudphone-agent
#   ICE_SERVERS=turn:user:pass@host:3479?transport=udp,stun:host:3479
#   MAX_FPS=60 MAX_SIZE=1280 ROOT=1 GUEST_DISK_GB=40
#   REDROID_IMAGE=ghcr.io/masehgek/redroid-spoof:15.0.0
set -euo pipefail
cd "$(dirname "$0")/.."

N=${1:-2}
SIGNALING=${SIGNALING:-}
ICE_SERVERS=${ICE_SERVERS:-}
MAX_FPS=${MAX_FPS:-60}
MAX_SIZE=${MAX_SIZE:-1280}
ROOT=${ROOT:-1}
GUEST_DISK_GB=${GUEST_DISK_GB:-40}
REDROID_IMAGE=${REDROID_IMAGE:-ghcr.io/masehgek/redroid-spoof:15.0.0}

[ "$(id -u)" = 0 ] || { echo "jalankan sebagai root" >&2; exit 1; }
[ -e /dev/kvm ] || { echo "/dev/kvm tidak ada - butuh nested virtualization" >&2; exit 1; }

echo "== 1/5 host: QEMU + cloud image + unit systemd =="
GUEST_DISK_GB=$GUEST_DISK_GB bash scripts/01-provision-host.sh
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq android-tools-adb >/dev/null
systemctl restart redroid-vm

echo "== 2/5 tunggu guest SSH (port 2222) =="
for _ in $(seq 1 60); do
  timeout 2 bash -c 'echo > /dev/tcp/127.0.0.1/2222' 2>/dev/null && break
  sleep 5
done
timeout 2 bash -c 'echo > /dev/tcp/127.0.0.1/2222' 2>/dev/null || { echo "guest tidak naik" >&2; exit 1; }

echo "== 3/5 setup guest (binder, docker, zram, ...) =="
bash scripts/02-setup-guest.sh

PASS=$(cat /opt/redroid-vm/secrets/guest-password)
SSH=(sshpass -p "$PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -p 2222 ubuntu@127.0.0.1)

# binder devices= baru berlaku setelah modul di-load ulang -> reboot guest sekali
if ! "${SSH[@]}" 'ls /dev/binderfs 2>/dev/null | grep -q hwbinder'; then
  echo "reboot guest agar binder devices aktif..."
  "${SSH[@]}" 'sudo reboot' || true
  sleep 30
  for _ in $(seq 1 60); do
    timeout 2 bash -c 'echo > /dev/tcp/127.0.0.1/2222' 2>/dev/null && break
    sleep 5
  done
fi

echo "== 4/5 image redroid =="
tar -C . -czf - deploy | "${SSH[@]}" 'tar -xzf -'
"${SSH[@]}" "cd deploy && (sudo docker pull $REDROID_IMAGE 2>/dev/null || sudo docker build -t $REDROID_IMAGE .)" | tail -1

echo "== 5/5 agent.env + pilih $N device acak =="
if [ -n "$SIGNALING" ]; then
  ENVF=/tmp/agent.env
  {
    echo "SIGNALING=$SIGNALING"
    [ -n "$ICE_SERVERS" ] && echo "ICE_SERVERS=$ICE_SERVERS"
    echo "MAX_FPS=$MAX_FPS"
    echo "MAX_SIZE=$MAX_SIZE"
    echo "ROOT=$ROOT"
  } > "$ENVF"
  "${SSH[@]}" 'cat > /tmp/agent.env' < "$ENVF"
  "${SSH[@]}" "cd deploy && AGENT_ENV_SRC=/tmp/agent.env ./pick-devices.sh $N"
else
  echo "SIGNALING tidak di-set: device akan start tanpa konek panel."
  "${SSH[@]}" "cd deploy && ./pick-devices.sh $N"
fi

echo
echo "Selesai. Cek: adb connect 127.0.0.1:5566 (dst), agent: adb shell getprop init.svc.cloudphone_agent"
