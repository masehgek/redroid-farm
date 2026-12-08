# Redroid Farm on boxd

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
| `scripts/01-provision-host.sh` | install QEMU, unduh image Ubuntu cloud, buat cloud-init seed |
| `scripts/02-setup-guest.sh` | di guest: `linux-modules-extra`, binderfs, Docker |
| `scripts/03-create-devices.sh` | buat N container Redroid dengan port & data terpisah |
| `scripts/04-deploy-agent.sh` | deploy `cloudphone-agent` ke semua device dengan ID unik |
| `systemd/redroid-vm.service` | unit QEMU agar guest auto-start |
| `docs/TROUBLESHOOTING.md` | masalah yang pernah muncul dan solusinya |

## Quick start

```bash
# 1. di host boxd (root)
sudo ./scripts/01-provision-host.sh
sudo systemctl enable --now redroid-vm   # setelah unit dipasang

# 2. setup guest (sekali)
sudo ./scripts/02-setup-guest.sh

# 3. buat device
sudo ./scripts/03-create-devices.sh 6

# 4. (opsional) deploy agent
sudo ./scripts/04-deploy-agent.sh /path/agent-deploy 6
```

## Auto-push

Perubahan di folder ini disinkronkan otomatis ke GitHub tiap menit oleh job
`run` di `/home/boxd/redroid-autopush/autopush.run.ts` (lihat `run jobs`).

## Catatan keamanan

- **ADB tanpa autentikasi.** Jangan expose port ADB ke internet kecuali sadar
  risikonya. Lebih aman lewat SSH tunnel.
- Password guest disimpan di `secrets/guest-password` (gitignored), bukan di repo.
- Image Redroid pihak ketiga membawa komponen Google proprietary; kamu
  bertanggung jawab atas lisensi/ToS-nya.
