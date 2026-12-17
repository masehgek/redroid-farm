#!/system/bin/sh
# Hook recovery untuk panel: /data/.cache_recovery/command berisi
#   --wipe_data --new   -> wipe total, identitas BARU (One-Click New Device)
#   --wipe_data         -> wipe total, identitas DIPERTAHANKAN (Reset Perangkat)
# Dijalankan saat post-fs-data (sebelum framework), lalu reboot ke /data bersih.
# Identitas diambil dari last_identity yang ditulis zz-agent.sh saat boot normal
# (settings service belum tersedia di fase ini).
CMD=/data/.cache_recovery/command
KEEP=/data/.cache_recovery
CFG=/data/cloudfiles
[ -f "$CMD" ] || exit 0
FLAGS=$(cat "$CMD")
case "$FLAGS" in
  *--wipe_data*)
    if ! echo "$FLAGS" | grep -q -- --new; then
      [ -s "$KEEP/last_identity" ] && touch "$KEEP/restore_pending"
    fi
    for d in /data/* /data/.[!.]*; do
      case "$d" in "$KEEP"|"$CFG") continue;; esac
      rm -rf "$d"
    done
    rm -f "$CMD"
    sync
    reboot
    ;;
  *)
    rm -f "$CMD"
    ;;
esac
