#!/usr/bin/env bash
# cloudfiles-deploy.sh
# Deploy files to Redroid devices that have NO /data/cloudfiles mount and NO curl.
#
# Primary path is host-side adb push (host has network). A device-side `curl`
# shim is also installed so legacy callers degrade gracefully: it uses nc for
# plain HTTP and emits CURL_MISSING for anything it cannot do (e.g. HTTPS).
#
# Usage:
#   ./cloudfiles-deploy.sh -s 127.0.0.1:5566 <command> [args]
#   ./cloudfiles-deploy.sh --all <command> [args]
#
# Commands:
#   info                 resolved dir + which fetch tools the device has
#   bootstrap            create /data/cloudfiles (root) or fall back to /data/local/tmp/cloudfiles
#   shim                 install device-side `curl` shim into <dir>/bin/curl
#   push <src> [name]    adb push a file/dir into <dir> (works with no device curl)
#   fetch <url> [name]   best-effort on-device download; HTTPS -> CURL_MISSING (use push)
#
# Env:
#   ADB=/path/to/adb
#   DEVICES="5566 5567 5568 5569 5570 5571"   (used by --all; default 127.0.0.1:5566..5571)
set -euo pipefail

ADB="${ADB:-adb}"
SER=""
ALL=0
declare -a DEVICES
if [[ -n "${DEVICES:-}" ]]; then read -r -a DEVICES <<<"$DEVICES"; else
  DEVICES=(127.0.0.1:5566 127.0.0.1:5567 127.0.0.1:5568 127.0.0.1:5569 127.0.0.1:5570 127.0.0.1:5571)
fi

usage() { sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    -s) SER="$2"; shift 2;;
    --all) ALL=1; shift;;
    -h|--help) usage 0;;
    -*) echo "unknown option: $1" >&2; usage 1;;
    *) break;;
  esac
done
CMD="${1:-}"; shift || true
[[ -n "$CMD" ]] || usage 1

TMPD="$(mktemp -d)"; trap 'rm -rf "$TMPD"' EXIT

# run a device script (pushed, so no adb-shell quoting hell)
run_script() { # ser localScript [args...]
  local s="$1" f="$2"; shift 2
  "$ADB" -s "$s" push "$f" /data/local/tmp/.cf-run.sh >/dev/null
  local rc=0
  "$ADB" -s "$s" shell "sh /data/local/tmp/.cf-run.sh" "$@" || rc=$?
  "$ADB" -s "$s" shell "rm -f /data/local/tmp/.cf-run.sh" >/dev/null 2>&1 || true
  return "$rc"
}

# ---- device scripts ---------------------------------------------------------

gen_resolve() { cat >"$TMPD/resolve.sh" <<'EOS'
#!/system/bin/sh
# echo CF_DIR=<writable dir> ; try real mount first, then root create, then /data/local/tmp
try_dir() {
  d="$1"
  mkdir -p "$d" 2>/dev/null || return 1
  if ( : > "$d/.cf.wtest" ) 2>/dev/null; then
    rm -f "$d/.cf.wtest"; chmod 0770 "$d" 2>/dev/null
    echo "CF_DIR=$d"; exit 0
  fi
  return 1
}
try_dir /data/cloudfiles || try_dir /data/local/tmp/cloudfiles || { echo "CF_FAIL" >&2; exit 1; }
EOS
}

gen_info() { cat >"$TMPD/info.sh" <<'EOS'
#!/system/bin/sh
echo "uid=$(id -u)"
for t in curl wget busybox nc sed base64 toybox; do
  p=$(command -v "$t" 2>/dev/null); echo "tool.$t=${p:-none}"
done
if command -v toybox >/dev/null 2>&1 && toybox 2>/dev/null | tr ' ' '\n' | grep -qx wget; then
  echo "tool.toybox-wget=yes"; else echo "tool.toybox-wget=no"; fi
if [ -d /data/cloudfiles ]; then echo "dir./data/cloudfiles=present"; else echo "dir./data/cloudfiles=absent"; fi
EOS
}

gen_shim() { cat >"$TMPD/curl-shim" <<'EOS'
#!/system/bin/sh
# curl-compatible shim. Supported: [-sSfL] [-o FILE] URL  |  URL
# HTTP via nc. HTTPS (or anything nc can't do) => exit 127 with CURL_MISSING.
set -u
url=""; out=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o|--output) out="$2"; shift 2;;
    -O|--remote-name) out=""; shift;;
    -*) shift;;
    *) url="$1"; shift;;
  esac
done
[ -n "$url" ] || { echo "curl: no URL" >&2; exit 2; }
if [ -z "$out" ]; then out="-"; fi
if [ "$out" = "-" ]; then dest=/dev/stdout; else dest="$out.part.$$"; fi

ok=1
# 1) any real fetcher present (future-proof)
if command -v curl >/dev/null 2>&1 && [ "$(command -v curl)" != "$0" ]; then
  curl -fsSL -o "$dest" "$url" && ok=0
fi
# 2) wget variants (not on these images today, kept for portability)
if [ "$ok" -ne 0 ] && command -v wget >/dev/null 2>&1; then wget -q -O "$dest" "$url" && ok=0; fi
if [ "$ok" -ne 0 ] && command -v busybox >/dev/null 2>&1; then busybox wget -q -O "$dest" "$url" && ok=0; fi
# 3) nc plain-HTTP fallback
if [ "$ok" -ne 0 ]; then
  case "$url" in
    http://*)
      rest="${url#http://}"; host="${rest%%/*}"; path="/${rest#*/}"
      if command -v nc >/dev/null 2>&1 && command -v sed >/dev/null 2>&1; then
        if printf 'GET %s HTTP/1.0\r\nHost: %s\r\nUser-Agent: cf-shim\r\nConnection: close\r\n\r\n' "$path" "$host" \
             | nc -w 20 "$host" 80 > "$dest.raw.$$" 2>/dev/null; then
          sed '1,/^\r$/d' "$dest.raw.$$" > "$dest" 2>/dev/null && ok=0
        fi
        rm -f "$dest.raw.$$" 2>/dev/null
      fi
      ;;
  esac
fi

if [ "$ok" -ne 0 ]; then
  rm -f "$dest.part.$$" "$dest" 2>/dev/null
  echo "CURL_MISSING: device has no TLS-capable fetcher; use host push instead" >&2
  exit 127
fi
if [ "$out" != "-" ]; then mv "$dest" "$out" 2>/dev/null || cp "$dest" "$out"; fi
exit 0
EOS
}

# ---- actions ----------------------------------------------------------------

resolve_dir() { # ser -> prints dir
  gen_resolve
  local line
  line="$(run_script "$1" "$TMPD/resolve.sh" 2>/dev/null | tr -d '\r')" || { echo "CF_FAIL" >&2; return 1; }
  line="$(printf '%s\n' "$line" | sed -n 's/^CF_DIR=//p' | tail -1)"
  [[ -n "$line" ]] || { echo "CF_FAIL: no writable dir" >&2; return 1; }
  printf '%s' "$line"
}

do_one() { # ser [args...]
  local s="$1" dir; shift
  case "$CMD" in
    info)
      gen_info; run_script "$s" "$TMPD/info.sh"
      ;;
    bootstrap)
      "$ADB" -s "$s" root >/dev/null 2>&1 || true; sleep 1
      dir="$(resolve_dir "$s")" || exit 1
      echo "bootstrap: $s -> $dir"
      ;;
    shim)
      "$ADB" -s "$s" root >/dev/null 2>&1 || true; sleep 1
      dir="$(resolve_dir "$s")" || exit 1
      gen_shim
      "$ADB" -s "$s" shell "mkdir -p '$dir/bin'" >/dev/null
      "$ADB" -s "$s" push "$TMPD/curl-shim" "$dir/bin/curl" >/dev/null
      "$ADB" -s "$s" shell "chmod 0755 '$dir/bin/curl'"
      echo "shim: $s -> $dir/bin/curl (add to PATH: export PATH=$dir/bin:\$PATH)"
      ;;
    push)
      dir="$(resolve_dir "$s")" || exit 1
      local src="$1" name="${2:-}"
      [[ -e "$src" ]] || { echo "no such source: $src" >&2; exit 2; }
      [[ -n "$name" ]] || name="$(basename "$src")"
      if [[ -d "$src" ]]; then
        "$ADB" -s "$s" push "$src" "$dir/" >/dev/null
        echo "push: $s -> $dir/$(basename "$src")/ (dir)"
      else
        "$ADB" -s "$s" push "$src" "$dir/$name" >/dev/null
        local lsz rsz
        lsz="$(wc -c <"$src" | tr -d ' ')"
        rsz="$("$ADB" -s "$s" shell "wc -c < '$dir/$name'" 2>/dev/null | tr -d '\r ')"
        [[ "$lsz" = "$rsz" ]] || { echo "push size mismatch $lsz != $rsz" >&2; exit 3; }
        echo "push: $s -> $dir/$name ($rsz bytes)"
      fi
      ;;
    fetch)
      dir="$(resolve_dir "$s")" || exit 1
      local url="$1" name="${2:-}"
      [[ -n "$name" ]] || name="$(basename "${url%%\?*}")"
      # install shim first, then invoke it with URL passed via base64 (quoting-safe)
      gen_shim
      "$ADB" -s "$s" shell "mkdir -p '$dir/bin'" >/dev/null
      "$ADB" -s "$s" push "$TMPD/curl-shim" "$dir/bin/curl" >/dev/null
      "$ADB" -s "$s" shell "chmod 0755 '$dir/bin/curl'"
      local b64; b64="$(printf '%s' "$url" | base64 | tr -d '\n')"
      cat >"$TMPD/fetch.sh" <<EOS
#!/system/bin/sh
u="\$(echo '$b64' | base64 -d)"
exec "$dir/bin/curl" -fsSL -o "$dir/$name" "\$u"
EOS
      if run_script "$s" "$TMPD/fetch.sh"; then
        echo "fetch: $s -> $dir/$name"
      else
        echo "fetch failed on $s (see CURL_MISSING above); use: $0 -s $s push <local> $name" >&2
        exit 4
      fi
      ;;
    *) echo "unknown command: $CMD" >&2; usage 1;;
  esac
}

if [[ "$CMD" == "push" || "$CMD" == "fetch" ]]; then
  # args validated lazily per device; keep raw
  :
fi

if [[ $ALL -eq 1 ]]; then
  rc=0
  for s in "${DEVICES[@]}"; do "$ADB" connect "$s" >/dev/null 2>&1 || true; done
  for s in "${DEVICES[@]}"; do do_one "$s" "$@" || rc=$?; done
  exit "$rc"
else
  [[ -n "$SER" ]] || { echo "need -s SERIAL or --all" >&2; usage 1; }
  "$ADB" connect "$SER" >/dev/null 2>&1 || true
  do_one "$SER" "$@"
fi
