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
(`redroid15_x86_64`). Deploy dengan ID unik. `deploy/agent/run.sh` otomatis
memakai **Android ID** device kalau `-id` tidak diberikan:

```bash
./run.sh 127.0.0.1:5566                     # device_id = settings get secure android_id
./run.sh 127.0.0.1:5566 -id redroid-1        # atau label manual
```

## 6. Nested VM tidak mau jalan

Pastikan `/dev/kvm` ada dan nested aktif:

```bash
ls -l /dev/kvm
cat /sys/module/kvm_amd/parameters/nested   # 1
```

## 7. `binderfs` hanya berisi `binder-control` (tanpa `binder`/`hwbinder`/`vndbinder`)

`modprobe binder_linux` tanpa parameter tidak membuat device node. Parameter
hanya dibaca saat modul pertama kali di-load:

```bash
echo 'options binder_linux devices=binder,hwbinder,vndbinder' | sudo tee /etc/modprobe.d/redroid-binder.conf
# kalau modul sudah terlanjur loaded: umount /dev/binderfs, lalu reboot guest
sudo reboot
ls /dev/binderfs   # binder binder-control features hwbinder vndbinder
```

## 8. `docker: 'compose' is not a docker command`

Paket `docker.io` di Ubuntu tidak membawa plugin compose:

```bash
sudo apt-get install -y docker-compose-v2
```

## 9. Agent gagal resolve domain: `lookup ... on [::1]:53: connection refused`

`/etc/resolv.conf` di container Redroid kosong, padahal jaringan jalan
(`ping 1.1.1.1` sukses). Isi DNS dari sisi device:

```bash
adb root
adb shell 'printf "nameserver 8.8.8.8\nnameserver 1.1.1.1\n" > /etc/resolv.conf'
```

Ulangi setelah container di-restart (Android init membuat ulang `/etc`).

## 10. `adb shell` menggantung saat agent dijalankan di background

Proses background mewarisi stdout/stdin koneksi adb sehingga adb tidak pernah
mendapat EOF. Detach penuh:

```bash
adb shell "cd /data/local/tmp && setsid nohup ./cloudphone-agent -id redroid-1 > agent.log 2>&1 < /dev/null &"
```

## 11. QEMU gagal start di VPS kecil

Unit default `-m 16384 -smp 6`. Di VPS 8 GB / 2 vCPU sesuaikan, mis.
`-m 4096 -smp 2` di `/etc/systemd/system/redroid-vm.service`, lalu
`systemctl daemon-reload && systemctl restart redroid-vm`.

## 12. App VPN crash `Fatal signal 4 (SIGILL)` di `libgojni.so`

Contoh: FlashVPN (`net.flashsoft.flashvpn.activity`) hanya membawa native lib
`arm64`; saat dijalankan lewat translasi ARM (`libndk_translation`) instruksinya
crash. TUN bukan penyebabnya: `/dev/net/tun` dibuat `zz-vpn.rc` dan
`ip tuntap add` sukses.

Opsi: pakai app VPN yang menyediakan lib `x86_64`, atau pasang VPN di level
guest/container (mis. WireGuard di Ubuntu guest) agar berlaku untuk semua
container.

Kalau APK ternyata **membawa lib `x86_64`** (cek `unzip -l app.apk | grep lib/`),
reinstall dengan ABI itu supaya tidak lewat translasi ARM:

```bash
adb install --abi x86_64 -r app.apk
adb shell pm dump <package> | grep primaryCpuAbi   # harus x86_64
```

Contoh nyata: FlashVPN - sebelumnya `primaryCpuAbi=arm64-v8a` dan crash SIGILL;
setelah `--abi x86_64` jalan normal.

## 13. Agent mati setelah boot dan tidak hidup lagi

Gejala: `ps` tidak menemukan `cloudphone-agent`, log berhenti tiba-tiba tanpa
panic (dibunuh tanpa jejak). Agent sekarang berjalan sebagai service init
(`zz-agent.rc`), jadi init otomatis merespawn bila mati.

```bash
adb shell getprop init.svc.cloudphone_agent   # harus "running"
adb shell 'stop cloudphone_agent; start cloudphone_agent'   # restart manual
adb shell tail /data/local/tmp/agent.log
```

## 14. VPN app konek (charon IKE OK) tapi `VpnJni: Cannot allocate TUN: Bad file descriptor`

`VpnJni` Android membuka **`/dev/tun`**, bukan `/dev/net/tun`. Kalau hanya
`/dev/net/tun` yang ada, `ioctl(TUNSETIFF)` gagal EBADF. `vpn-tun.sh` sekarang
membuat kedua node:

```bash
mknod /dev/tun c 10 200 && chmod 666 /dev/tun
```

Gejala lain setelah VPN tersambung: **adb ke container putus** (trafik adb ikut
masuk tun lewat policy routing netd, lihat redroid-doc #521). Kontrol device
lewat agent/panel, atau matikan VPN dari dalam:

```bash
docker exec <container> am force-stop <package-vpn>
```

Catatan: fix `--abi` harus dilakukan **per device** (tiap container punya
`/data` sendiri). Kalau `adb install --abi x86_64` menggantung tanpa output,
pakai sesi manual:

```bash
adb push app.apk /data/local/tmp/f.apk
adb shell pm install-create -r --abi x86_64          # -> session ID
adb shell pm install-write -S <size> <session> base /data/local/tmp/f.apk
adb shell pm install-commit <session>
adb shell pm dump <package> | grep primaryCpuAbi     # harus x86_64
```

## 15. Copy teks dari device ke PC tidak sampai ke agent

Android membatasi pembacaan clipboard ke app fokus/IME. `scrcpy-server` yang
dijalankan agent sebagai root (tanpa package) ditolak; sebagai **shell
(UID 2000)** ia diizinkan. Jalankan agent dengan `-root`:

```bash
# /data/cloudfiles/agent.env
ROOT=1
```

Cek: `adb shell ps -A -o ARGS | grep cloudphone-agent | grep -o -- -root`
dan `agent.log` harus memuat `[Agent] Received clipboard from device`.

## 16. Verifikasi IP publik dari sisi app (bukan shell)

`curl` via adb/shell selalu menampilkan IP VPS karena guard VPN
(`zz-vpn-guard`) mengecualikan UID root/shell ke eth0. Untuk bukti sisi app:

```bash
# routing per-UID app: harus dev tun0
adb shell ip route get 1.1.1.1 uid <uid-app>
# app di foreground + koneksinya beralamat lokal IP tun0
adb shell pidof <package>
adb shell ss -tnp | grep <pid>
# IP exit sebenarnya: buka https://api.ipify.org di WebView Shell (proses app)
adb shell am start -a android.intent.action.VIEW -d https://api.ipify.org
```

Hasil terverifikasi: Duku (uid 10089) di kedua device ESTAB dari alamat
tun0 ke server-nya masing-masing; WebView (app) menampilkan IP exit
51.158.231.54 (RMX3301) dan 195.181.168.36 (2211133G) - beda dari IP VPS.
Agent tetap di eth0 ke signaling/TURN sehingga panel tidak putus.
