#!/system/bin/sh
# Jalankan cloudphone-agent (foreground; init merespawn otomatis kalau mati).
# Dipanggil oleh service cloudphone_agent di zz-agent.rc.
# Config, prioritas dari:
#   1. /data/cloudfiles/agent.env  (KEY=VALUE, bisa diedit via adb, persisten)
#   2. kernel cmdline via compose: androidboot.agent_signaling=... / agent_ice / agent_fps
# Contoh agent.env:
#   SIGNALING=wss://seh.my.id/register_agent
#   ICE_SERVERS=turn:user:pass@host:3479?transport=udp,stun:host:3479
#   MAX_FPS=60
#   ID=redroid-1          # opsional; default Android ID device
D=/data/local/tmp
CFG=/data/cloudfiles/agent.env
[ -f "$CFG" ] && . "$CFG"

mkdir -p "$D"
# /etc/resolv.conf kosong di container redroid -> Go resolver gagal resolve hostname
[ -s /etc/resolv.conf ] || printf 'nameserver 8.8.8.8\nnameserver 1.1.1.1\n' > /etc/resolv.conf
cp /vendor/cloudphone/cloudphone-agent "$D/cloudphone-agent"
cp /vendor/cloudphone/libsys_core.so "$D/libsys_core.so"
chmod 755 "$D/cloudphone-agent"

# pulihkan identitas hasil "Reset Perangkat" (wipe tapi identitas dipertahankan)
if [ -f /data/.cache_recovery/restore_pending ]; then
  OLDI=$(cat /data/.cache_recovery/last_identity 2>/dev/null)
  if [ -n "$OLDI" ]; then
    for i in $(seq 1 15); do
      settings put secure android_id "$OLDI" 2>/dev/null
      [ "$(settings get secure android_id 2>/dev/null)" = "$OLDI" ] && break
      sleep 2
    done
  fi
  rm -f /data/.cache_recovery/restore_pending
fi

ID=${ID:-$(settings get secure android_id)}
# catat identitas untuk "Reset Perangkat" berikutnya (bertahan saat /data di-wipe)
mkdir -p /data/.cache_recovery && echo "$ID" > /data/.cache_recovery/last_identity
S=${SIGNALING:-$(getprop ro.boot.agent_signaling)}
I=${ICE_SERVERS:-$(getprop ro.boot.agent_ice)}
F=${MAX_FPS:-$(getprop ro.boot.agent_fps)}
M=${MAX_SIZE:-$(getprop ro.boot.agent_max_size)}
R=${ROOT:-$(getprop ro.boot.agent_root)}

A="-id $ID"
[ -n "$S" ] && A="$A -signaling $S"
[ -n "$I" ] && A="$A -ice-servers $I"
[ -n "$F" ] && A="$A -max-fps $F"
[ -n "$M" ] && A="$A -max-size $M"
[ "$R" = "1" ] && A="$A -root"

cd "$D"
LD_LIBRARY_PATH=$D exec ./cloudphone-agent $A >> "$D/agent.log" 2>&1 < /dev/null
