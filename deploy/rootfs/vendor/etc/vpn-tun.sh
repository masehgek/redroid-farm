#!/system/bin/sh
# Android VpnJni membuka /dev/tun (bukan /dev/net/tun), jadi kedua node dibuat.
for d in /dev/net/tun /dev/tun; do
  [ -e "$d" ] || { mkdir -p "$(dirname "$d")"; mknod "$d" c 10 200; }
  chmod 666 "$d"
done
