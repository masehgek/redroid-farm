#!/usr/bin/env bash
# Provision QEMU + Ubuntu cloud image + cloud-init seed for the nested Redroid VM.
# Run as root on the boxd VM host.
set -euo pipefail

BASE_DIR=${BASE_DIR:-/opt/redroid-vm}
GUEST_DISK_GB=${GUEST_DISK_GB:-80}
GUEST_USER=${GUEST_USER:-ubuntu}
IMAGE_URL=${IMAGE_URL:-https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img}

apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  qemu-system-x86 qemu-utils cloud-image-utils sshpass

mkdir -p "$BASE_DIR/seed" "$BASE_DIR/secrets"
chmod 700 "$BASE_DIR/secrets"

if [ ! -f "$BASE_DIR/ubuntu.qcow2" ]; then
  curl -L --fail --show-error -o "$BASE_DIR/ubuntu.qcow2" "$IMAGE_URL"
  qemu-img resize "$BASE_DIR/ubuntu.qcow2" "${GUEST_DISK_GB}G"
fi

PW_FILE="$BASE_DIR/secrets/guest-password"
if [ ! -f "$PW_FILE" ]; then
  umask 077
  openssl rand -hex 12 > "$PW_FILE"
  echo "Password guest dibuat di $PW_FILE"
fi
GUEST_PASSWORD=$(cat "$PW_FILE")

cat > "$BASE_DIR/seed/user-data" <<EOF
#cloud-config
hostname: redroid
manage_etc_hosts: true
chpasswd:
  list: |
    ${GUEST_USER}:${GUEST_PASSWORD}
  expire: false
ssh_pwauth: true
EOF

cat > "$BASE_DIR/seed/meta-data" <<EOF
instance-id: redroid-vm-001
local-hostname: redroid
EOF

cloud-localds "$BASE_DIR/seed.img" "$BASE_DIR/seed/user-data" "$BASE_DIR/seed/meta-data"

install -m 644 "$(dirname "$0")/../systemd/redroid-vm.service" /etc/systemd/system/redroid-vm.service
systemctl daemon-reload
systemctl enable redroid-vm

echo "Selesai. Jalankan: systemctl start redroid-vm"
echo "SSH guest: ssh -p 2222 ${GUEST_USER}@127.0.0.1  (password: lihat $PW_FILE)"
