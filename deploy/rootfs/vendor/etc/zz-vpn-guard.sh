#!/system/bin/sh
# Guard: saat VPN aktif, trafik adbd (UID root 0 dan shell 2000) tetap lewat
# eth0, bukan masuk ke tun0 - supaya koneksi adb/panel tidak putus.
# netd bisa menghapus aturan buatan ini saat jaringan berubah, jadi dipasang ulang.
while true; do
  ip rule | grep -q "^10400:" || ip rule add uidrange 2000-2000 lookup eth0 pref 10400 2>/dev/null
  ip rule | grep -q "^10401:" || ip rule add uidrange 0-0 lookup eth0 pref 10401 2>/dev/null
  sleep 3
done
