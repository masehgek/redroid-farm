#!/usr/bin/env bash
# Create N Redroid containers inside the nested guest.
# Usage: ./03-create-devices.sh [count]
set -euo pipefail

COUNT=${1:-6}
IMAGE=${IMAGE:-erstt/redroid:15.0.0_ndk_litegapps_AVD}
BASE_DIR=${BASE_DIR:-/opt/redroid-vm}
GUEST_USER=${GUEST_USER:-ubuntu}
SSH_PORT=${SSH_PORT:-2222}
SSH_PASS=$(cat "$BASE_DIR/secrets/guest-password")

SSH=(sshpass -p "$SSH_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -p "$SSH_PORT" "${GUEST_USER}@127.0.0.1")

# Catatan: QEMU hostfwd di systemd/redroid-vm.service harus mencakup
# guest port 5555..5554+COUNT. Untuk 6 device: host 5566-5571.
"${SSH[@]}" "sudo bash -s -- $COUNT $IMAGE" <<'EOF'
set -euo pipefail
COUNT=$1
IMAGE=$2

for i in $(seq 1 "$COUNT"); do
  if [ "$i" -eq 1 ]; then NAME=redroid; else NAME="redroid$i"; fi
  GUEST_PORT=$((5554 + i))
  DATA="/root/redroid-data-$i"
  sudo mkdir -p "$DATA"
  sudo docker rm -f "$NAME" >/dev/null 2>&1 || true
  sudo docker run -itd --privileged --name "$NAME" --restart unless-stopped \
    -v "$DATA":/data -p "${GUEST_PORT}:5555" "$IMAGE" \
    androidboot.use_memfd=1 \
    ro.product.cpu.abilist=x86_64,arm64-v8a,x86,armeabi-v7a,armeabi \
    ro.product.cpu.abilist64=x86_64,arm64-v8a \
    ro.product.cpu.abilist32=x86,armeabi-v7a,armeabi \
    ro.dalvik.vm.isa.arm=x86 ro.dalvik.vm.isa.arm64=x86_64 \
    ro.enable.native.bridge.exec=1 ro.enable.native.bridge.exec64=1 \
    ro.dalvik.vm.native.bridge=libndk_translation.so \
    ro.ndk_translation.version=0.2.3 >/dev/null
  echo "$NAME -> guest ADB $GUEST_PORT"
done

sudo docker ps --format '{{.Names}} {{.Status}} {{.Ports}}'
EOF
