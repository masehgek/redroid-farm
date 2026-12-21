# AGENTS.md

Redroid Farm: container Android (redroid 15) di dalam guest VM Ubuntu yang
bersarang di boxd VM, dengan `cloudphone-agent` yang auto-start dan terhubung ke
panel (signaling `wss://<host>/register_agent`).

Arsitektur:

```
boxd VM (host, kernel tanpa binder)
└── QEMU/KVM guest Ubuntu 24.04        <- systemd: redroid-vm
    ├── binderfs, Docker, zram
    └── redroidN (Android 15 + GApps)  <- docker compose, 1 model per service
        └── cloudphone_agent (init service) + app VPN
```

Port: adb device ke-i = host `5565+i` (5566..5571) -> guest `5554+i` -> container
`5555`; SSH guest `127.0.0.1:2222`. Semua hostfwd hanya di localhost.

## Prasyarat VPS

- Ubuntu 24.04, akses root
- `/dev/kvm` ada dan nested virtualization aktif (`cat /sys/module/kvm_amd/parameters/nested` = 1)
- RAM >= 8 GB, disk kosong >= 60 GB
- Akses GitHub ke repo ini (public: clone langsung; push butuh `gh auth login`)

## Deploy dari nol (satu perintah)

```bash
git clone https://github.com/masehgek/redroid-farm && cd redroid-farm
sudo SIGNALING=wss://<host>/register_agent \
     ICE_SERVERS="turn:<user>:<pass>@<host>:3479?transport=udp,stun:<host>:3479" \
     ./scripts/00-bootstrap.sh 2
```

Tanpa SIGNALING/ICE, device tetap boot tetapi agent tidak terhubung panel.

Langkah bootstrap: `01-provision-host.sh` (QEMU+image+unit) -> start guest ->
`02-setup-guest.sh` (binder devices, binderfs, docker+compose, zram, log limits,
noatime) -> kirim `deploy/` -> pull/build image -> `pick-devices.sh N`.

## Yang sudah otomatis di image

- `cloudphone_agent` sebagai init service (`zz-agent.rc`), direspawn bila mati;
  config dari `/data/cloudfiles/agent.env` (`SIGNALING`, `ICE_SERVERS`,
  `MAX_FPS`, `MAX_SIZE`, `ROOT`, `ID`) atau prop `androidboot.agent_*`.
- `ROOT=1` -> scrcpy-server jalan sebagai shell (UID 2000): perlu untuk
  **copy teks dari device ke PC**. Tanpa itu clipboard device->PC tidak terbaca.
- `device_id` agent = Android ID (`settings get secure android_id`).
- Guard VPN (`zz-vpn-guard.sh`): saat app VPN menyala, `ip rule` menjaga trafik
  adbd (uid root/shell) tetap di eth0 - adb tidak putus.
- Node `/dev/net/tun` dan `/dev/tun` (VpnJni Android membuka `/dev/tun`).
- `/etc/resolv.conf` diisi bila kosong (Go resolver).
- Hook panel (`zz-recovery.sh`, `post-fs-data`) untuk tombol web:
  - **One-Click New Device** (`--wipe_data --new`): wipe seluruh `/data`,
    Android ID baru, agent otomatis menyambung lagi.
  - **Reset Perangkat** (`--wipe_data`): wipe, Android ID dipulihkan
    (`last_identity`).
  - Yang dipertahankan saat wipe HANYA `/data/.cache_recovery` dan
    `/data/cloudfiles` (konfigurasi agent, setara alamat server tertanam di
    agent versi web).

## Operasional

- Cek cepat semua (unit, guest, container, adb, agent, VPN, panel):
  `sudo ./scripts/99-status.sh`.
- Setelah VPS/guest reboot: `adb connect 127.0.0.1:5566` (dst) harus dijalankan
  manual lagi; agent & container pulih sendiri (tunggu 2-3 menit).
- Agent status: `adb shell getprop init.svc.cloudphone_agent`, log
  `/data/local/tmp/agent.log`. Restart: `adb shell 'stop cloudphone_agent; start cloudphone_agent'`.
- Kalau app VPN aktif dan adb tetap tidak bisa dipakai, akses lewat SSH guest ->
  `docker exec <container> ...` (mis. `am force-stop <paket-vpn>`).
- Pilih ulang device acak: di guest `cd deploy && ./pick-devices.sh 2`.
- **Recreate container** (`docker compose up -d --force-recreate`, deploy image
  baru): volume data DIPERTAHANKAN -> Android ID sama.
- **Reset device** (One-Click/Reset di panel atau `docker compose down -v`):
  Android ID berubah (atau dipulihkan untuk Reset).
- Tuning guest: `GUEST_MEM`/`GUEST_SMP` via drop-in
  `/etc/systemd/system/redroid-vm.service.d/override.conf`.
- Image: `ghcr.io/masehgek/redroid-spoof:15.0.0` (repo public, package GHCR
  private; tanpa login ghcr.io, bootstrap fallback `docker build` dari
  `deploy/Dockerfile`).

## Repo map

| Path | Isi |
|---|---|
| `scripts/00-bootstrap.sh` | deploy satu perintah dari VPS kosong |
| `scripts/01-provision-host.sh` | QEMU, cloud image, unit redroid-vm |
| `scripts/02-setup-guest.sh` | binder, docker, zram, tuning guest |
| `scripts/99-status.sh` | cek status: unit, guest, adb, agent, VPN, panel |
| `.github/workflows/` | CI lint (`ci.yml`) + build/push image saat tag `v*` (`release.yml`) |
| `deploy/Dockerfile` | image redroid + agent + rootfs patch (base image dipin by digest) |
| `deploy/compose.yaml` | 6 identitas device (model, IMEI, MAC, dll) |
| `deploy/pick-devices.sh` | pilih device acak + seed agent.env |
| `deploy/agent/` | binary agent + runner manual |
| `deploy/rootfs/` | file yang di-COPY ke image (init rc, script) |
| `systemd/redroid-vm.service` | unit QEMU |
| `docs/TROUBLESHOOTING.md` | masalah nyata yang pernah muncul + solusi |

## Catatan penting

- Kernel boxd host tidak punya binder/ashmem - jangan coba jalankan redroid
  langsung di host.
- Kapasitas realistis: host 8 GB -> 1 device per ~2-2,5 GB RAM guest; di boxd
  8 GB pakai `GUEST_MEM=5120 GUEST_SMP=2` untuk 2 device (3 tidak muat).
- Upgrade image aman: volume `/data` dipertahankan saat `up -d --force-recreate`
  (Android ID & aplikasi tetap); cek sesudahnya dengan `sudo ./scripts/99-status.sh`.
- App VPN dengan lib ARM64 saja akan crash SIGILL di redroid -> install ulang
  APK dengan `--abi x86_64` per device (fallback sesi `pm install-create`).
- Baca `docs/TROUBLESHOOTING.md` dulu sebelum debug masalah baru.
