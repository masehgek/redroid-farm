#!/usr/bin/env bash
# Cek status cepat Redroid Farm dari host boxd VM:
# unit QEMU, container guest, adb, agent, VPN + guard, dan healthz panel.
# Usage: sudo ./scripts/99-status.sh
set -uo pipefail

BASE_DIR=${BASE_DIR:-/opt/redroid-vm}
GUEST_USER=${GUEST_USER:-ubuntu}
SSH_PORT=${SSH_PORT:-2222}
ADB=${ADB:-adb}

PW_FILE="$BASE_DIR/secrets/guest-password"
[ -r "$PW_FILE" ] || { echo "jalankan sebagai root (sudo); $PW_FILE tidak terbaca" >&2; exit 1; }
command -v "$ADB" >/dev/null || { echo "adb tidak ditemukan" >&2; exit 1; }

FAIL=0
ok()   { printf '  [OK]   %s\n' "$*"; }
warn() { printf '  [WARN] %s\n' "$*"; }
bad()  { printf '  [FAIL] %s\n' "$*"; FAIL=1; }

echo "== Host =="
if systemctl is-active --quiet redroid-vm; then
  ok "unit redroid-vm active"
else
  bad "unit redroid-vm tidak active"
fi
if [ -e /dev/kvm ]; then
  ok "/dev/kvm tersedia"
else
  warn "/dev/kvm tidak ada (butuh KVM untuk performa)"
fi

# Peta guest-port -> host-port dari hostfwd QEMU
declare -A HOST_PORT_OF=()
MAINPID=$(systemctl show -p MainPID --value redroid-vm 2>/dev/null || true)
if [ -n "$MAINPID" ] && [ -r "/proc/$MAINPID/cmdline" ]; then
  while read -r hostp guestp; do
    HOST_PORT_OF["$guestp"]=$hostp
  done < <(tr '\0' ' ' < "/proc/$MAINPID/cmdline" \
             | grep -oE 'hostfwd=tcp:127\.0\.0\.1:[0-9]+-:[0-9]+' \
             | sed -E 's/.*127\.0\.0\.1:([0-9]+)-:([0-9]+)/\1 \2/')
fi

SSH=(sshpass -p "$(cat "$PW_FILE")" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -p "$SSH_PORT" "${GUEST_USER}@127.0.0.1")
echo "== Guest (SSH :$SSH_PORT) =="
if "${SSH[@]}" true 2>/dev/null; then
  ok "SSH guest terhubung"
else
  bad "SSH guest tidak bisa dihubungi"
  exit "$FAIL"
fi

PS=$("${SSH[@]}" "docker ps -a --format '{{.Names}}|{{.Status}}|{{.Ports}}'" 2>/dev/null || true)
[ -n "$PS" ] || bad "tidak ada container di guest"

RUNNING=0
SERIALS=()
while IFS='|' read -r name status ports; do
  [ -n "$name" ] || continue
  if [[ "$status" != Up* ]]; then
    warn "$name tidak running ($status)"
    continue
  fi
  RUNNING=$((RUNNING + 1))
  guestp=$(grep -oE ':[0-9]+->5555' <<<"$ports" | head -1 | sed -E 's/^:([0-9]+).*/\1/')
  hostp=""
  if [ -n "$guestp" ]; then hostp=${HOST_PORT_OF[$guestp]:-}; fi
  if [ -n "$guestp" ] && [ -n "$hostp" ]; then
    ok "$name running (guest :$guestp -> host :$hostp)"
    SERIALS+=("127.0.0.1:$hostp")
  else
    warn "$name running tetapi port adb tidak terpetakan ($ports)"
  fi
done <<< "$PS"
[ "$RUNNING" -gt 0 ] || bad "tidak ada container yang running"

echo "== Device =="
FIRST_AGENT_ENV=""
for SER in "${SERIALS[@]}"; do
  "$ADB" connect "$SER" >/dev/null 2>&1 || true
  state=$("$ADB" -s "$SER" get-state 2>/dev/null | tr -d '\r' || true)
  if [ "$state" != "device" ]; then
    bad "$SER: adb state=${state:-none}"
    continue
  fi
  model=$("$ADB" -s "$SER" shell getprop ro.product.model 2>/dev/null | tr -d '\r')
  boot=$("$ADB" -s "$SER" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  agent=$("$ADB" -s "$SER" shell getprop init.svc.cloudphone_agent 2>/dev/null | tr -d '\r')
  guard=$("$ADB" -s "$SER" shell getprop init.svc.vpn_guard 2>/dev/null | tr -d '\r')
  tun=$("$ADB" -s "$SER" shell ip -br addr show tun0 2>/dev/null | tr -d '\r' | awk '{print $3}')
  rules=$("$ADB" -s "$SER" shell 'su 0 sh -c "ip rule | grep -cE \"^1040[01]:\""' 2>/dev/null | tr -d '\r')
  [ "$boot" = "1" ] && b="boot=ok" || b="boot=${boot:-?}"
  [ "$agent" = "running" ] && a="agent=ok" || a="agent=${agent:-?}"
  if [ -n "$tun" ]; then v="vpn=ok ($tun)"; else v="vpn=off"; fi
  line="$SER $model $b $a $v guard=${guard:-?} rules=${rules:-0}"
  if [ "$boot" = "1" ] && [ "$agent" = "running" ] && [ "$guard" = "running" ] && [ "$rules" = "2" ]; then
    ok "$line"
  else
    bad "$line"
  fi
  [ -z "$tun" ] && warn "$SER: VPN belum aktif (tun0 tidak ada) - nyalakan FlashVPN bila perlu"
  if [ -z "$FIRST_AGENT_ENV" ]; then
    FIRST_AGENT_ENV=$("$ADB" -s "$SER" shell 'su 0 cat /data/cloudfiles/agent.env' 2>/dev/null | tr -d '\r' || true)
  fi
done

echo "== Panel =="
SIG=$(sed -n 's/^SIGNALING=//p' <<<"$FIRST_AGENT_ENV" | head -1)
if [ -z "$SIG" ]; then
  warn "SIGNALING tidak ditemukan di agent.env device"
else
  HOST=${SIG#*://}
  HOST=${HOST%%/*}
  URL="https://$HOST/healthz"
  if body=$(curl -fsS -m 10 "$URL" 2>/dev/null); then
    summary=$(jq -r '"ok=\(.ok) agents=\(.agents) devices=\(.devices)"' <<<"$body" 2>/dev/null || echo "$body")
    ok "$URL -> $summary"
  else
    warn "$URL tidak bisa dihubungi dari host"
  fi
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "Semua cek penting OK."
else
  echo "Ada cek yang FAIL."
fi
exit "$FAIL"
