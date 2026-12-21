# Redroid Farm on boxd

[![CI](https://github.com/masehgek/redroid-farm/actions/workflows/ci.yml/badge.svg)](https://github.com/masehgek/redroid-farm/actions/workflows/ci.yml)

Menjalankan banyak instance **Redroid** (Android 15, GApps, ARM64 translation) di
atas boxd VM yang kernel-nya tidak punya driver `binder`.

## Kenapa pakai VM bersarang?

Kernel boxd VM (6.18) di-compile tanpa dukungan module (`/proc/modules` tidak
ada) dan tanpa driver `binder`/`binderfs`. Redroid butuh `binderfs`, jadi kita
jalankan VM Ubuntu 24.04 bersarang lewat QEMU/KVM (kernel 6.8 punya
`binder_linux` di `linux-modules-extra`), lalu Redroid berjalan sebagai
container Docker di dalam guest.

Nested virtualization sudah tersedia di boxd VM ini (`/dev/kvm`, `nested=1`,
AMD EPYC).

## Arsitektur

```
boxd VM (host, Ubuntu 24.04, kernel 6.18)
└── QEMU/KVM guest (Ubuntu 24.04, kernel 6.8)   ← systemd: redroid-vm
    ├── binderfs di /dev/binderfs
    ├── Docker
    └── redroid1..N (Android 15 + GApps + libndk_translation)
        └── cloudphone-agent (opsional)
```

## Port

| Tujuan | Rumus |
|---|---|
| ADB device ke-i (guest) | `5554 + i` (i = 1..N) |
| ADB device ke-i (host) | `5565 + i` → diteruskan QEMU |
| SSH guest | host `2222` → guest `22` |

Contoh untuk 6 device: guest `5555–5560` → host `5566–5571`.

> Publik exposure dibatasi boxd: maksimal **3 port raw** per VM
> (`boxd machine expose <port>`).

## Isi repo

| Path | Fungsi |
|---|---|
| `scripts/00-bootstrap.sh` | deploy satu perintah dari VPS kosong |
| `scripts/99-status.sh` | cek status cepat (unit, guest, container, adb, agent, VPN, panel) |
| `scripts/01-provision-host.sh` | install QEMU, unduh image Ubuntu cloud, buat cloud-init seed |
| `scripts/02-setup-guest.sh` | di guest: `linux-modules-extra`, binderfs, Docker |
| `scripts/04-deploy-agent.sh` | deploy `cloudphone-agent` ke semua device dengan ID unik |
| `deploy/agent/run.sh` | runner per-device: push agent + start di background (dipakai `04-deploy-agent.sh`) |
| `deploy/pick-devices.sh` | pilih N device **acak** dari compose, seed `agent.env`, lalu start |
| `deploy/rootfs/vendor/cloudphone/` | binary agent yang di-bake ke image |
| `deploy/rootfs/vendor/etc/init/zz-agent.rc` | auto-start agent saat boot |
| `deploy/rootfs/vendor/etc/zz-agent.sh` | launcher agent (baca `/data/cloudfiles/agent.env` atau prop `androidboot.agent_*`) |
| `deploy/Dockerfile` | build image `redroid-spoof` (BT HAL di-patch, baca `ro.boot.btmac`) |
| `deploy/bt_hal.patched` | binary BT HAL hasil patch |
| `deploy/compose.yaml` | 6 device, identitas lengkap via cmdline (tanpa `.sh`) |
| `deploy/legacy/*` | script lama (buat device + spoof runtime), tidak dipakai lagi |
| `systemd/redroid-vm.service` | unit QEMU agar guest auto-start |
| `docs/TROUBLESHOOTING.md` | masalah yang pernah muncul dan solusinya |

## Identitas per-device (baked, tanpa `.sh`)

Identitas **tidak lagi** di-apply lewat script pasca-boot. Semuanya dibawa lewat
cmdline container di `deploy/compose.yaml`:

- `ro.product.*` + `ro.product.<partisi>.model` → `device_name` di Android ikut
  nama model (seed Settings saat boot pertama).
- `androidboot.redroid_mac` → MAC WiFi.
- `androidboot.btmac` → MAC Bluetooth (unik per device).
- `ro.build.*` (`id`, `version.incremental`, `display.id`, `description`,
  `flavor`, `product`) + semua `*.build.fingerprint` per partisi → build image
  **tanpa `x86`** dan cocok dengan device masing-masing.

`deploy/rootfs/**/build.prop` di-generate dari base image: token `redroid_x86_64`
dan `redroid15_x86_64` diganti `redroid`/`redroid15`, `userdebug` → `user`.

**ABI di-spoof ke ARM** lewat cmdline (6 device):
- `ro.product.cpu.abi=arm64-v8a` (tidak lagi `x86_64`).
- `abilist` diurutkan ARM dulu: `arm64-v8a,armeabi-v7a,armeabi,x86_64,x86`
  (berlaku juga di partisi `system`/`vendor`/`odm`).
- `ro.bionic.arch=x86_64`, `ro.dalvik.vm.isa.arm=x86`, dst **tetap** — itu mesin
  nyata + mekanisme `libndk_translation`. Jangan diubah, bootloop.

> Catatan: `x86_64` **wajib tetap ada di `abilist`**. Kalau dibuang total,
> PackageManager gagal scan paket system ber-ABI `x86_64` (mis.
> `android.ext.services`) dan `system_server` crash saat boot.

MAC Bluetooth tadinya hardcoded `3C:5A:B4:01:02:03` di
`/vendor/bin/hw/android.hardware.bluetooth@1.1-service.sim` (simulasi rootcanal).
Patch mengubah key property `vendor.bt.rootcanal_mac_address` menjadi
`ro.boot.btmac` (offset byte 332381, NUL-padded), sehingga MAC BT diambil dari
`androidboot.btmac` per container — tanpa `setprop` runtime.

## Image container

| | |
|---|---|
| Image | `ghcr.io/masehgek/redroid-spoof:15.0.0` |
| Base image | `erstt/redroid:15.0.0_ndk_litegapps_AVD` (dipin by digest di `deploy/Dockerfile`) |
| Visibilitas | repo GitHub public; package GHCR private - perlu login ghcr.io untuk pull |
| Halaman | https://github.com/users/masehgek/packages/container/package/redroid-spoof |
| Release | tag `v*` -> `.github/workflows/release.yml` build & push image `:X.Y.Z` + `:latest` |

```bash
echo "$GITHUB_TOKEN" | docker login ghcr.io -u masehgek --password-stdin
docker pull ghcr.io/masehgek/redroid-spoof:15.0.0
```

Tanpa login GHCR, `docker pull` gagal (package private). Itu tidak memblokir
deploy: `scripts/00-bootstrap.sh` mencoba pull dulu lalu otomatis fallback ke
`docker build -t ghcr.io/masehgek/redroid-spoof:15.0.0 .` dari `deploy/Dockerfile`
(base image ditarik dari Docker Hub), sehingga `deploy/compose.yaml` tetap
menemukan image lokal dengan nama yang sama.

> Package container tidak muncul sebagai file di repo. Agar tampil di sidebar
> repo: halaman package -> *Package settings* -> *Connect repository* -> pilih
> `redroid-farm` (sekaligus tempat mengubah visibilitas jadi public).

## Tuning resource

Unit QEMU memakai `Environment=GUEST_MEM` / `GUEST_SMP` (default 16384 MB / 6
vCPU). Override per mesin lewat drop-in:

```bash
sudo mkdir -p /etc/systemd/system/redroid-vm.service.d
printf '[Service]\nEnvironment=GUEST_MEM=5120 GUEST_SMP=2\n' \
  | sudo tee /etc/systemd/system/redroid-vm.service.d/override.conf
sudo systemctl daemon-reload && sudo systemctl restart redroid-vm
```

Perkiraan kapasitas (satu device ±2–2,5 GB RAM; boot awal berat, beri waktu
2–3 menit):

| RAM boxd VM (host) | `GUEST_MEM` / `GUEST_SMP` | Device realistis |
|---|---|---|
| 8 GB | 5120 / 2 | 2 (maks; host masih sisa ±1 GB) |
| 16 GB | 10240 / 4 | 3–4 |
| 32 GB | 20480 / 8 | 6 |

> Jumlah device yang benar-benar aktif dipilih oleh `deploy/pick-devices.sh`
> dari 6 service di `deploy/compose.yaml`; default-nya 2.

- Disk guest: `cache=none,aio=io_uring,discard=unmap` + `num-queues=2` - RAM host
  tidak dipakai ganda, I/O paralel; `sudo fstrim -av` di guest mengecilkan qcow2.
- `virtio-balloon` - host bisa menarik kembali RAM guest yang idle.
- zram swap (`02-setup-guest.sh`): `min(ram/4, 2048)`, zstd, `swappiness=100`.
- Docker guest: log `10m x 2`, `userland-proxy: false`; journald maks 200M;
  root fs `noatime`.
- Host: THP `always` (persist via `/etc/tmpfiles.d/thp.conf`) agar RAM guest
  memakai 2 MB page.

## Quick start

Deploy dari nol di VPS baru cukup satu perintah (detail di `AGENTS.md`):

```bash
sudo SIGNALING=wss://<host>/register_agent \
     ICE_SERVERS="turn:<user>:<pass>@<host>:3479?transport=udp,stun:<host>:3479" \
     ./scripts/00-bootstrap.sh 2
```

Langkah manual:

```bash
# 1. di host boxd (root)
sudo ./scripts/01-provision-host.sh
sudo systemctl enable --now redroid-vm   # setelah unit dipasang

# 2. setup guest (sekali)
sudo ./scripts/02-setup-guest.sh

# 3. image (di guest): compose memakai ghcr.io/masehgek/redroid-spoof:15.0.0
sudo docker pull ghcr.io/masehgek/redroid-spoof:15.0.0
# kalau mau build sendiri dari Dockerfile, tag dengan nama yang sama:
# cd deploy && sudo docker build -t ghcr.io/masehgek/redroid-spoof:15.0.0 .

# 4. jalankan 6 device (tanpa .sh)
sudo docker compose -f deploy/compose.yaml up -d

# 5. (opsional) deploy agent
sudo ./scripts/04-deploy-agent.sh deploy/agent 6

# 6. cek status semuanya
sudo ./scripts/99-status.sh
```

## Agent otomatis dari image

`cloudphone-agent` sudah di-bake ke image (`/vendor/cloudphone/`) dan berjalan
sebagai service init `cloudphone_agent` (auto-start saat `sys.boot_completed=1`,
di-respawn otomatis kalau mati). Konfigurasi dibaca dari
`/data/cloudfiles/agent.env` (persisten di volume data), atau dari prop cmdline:

```bash
adb shell 'cat > /data/cloudfiles/agent.env' <<ENV
SIGNALING=wss://contoh.host/register_agent
ICE_SERVERS=turn:user:pass@host:3479?transport=udp,stun:host:3479
MAX_FPS=60
# ID=redroid-1   # default: Android ID device
ENV
adb shell 'stop cloudphone_agent; start cloudphone_agent'   # restart agent tanpa reboot
```

`device_id` default memakai Android ID (`settings get secure android_id`),
bukan `redroid15_x86_64` bawaan binary.

## Upgrade image (data aman)

Volume `/data` tiap device dipertahankan saat container di-recreate, jadi
Android ID dan aplikasi tidak hilang.

```bash
# di guest (setelah perubahan repo disalin/di-pull ke guest)
cd ~/deploy
sudo docker pull ghcr.io/masehgek/redroid-spoof:15.0.0   # atau docker build lokal
sudo docker compose up -d --force-recreate redroid2 redroid5  # service yang aktif
```

Lihat service yang aktif dengan `sudo docker compose ps --status running`.
Alternatif: `./pick-devices.sh 2` (pilih ulang acak, volume tetap). Setelah
itu cek dari host: `sudo ./scripts/99-status.sh`.

## Auto `adb connect` setelah boot (opsional)

QEMU sudah mem-forward port, tetapi adb di host tidak tahu device ada sampai
`adb connect` dijalankan. Supaya otomatis setiap `redroid-vm` start, pasang
drop-in di host:

```bash
sudo mkdir -p /etc/systemd/system/redroid-vm.service.d
sudo tee /etc/systemd/system/redroid-vm.service.d/adb-connect.conf >/dev/null <<'EOF'
[Service]
ExecStartPost=/bin/sh -c 'for i in $(seq 1 12); do sleep 15; for p in 5566 5567 5568 5569 5570 5571; do adb connect 127.0.0.1:$p >/dev/null 2>&1; done; done &'
EOF
sudo systemctl daemon-reload
```

Loop 3 menit itu memberi waktu container Android selesai boot. Cek dengan
`adb devices` atau `sudo ./scripts/99-status.sh`.

## Cek status

```bash
sudo ./scripts/99-status.sh
```

Memeriksa: unit `redroid-vm`, SSH guest, container yang running, `adb connect`
ke port hostfwd (dipetakan dari port guest + cmdline QEMU), `sys.boot_completed`,
`init.svc.cloudphone_agent`, VPN (`tun0`) + guard VPN (`init.svc.vpn_guard`,
rule `10400`/`10401`), dan `GET /healthz` panel dari `SIGNALING` di `agent.env`.
Exit non-zero bila ada cek penting yang gagal; VPN yang belum nyala (wajar
setelah reboot) hanya WARN.

## Catatan keamanan

- **ADB tanpa autentikasi.** Jangan expose port ADB ke internet kecuali sadar
  risikonya. Lebih aman lewat SSH tunnel.
- Password guest disimpan di `secrets/guest-password` (gitignored), bukan di repo.
- Image Redroid pihak ketiga membawa komponen Google proprietary; kamu
  bertanggung jawab atas lisensi/ToS-nya.

## Reset device (Android ID baru)

Android ID dibuat saat `/data` pertama kali diinisialisasi, jadi hapus volume
data lalu isi ulang `agent.env` sebelum container dinyalakan:

```bash
cd deploy
sudo docker compose down -v                       # hapus container + volume data
sudo docker volume create deploy_redroid_data
sudo mkdir -p /var/lib/docker/volumes/deploy_redroid_data/_data/cloudfiles
# tulis /var/lib/docker/volumes/deploy_redroid_data/_data/cloudfiles/agent.env
sudo docker compose up -d redroid
adb shell settings get secure android_id           # ID baru
```

## Integrasi panel (recovery hook)

Perintah "One-Click New Device" dan "Reset Perangkat" dari panel ditulis ke
`/data/.cache_recovery/command` lalu device reboot. `zz-recovery.rc` menjalankannya
saat `post-fs-data`:

| Perintah | Aksi |
|---|---|
| `--wipe_data --new` | wipe `/data`, identitas (Android ID) baru |
| `--wipe_data` | wipe `/data`, identitas dipulihkan dari `last_identity` |

`zz-agent.sh` mencatat `last_identity` setiap boot normal (settings service
belum tersedia saat post-fs-data, jadi identitas tidak bisa dibaca saat wipe).

## Lisensi

Kode dan skrip di repo ini berlisensi [MIT](LICENSE).

Komponen pihak ketiga **tidak** tercakup lisensi MIT dan mengikuti lisensi
masing-masing:

- base image `erstt/redroid:15.0.0_ndk_litegapps_AVD`, Redroid, serta
  GApps/Google proprietary di dalamnya;
- file yang di-COPY dari base image ke `deploy/rootfs/` (mis. `Settings.apk`,
  `telephony-common.jar`);
- `apks/flashvpn-x86_64.apk` (APK pihak ketiga, hanya repack lib x86_64);
- binary `deploy/agent/cloudphone-agent-amd64` dan `libsys_core.so`.
