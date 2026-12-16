#!/usr/bin/env bash
# Pilih N device secara ACAK dari compose.yaml, siapkan volume + agent.env,
# lalu jalankan. Service lain dihentikan.
# Usage: ./pick-devices.sh [N]      (default 2; realistis maks 3 di VPS ini)
# agent.env disalin dari volume device lain yang sudah punya, atau dari
# $AGENT_ENV_SRC (harus berisi SIGNALING=..., ICE_SERVERS=...).
set -euo pipefail
cd "$(dirname "$0")"
N=${1:-2}

MAP=$(sudo docker compose config --services | sort)
TOTAL=$(echo "$MAP" | wc -l)
[ "$N" -le "$TOTAL" ] || { echo "N > jumlah service ($TOTAL)"; exit 1; }
[ "$N" -le 3 ] || echo "PERINGATAN: >3 device kemungkinan besar tidak muat di VPS ini" >&2

PREFIX=$(basename "$PWD")

# template agent.env
TPL=${AGENT_ENV_SRC:-}
if [ -z "$TPL" ]; then
  for v in $(sudo ls /var/lib/docker/volumes 2>/dev/null | grep -E "^${PREFIX}_redroid[0-9]*_data$" || true); do
    f=/var/lib/docker/volumes/$v/_data/cloudfiles/agent.env
    if sudo test -s "$f"; then TPL=$f; break; fi
  done
fi
[ -n "$TPL" ] || { echo "agent.env template tidak ditemukan (set AGENT_ENV_SRC)" >&2; exit 1; }

PICKED=$(echo "$MAP" | shuf -n "$N")
PICKED_SP=$(echo $PICKED)

# seed agent.env di volume service terpilih
for s in $PICKED; do
  v=${PREFIX}_${s}_data
  f=/var/lib/docker/volumes/$v/_data/cloudfiles/agent.env
  sudo docker volume create "$v" >/dev/null
  sudo mkdir -p "$(dirname "$f")"
  sudo test -s "$f" || sudo cp "$TPL" "$f"
done

sudo docker compose stop >/dev/null 2>&1 || true
# shellcheck disable=SC2086
sudo docker compose up -d $PICKED_SP 2>&1 | tail -n "$N"

i=0
for s in $MAP; do
  i=$((i+1))
  case " $PICKED_SP " in *" $s "*) tag=AKTIF;; *) tag=off;; esac
  model=$(awk -v svc="$s:" '$1==svc{f=1;next} f&&/^  [a-z0-9_]+:/{exit} f&&/ro.product.model=/{match($0,/model=[^"]*/); print substr($0,RSTART+6,RLENGTH-6); exit}' compose.yaml)
  printf '%-9s %-9s guest:%-5s host:%-5s %s\n' "$s" "$model" "$((5554+i))" "$((5565+i))" "$tag"
done
