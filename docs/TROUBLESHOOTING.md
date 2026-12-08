# Troubleshooting

Masalah nyata yang muncul saat setup ini dibangun.

## 1. `modprobe binder_linux: Module not found`

Guest Ubuntu cloud image belum punya `linux-modules-extra`.

```bash
sudo apt-get install -y linux-modules-extra-$(uname -r)
sudo modprobe binder_linux devices=binder,hwbinder,vndbinder
```

## 2. `modprobe` sukses tapi `/dev/binder` tidak ada

Kernel 6.x memakai **binderfs**, bukan device node otomatis. Mount dulu:

```bash
sudo mkdir -p /dev/binderfs
sudo mount -t binder binder /dev/binderfs
ls /dev/binderfs   # binder binder-control hwbinder vndbinder
```

`ashmem_linux` sudah dihapus sejak kernel 5.18; jalankan Redroid dengan
`androidboot.use_memfd=1`.

## 3. `system_server` crash loop: `Kernel configs could not be fetched. b/151092221`

Terjadi pada image Android 14 pihak ketiga: Android membaca
`/proc/config.gz`, tapi kernel guest tidak expose config (Ubuntu:
`CONFIG_IKCONFIG` tidak diset). Pilihan:
- pakai image Android 15 berbasis image resmi Redroid (yang dipakai proyek ini),
- atau sediakan `/proc/config.gz` (perlu kernel dengan `CONFIG_IKCONFIG_PROC`).

## 4. `Unable to determine ABI list from property ro.product.cpu.abilist32`

Kirim properti ABI lengkap saat `docker run`:

```
ro.product.cpu.abilist=x86_64,arm64-v8a,x86,armeabi-v7a,armeabi
ro.product.cpu.abilist64=x86_64,arm64-v8a
ro.product.cpu.abilist32=x86,armeabi-v7a,armeabi
```

## 5. Dashboard hanya menampilkan 1 device

Semua `cloudphone-agent` memakai `device_id` bawaan yang sama
(`redroid15_x86_64`). Deploy dengan ID unik:

```bash
./run.sh 127.0.0.1:5566 -id redroid-1
./run.sh 127.0.0.1:5567 -id redroid-2
```

## 6. Nested VM tidak mau jalan

Pastikan `/dev/kvm` ada dan nested aktif:

```bash
ls -l /dev/kvm
cat /sys/module/kvm_amd/parameters/nested   # 1
```
