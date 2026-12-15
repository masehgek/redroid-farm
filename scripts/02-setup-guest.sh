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
echo 'vm.swappiness=100' | sudo tee /etc/sysctl.d/99-zram.conf >/dev/null
sudo sysctl -q -w vm.swappiness=100

# docker: batasi log + hilangkan proses docker-proxy (DNAT langsung)
printf '{"log-driver":"json-file","log-opts":{"max-size":"10m","max-file":"2"},"userland-proxy":false}\n' | sudo tee /etc/docker/daemon.json >/dev/null
sudo systemctl restart docker || true

# journald dibatasi agar disk tidak membengkak
sudo mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=200M\n' | sudo tee /etc/systemd/journald.conf.d/99-limit.conf >/dev/null
sudo systemctl restart systemd-journald || true

# noatime pada root fs (kurangi write I/O)
if ! grep -q noatime /etc/fstab; then
  sudo sed -i -E '/[[:space:]]\/[[:space:]]+ext4[[:space:]]/ s/(ext4[[:space:]]+)([^[:space:]]+)/\1\2,noatime/' /etc/fstab
  sudo mount -o remount,noatime / || true
fi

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
