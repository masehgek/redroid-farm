#!/usr/bin/env bash
# Setup the nested Ubuntu guest: binder kernel modules, binderfs, Docker.
# Run as root on the boxd host; it connects to the guest over SSH.
set -euo pipefail

BASE_DIR=${BASE_DIR:-/opt/redroid-vm}
GUEST_USER=${GUEST_USER:-ubuntu}
SSH_PORT=${SSH_PORT:-2222}
SSH_PASS=$(cat "$BASE_DIR/secrets/guest-password")

SSH=(sshpass -p "$SSH_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -p "$SSH_PORT" "${GUEST_USER}@127.0.0.1")

"${SSH[@]}" 'bash -s' <<'EOF'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y -qq linux-modules-extra-$(uname -r) docker.io docker-compose-v2 android-tools-adb

# zram swap (proteksi OOM tanpa mengorbankan fitur)
sudo apt-get install -y -qq systemd-zram-generator
printf '[zram0]\nzram-size = min(ram / 4, 2048)\ncompression-algorithm = zstd\n' | sudo tee /etc/systemd/zram-generator.conf >/dev/null
sudo systemctl daemon-reload
sudo systemctl start systemd-zram-setup@zram0.service || true

# binder module: devices= wajib, tanpa itu binderfs hanya berisi binder-control
echo binder_linux | sudo tee /etc/modules-load.d/redroid-binder.conf >/dev/null
echo 'options binder_linux devices=binder,hwbinder,vndbinder' | sudo tee /etc/modprobe.d/redroid-binder.conf >/dev/null
if ! sudo modprobe binder_linux devices=binder,hwbinder,vndbinder 2>/dev/null; then
  echo "binder_linux sudah loaded tanpa parameter -> reboot guest sekali" >&2
fi

# binderfs mount (kernel >= 5.x exposes binder through binderfs)
echo 'd /dev/binderfs 0755 root root -' | sudo tee /etc/tmpfiles.d/redroid-binderfs.conf >/dev/null
sudo mkdir -p /dev/binderfs
sudo systemd-tmpfiles --create /etc/tmpfiles.d/redroid-binderfs.conf

sudo tee /etc/systemd/system/redroid-binderfs.service >/dev/null <<'UNIT'
[Unit]
Description=Mount binderfs for redroid
After=systemd-modules-load.service
Before=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/mount -t binder binder /dev/binderfs

[Install]
WantedBy=multi-user.target
UNIT
sudo systemctl daemon-reload
sudo systemctl enable --now redroid-binderfs.service

sudo usermod -aG docker "$USER" || true
echo "Guest siap: $(ls /dev/binderfs 2>/dev/null | tr '\n' ' ')"
EOF
