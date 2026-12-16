# AGENTS.md

Redroid Farm: container Android (redroid) di dalam guest VM Ubuntu bersarang di
boxd VM, dengan cloudphone-agent yang auto-start dan terhubung ke panel.

## Prasyarat VPS

- Ubuntu 24.04, akses root
- `/dev/kvm` ada dan nested virtualization aktif (`cat /sys/module/kvm_amd/parameters/nested` = 1 atau intel equivalent)
- RAM >= 8 GB, disk kosong >= 60 GB
- Akses GitHub ke repo ini (private: pakai `gh auth login` atau token/SSH key)

## Deploy dari nol (satu perintah)

```bash
git clone https://github.com/masehgek/redroid-farm && cd redroid-farm
sudo SIGNALING=wss://<host>/register_agent \
     ICE_SERVERS="turn:<user>:<pass>@<host>:3479?transport=udp,stun:<host>:3479" \
     ./scripts/00-bootstrap.sh 2
```

Tanpa env SIGNALING/ICE, device tetap boot tetapi agent tidak terhubung panel.

## Langkah yang dijalankan bootstrap

1. `scripts/01-provision-host.sh` - QEMU + image cloud Ubuntu + unit `redroid-vm` (kernel boxd tidak punya binder, jadi VM bersarang).
2. Start guest, tunggu SSH `127.0.0.1:2222`.
3. `scripts/02-setup-guest.sh` - binder `devices=binder,hwbinder,vndbinder`, binderfs, docker + compose, zram, batas log, dll. (reboot guest sekali bila binder baru di-load).
4. Kirim `deploy/` ke guest, tarik/build image `ghcr.io/masehgek/redroid-spoof:15.0.0`.
5. `deploy/pick-devices.sh N` - pilih N model acak dari `deploy/compose.yaml`, seed `agent.env`, start.

## Operasional

- ADB host: `adb connect 127.0.0.1:5566` (device 1) ... `5571` (device 6) - hanya listen di localhost.
- Agent status: `adb shell getprop init.svc.cloudphone_agent`, log `/data/local/tmp/agent.log`.
- Konfigurasi agent per device: `/data/cloudfiles/agent.env` (SIGNALING, ICE_SERVERS, MAX_FPS, MAX_SIZE, ROOT=1, ID).
- Pilih ulang device acak: di guest `cd deploy && ./pick-devices.sh 2`.
- Reset device (ID baru / ID tetap): tombol panel "One-Click New Device" / "Reset Perangkat" (hook `zz-recovery.sh`), atau manual hapus volume lalu start.
- Tuning resource guest: `GUEST_MEM`/`GUEST_SMP` lewat drop-in `/etc/systemd/system/redroid-vm.service.d/override.conf`.

## Catatan penting

- Kernel boxd host tidak punya binder/ashmem - jangan coba jalankan redroid langsung di host.
- VPN di dalam Android: app VPN crash SIGILL bila memilih lib ARM64 -> install ulang APK dengan `--abi x86_64` (lihat docs/TROUBLESHOOTING.md).
- Masalah yang sudah pernah muncul (binderfs kosong, DNS container, /dev/tun, adb putus saat VPN, dll) ada di docs/TROUBLESHOOTING.md - baca itu dulu sebelum debug.
