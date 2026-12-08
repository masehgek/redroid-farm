#!/bin/bash
# Spoof device identity for Redroid containers (guest-side script).
# Pola diambil dari masehgek/redroid_vps: boot props + injeksi GSM.
# Usage: ./spoof-devices.sh [count] [only-index]
set -u

COUNT=${1:-6}
ONLY=${2:-}
IMAGE=${IMAGE:-erstt/redroid:15.0.0_ndk_litegapps_AVD}

# brand|manufacturer|model|device-name|board|fingerprint
IDENT=(
  "samsung|samsung|SM-S918B|dm3q|dm3q|samsung/dm3q/dm3q:13/TP1A.220624.014/S918BXXU1BWK4:user/release-keys"
  "Xiaomi|Xiaomi|2211133G|fuxi|fuxi|Xiaomi/fuxi_global/fuxi:13/TKQ1.221114.001/V14.0.1.0.TMCMIXM:user/release-keys"
  "OPPO|OPPO|CPH2451|OPH2451|OPH2451|OPPO/CPH2451/OPH2451:13/TP1A.220905.001/1676523924:user/release-keys"
  "vivo|vivo|V2219|V2219|V2219|vivo/V2219/V2219:13/TP1A.220624.014/compiler08252243:user/release-keys"
  "realme|realme|RMX3301|RMX3301|RMX3301|realme/RMX3301/RMX3301:13/TP1A.220905.001/1676882294:user/release-keys"
  "OnePlus|OnePlus|CPH2413|OnePlus10T|OnePlus10T|OnePlus/OnePlus10T/OnePlus10T:13/TP1A.220905.001/S.202302241645:user/release-keys"
)

luhn_ok() {
  local num=$1 sum=0 i=0 d
  while [ -n "$num" ]; do
    d=${num: -1}; num=${num%?}
    if (( i % 2 == 1 )); then d=$((d*2)); (( d > 9 )) && d=$((d-9)); fi
    sum=$((sum+d)); i=$((i+1))
  done
  (( sum % 10 == 0 ))
}

gen_imei() {
  local base c
  base="35$(shuf -i 100000000000-999999999999 -n 1)"
  for c in 0 1 2 3 4 5 6 7 8 9; do
    if luhn_ok "$base$c"; then echo "$base$c"; return; fi
  done
}

for i in $(seq 1 "$COUNT"); do
  [ -n "$ONLY" ] && [ "$i" != "$ONLY" ] && continue

  IFS='|' read -r BRAND MANUF MODEL DEV_NAME BOARD FINGER <<< "${IDENT[$((i-1))]}"
  if [ "$i" -eq 1 ]; then NAME=redroid; DATA=/root/redroid-data15-ndk; else NAME="redroid$i"; DATA="/root/redroid-data-$i"; fi
  PORT=$((5554+i))

  IMEI=$(gen_imei)
  MAC=$(printf '02:%02x:%02x:%02x:%02x:%02x' $((RANDOM%256)) $((RANDOM%256)) $((RANDOM%256)) $((RANDOM%256)) $((RANDOM%256)))
  SERIAL=$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 12)
  PHONE="+628$(shuf -i 100000000-999999999 -n 1)"

  echo "### $NAME ($MODEL) port=$PORT imei=$IMEI mac=$MAC serial=$SERIAL phone=$PHONE"
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  mkdir -p "$DATA"
  docker run -itd --privileged --name "$NAME" --restart unless-stopped \
    -v "$DATA":/data -p "$PORT:5555" "$IMAGE" \
    androidboot.use_memfd=1 \
    ro.product.cpu.abilist=x86_64,arm64-v8a,x86,armeabi-v7a,armeabi \
    ro.product.cpu.abilist64=x86_64,arm64-v8a \
    ro.product.cpu.abilist32=x86,armeabi-v7a,armeabi \
    ro.dalvik.vm.isa.arm=x86 ro.dalvik.vm.isa.arm64=x86_64 \
    ro.enable.native.bridge.exec=1 ro.enable.native.bridge.exec64=1 \
    ro.dalvik.vm.native.bridge=libndk_translation.so \
    ro.ndk_translation.version=0.2.3 \
    androidboot.serialno="$SERIAL" androidboot.redroid_mac="$MAC" \
    ro.product.brand="$BRAND" ro.product.manufacturer="$MANUF" \
    ro.product.model="$MODEL" ro.product.name="$DEV_NAME" \
    ro.product.device="$DEV_NAME" ro.product.board="$BOARD" \
    ro.build.fingerprint="$FINGER" \
    ro.ril.oem.imei="$IMEI" ro.ril.oem.phone_number="$PHONE" \
    gsm.sim.msisdn="$PHONE" >/dev/null
done

echo "### menunggu boot + injeksi GSM"
for i in $(seq 1 "$COUNT"); do
  [ -n "$ONLY" ] && [ "$i" != "$ONLY" ] && continue
  PORT=$((5554+i))
  for t in $(seq 1 90); do
    adb connect "localhost:$PORT" >/dev/null 2>&1
    [ "$(adb -s localhost:$PORT shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && break
    sleep 2
  done
  adb -s localhost:$PORT root >/dev/null 2>&1 || true
  sleep 2
  adb connect "localhost:$PORT" >/dev/null 2>&1
  adb -s localhost:$PORT shell setprop gsm.sim.operator.alpha Telkomsel 2>/dev/null || true
  adb -s localhost:$PORT shell setprop gsm.sim.operator.numeric 51010 2>/dev/null || true
  adb -s localhost:$PORT shell setprop gsm.sim.state READY 2>/dev/null || true
  echo "device $i boot=$(adb -s localhost:$PORT shell getprop sys.boot_completed 2>/dev/null | tr -d '\r') model=$(adb -s localhost:$PORT shell getprop ro.product.model 2>/dev/null | tr -d '\r') fp=$(adb -s localhost:$PORT shell getprop ro.build.fingerprint 2>/dev/null | tr -d '\r')"
done
