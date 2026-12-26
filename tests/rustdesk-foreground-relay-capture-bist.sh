#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
CAP="$ROOT/scripts/capture-rustdesk-foreground-relay-diag.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

bash -n "$CAP"
if grep -Eq '(^|[[:space:];|&])(apt|apt-get|dpkg|systemctl|pkill|kill)([[:space:]]|$)' "$CAP"; then
  echo "capture script invokes a mutating command" >&2
  exit 1
fi
grep -Fq 'CAPTURE_READY' "$CAP"
grep -Fq 'oom_score_adj' "$CAP"
grep -Fq 'model .* closed' "$CAP"
grep -Fq -- '-B 5' "$CAP"
echo "PASS static guards"

FIX="$TMP/fix"
mkdir -p "$FIX/procnet" "$FIX/proc/4242" "$FIX/bin" "$FIX/logs"
UUID="123e4567-e89b-12d3-a456-426614174000"
FAKE_ID9="123456789"
FAKE_ID10="1234567890"
FAKE_KEY="AbCdEfGhIjKlMnOpQrStUvWxYz0123456789+/abcd="
FAKE_PASS="SuperSecretPass99"

printf 'baseline hbbs\n' > "$FIX/logs/hbbs.log"
printf 'baseline hbbr\n' > "$FIX/logs/hbbr.log"
printf 'baseline host\n' > "$FIX/logs/host.log"
cp "$FIX/logs/hbbs.log" "$TMP/hbbs.before"
cp "$FIX/logs/hbbr.log" "$TMP/hbbr.before"
cp "$FIX/logs/host.log" "$TMP/host.before"

cat > "$FIX/procnet/tcp" <<'EOF'
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 0100007F:527D 0100007F:C001 01 00000000:00000000 00:00000000 00000000 10347        0 111 1
   1: 0100007F:527C 00000000:0000 0A 00000000:00000000 00:00000000 00000000 10143        0 112 1
EOF
cat > "$FIX/procnet/tcp6" <<'EOF'
  sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 00000000000000000000000001000000:527D 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000 10347        0 113 1
EOF
printf 'header\n' > "$FIX/procnet/udp"
printf 'header\n' > "$FIX/procnet/udp6"
printf 'Name:\tflutter_hbb\nUid:\t10347\t10347\t10347\t10347\n' > "$FIX/proc/4242/status"
printf '%s\n' '-900' > "$FIX/proc/4242/oom_score_adj"

cat > "$FIX/bin/cmd" <<'EOF'
#!/usr/bin/env bash
echo "package:com.carriez.flutter_hbb uid:10347"
EOF
cat > "$FIX/logcat.fixture" <<EOF
12-26 16:47:00.000  1000  1000 I ActivityManager: previous line one
12-26 16:47:00.100  1000  1000 I ActivityManager: previous line two
12-26 16:47:00.200  1000  1000 I ActivityManager: previous line three
12-26 16:47:00.300  1000  1000 I ActivityManager: previous line four
12-26 16:47:00.400  1000  1000 I ActivityManager: previous line five
12-26 16:47:00.500 10347 10347 I flutter : model PLACE_ID closed
12-26 16:47:00.600 10347 10347 I flutter : punch attempt peer id PLACE_ID
12-26 16:47:00.700 10347 10347 I flutter : request relay attempt uuid PLACE_UUID relay_server 127.0.0.1:21117
12-26 16:47:00.800 10347 10347 I flutter : relay requested from peer
12-26 16:47:00.900 10347 10347 I flutter : Failed to connect to relay server
12-26 16:47:01.000 10347 10347 I flutter : licence_key=PLACE_KEY
12-26 16:47:01.100 10347 10347 I flutter : password=PLACE_PASS
EOF
sed -i "s/PLACE_ID/$FAKE_ID9/g; s/PLACE_UUID/$UUID/g; s|PLACE_KEY|$FAKE_KEY|g; s/PLACE_PASS/$FAKE_PASS/g" "$FIX/logcat.fixture"
cat > "$FIX/bin/logcat" <<EOF
#!/usr/bin/env bash
cat "$FIX/logcat.fixture"
EOF
cat > "$FIX/bin/dumpsys" <<'EOF'
#!/usr/bin/env bash
echo "exit-info: reason=LOW_MEMORY"
EOF
chmod 755 "$FIX/bin"/*

(
  sleep 0.4
  printf 'Authentication failed invalid key id %s\n' "$FAKE_ID9" >> "$FIX/logs/hbbs.log"
  printf 'New relay request %s from 127.0.0.1:40000\n' "$UUID" >> "$FIX/logs/hbbr.log"
  printf 'create_relay requested uuid %s\n' "$UUID" >> "$FIX/logs/host.log"
  printf 'Failed to receive public key\n' >> "$FIX/logs/host.log"
  printf 'Handle intranet\n' >> "$FIX/logs/host.log"
) &
appender=$!

OUT="$TMP/report.txt"
set +e
PATH="$FIX/bin:$PATH" bash "$CAP" \
  --duration 2 --interval 0.4 --out "$OUT" \
  --package com.carriez.flutter_hbb \
  --hbbs-log "$FIX/logs/hbbs.log" \
  --hbbr-log "$FIX/logs/hbbr.log" \
  --host-log "$FIX/logs/host.log" \
  --proc-net-dir "$FIX/procnet" \
  --proc-dir "$FIX/proc" > "$TMP/stdout.txt" 2>&1
rc=$?
set -e
wait "$appender" || true

if [[ "$rc" -ne 0 || ! -s "$OUT" ]]; then
  echo "FAIL capture rc=$rc" >&2
  cat "$TMP/stdout.txt" >&2
  exit 1
fi
for needle in CAPTURE_READY 127.0.0.1:21117 uid=10347 oom_score_adj=-900 "$UUID" 'New relay request' 'create_relay requested' 'Failed to receive public key' 'Authentication failed' 'punch attempt' 'request relay attempt' 'relay requested from peer' 'Failed to connect to relay server' 'previous line five' LOW_MEMORY '[REDACTED_ID]' '[REDACTED_KEY]'; do
  if ! grep -Fq "$needle" "$OUT"; then
    echo "FAIL missing $needle" >&2
    cat "$OUT" >&2
    exit 1
  fi
done

for secret in "$FAKE_ID9" "$FAKE_ID10" "$FAKE_KEY" "$FAKE_PASS"; do
  if grep -Fq "$secret" "$OUT" || grep -Fq "$secret" "$TMP/stdout.txt"; then
    echo "FAIL secret leaked" >&2
    grep -Fn "$secret" "$OUT" "$TMP/stdout.txt" >&2 || true
    exit 1
  fi
done

cmp -n "$(wc -c < "$TMP/hbbs.before")" "$TMP/hbbs.before" "$FIX/logs/hbbs.log"
cmp -n "$(wc -c < "$TMP/hbbr.before")" "$TMP/hbbr.before" "$FIX/logs/hbbr.log"
cmp -n "$(wc -c < "$TMP/host.before")" "$TMP/host.before" "$FIX/logs/host.log"
echo "PASS capture"

run_cap() {
  local out="$1"
  shift
  PATH="$FIX/bin:$PATH" bash "$CAP" \
    --duration 1 --interval 0.3 --out "$out" \
    --package com.carriez.flutter_hbb \
    --hbbs-log "$FIX/logs/hbbs.log" \
    --hbbr-log "$FIX/logs/hbbr.log" \
    --host-log "$FIX/logs/host.log" \
    --proc-net-dir "$FIX/procnet" \
    --proc-dir "$FIX/proc" \
    --shared-prefs-dir "$FIX/shared_prefs" \
    --meminfo "$FIX/meminfo" \
    "$@"
}

mkdir -p "$FIX/shared_prefs"
printf 'MemTotal:       4000000 kB\nMemAvailable:   1200000 kB\nSwapTotal:      2000000 kB\nSwapFree:       1500000 kB\n' > "$FIX/meminfo"
PREFS_ID="1234567890"
printf '<map><string name="enc_id">%s</string></map>\n' "$PREFS_ID" > "$FIX/shared_prefs/FlutterSharedPreferences.xml"
ID17="1712345678"

chmod 000 "$FIX/procnet/tcp" "$FIX/procnet/tcp6" "$FIX/procnet/udp" "$FIX/procnet/udp6"
cat > "$FIX/bin/su" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod 755 "$FIX/bin/su"
OUT2="$TMP/unreadable.txt"
set +e
run_cap "$OUT2" --mock > "$TMP/unreadable.stdout" 2>&1
rc=$?
set -e
chmod 644 "$FIX/procnet/tcp" "$FIX/procnet/tcp6" "$FIX/procnet/udp" "$FIX/procnet/udp6"
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'sockets=UNREADABLE' "$OUT2" || grep -Fq 'sockets=none' "$OUT2"; then
  echo "FAIL unreadable proc net rc=$rc" >&2
  cat "$OUT2" >&2 || true
  exit 1
fi
echo "PASS unreadable proc net"

cat > "$FIX/bin/logcat" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
cat > "$FIX/bin/dumpsys" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod 755 "$FIX/bin/logcat" "$FIX/bin/dumpsys"
OUT3="$TMP/rootfail.txt"
set +e
run_cap "$OUT3" > "$TMP/rootfail.stdout" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Eq 'logcat=(UNAVAILABLE|PARTIAL_ACCESS)' "$OUT3" || ! grep -Eq 'exit-info=(UNAVAILABLE|PARTIAL_ACCESS)' "$OUT3"; then
  echo "FAIL root access markers rc=$rc" >&2
  cat "$OUT3" >&2 || true
  exit 1
fi
echo "PASS failed root access markers"

cat > "$FIX/bin/logcat" <<EOF
#!/usr/bin/env bash
cat "$FIX/logcat.fixture"
EOF
cat > "$FIX/bin/dumpsys" <<'EOF'
#!/usr/bin/env bash
echo "exit-info: reason=LOW_MEMORY"
EOF
chmod 755 "$FIX/bin/logcat" "$FIX/bin/dumpsys"

cat > "$FIX/bin/sleep" <<'EOF'
#!/usr/bin/env bash
/bin/sleep 1.2
EOF
chmod 755 "$FIX/bin/sleep"
OUT4="$TMP/gap.txt"
set +e
run_cap "$OUT4" --duration 2 --interval 0.2 > "$TMP/gap.stdout" 2>&1
rc=$?
set -e
rm -f "$FIX/bin/sleep"
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'SAMPLE_GAP_WARNING' "$OUT4" || ! grep -Fq 'gap_ms=' "$OUT4"; then
  echo "FAIL sample gap rc=$rc" >&2
  cat "$OUT4" >&2 || true
  exit 1
fi
echo "PASS sample gap"

printf 'standalone %s and prefs peer\n' "$ID17" >> "$FIX/logs/hbbs.log"
printf 'saved id %s\n' "$PREFS_ID" >> "$FIX/logcat.fixture"
OUT5="$TMP/redact.txt"
set +e
run_cap "$OUT5" --duration 1 > "$TMP/redact.stdout" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]]; then
  echo "FAIL redaction run rc=$rc" >&2
  cat "$TMP/redact.stdout" >&2
  exit 1
fi
for secret in "$ID17" "$PREFS_ID"; do
  if grep -Fq "$secret" "$OUT5" || grep -Fq "$secret" "$TMP/redact.stdout"; then
    echo "FAIL id leaked" >&2
    grep -Fn "$secret" "$OUT5" "$TMP/redact.stdout" >&2 || true
    exit 1
  fi
done
grep -Fq 'SHARED_PREFS_SCAN=OK' "$OUT5"
echo "PASS 17-prefix and shared_prefs redaction"

OUT6="$TMP/detach.txt"
set +e
detach_out="$(PATH="$FIX/bin:$PATH" bash "$CAP" --detach --duration 1 --interval 0.3 --out "$OUT6" \
  --package com.carriez.flutter_hbb \
  --hbbs-log "$FIX/logs/hbbs.log" --hbbr-log "$FIX/logs/hbbr.log" --host-log "$FIX/logs/host.log" \
  --proc-net-dir "$FIX/procnet" --proc-dir "$FIX/proc" --shared-prefs-dir "$FIX/shared_prefs" --meminfo "$FIX/meminfo" 2>&1)"
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'CAPTURE_DETACHED_PID=' <<< "$detach_out" || ! grep -Fq "CAPTURE_REPORT=$OUT6" <<< "$detach_out" || ! grep -Fq "CAPTURE_DONE_MARKER=$OUT6.done" <<< "$detach_out"; then
  echo "FAIL detach launch rc=$rc" >&2
  printf '%s\n' "$detach_out" >&2
  exit 1
fi
for _ in $(seq 1 40); do
  [[ -f "$OUT6.done" ]] && break
  /bin/sleep 0.25
done
if [[ ! -s "$OUT6" || ! -f "$OUT6.done" ]] || ! grep -Fq 'CAPTURE_DONE' "$OUT6"; then
  echo "FAIL detach completion" >&2
  cat "$OUT6" >&2 || true
  exit 1
fi
echo "PASS detach"

for needle in 'ALWAYS_USE_RELAY=' '=== MEMORY START ===' '=== MEMORY END ===' 'MemAvailable_kB=1200000' 'SwapFree_kB=1500000' 'MemTotal_kB=4000000' 'SwapTotal_kB=2000000'; do
  if ! grep -Fq "$needle" "$OUT5"; then
    echo "FAIL missing $needle" >&2
    cat "$OUT5" >&2
    exit 1
  fi
done
echo "PASS relay and memory sections"


# fake su root path, without --mock
rm -f "$FIX/bin/su"
cat > "$FIX/bin/su" <<'EOF'
#!/usr/bin/env bash
printf 'SU' >> "$SU_LOG"
for a in "$@"; do printf ' <%s>' "$a" >> "$SU_LOG"; done
printf '\n' >> "$SU_LOG"
if [[ "${1:-}" == "-M" && "${2:-}" == "-c" ]]; then
  shift 2
  if [[ "$1" == "id -u" ]]; then
    echo 0
    exit 0
  fi
  exec /bin/sh -c "$1"
fi
exit 1
EOF
chmod 755 "$FIX/bin/su"
export SU_LOG="$TMP/su.log"
: > "$SU_LOG"
mkdir -p "$FIX/proc/4242"
python3 - "$FIX/proc/4242/environ" <<'PY'
import sys
open(sys.argv[1], "wb").write(b"PATH=/bin\0ALWAYS_USE_RELAY=Y\0HOME=/root\0")
PY
cat > "$FIX/bin/logcat" <<EOF
#!/usr/bin/env bash
printf 'ARGC=%s\n' "\$#" > "$FIX/logcat.args"
for a in "\$@"; do printf 'ARG:%s\n' "\$a" >> "$FIX/logcat.args"; done
cat "$FIX/logcat.fixture"
EOF
chmod 755 "$FIX/bin/logcat"
unset ALWAYS_USE_RELAY || true
OUT7="$TMP/rootpath.txt"
set +e
PATH="$FIX/bin:$PATH" bash "$CAP" \
  --duration 1 --interval 0.3 --out "$OUT7" \
  --package com.carriez.flutter_hbb \
  --hbbs-log "$FIX/logs/hbbs.log" \
  --hbbr-log "$FIX/logs/hbbr.log" \
  --host-log "$FIX/logs/host.log" \
  --proc-net-dir "$FIX/procnet" \
  --proc-dir "$FIX/proc" \
  --shared-prefs-dir "$FIX/shared_prefs" \
  --meminfo "$FIX/meminfo" > "$TMP/rootpath.stdout" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]]; then
  echo "FAIL root path rc=$rc" >&2
  cat "$TMP/rootpath.stdout" >&2
  exit 1
fi
for needle in 'LOGCAT_ACCESS=root' 'DUMPSYS_ACCESS=root' 'PROC_ACCESS=root' 'SOCKETS_ACCESS=root' 'RELAY_ACCESS=root' 'ALWAYS_USE_RELAY=Y' 'oom_score_adj=-900'; do
  if ! grep -Fq "$needle" "$OUT7"; then
    echo "FAIL root path missing $needle" >&2
    cat "$OUT7" >&2
    echo '--- su log ---' >&2
    cat "$SU_LOG" >&2 || true
    exit 1
  fi
done
if ! grep -Fq 'SU <-M> <-c>' "$SU_LOG"; then
  echo "FAIL fake su was not used" >&2
  cat "$SU_LOG" >&2
  exit 1
fi
if ! grep -Eq "^ARG:[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\.000$" "$FIX/logcat.args"; then
  echo "FAIL multi-word -T argument was split" >&2
  cat "$FIX/logcat.args" >&2
  cat "$SU_LOG" >&2
  exit 1
fi
if ! grep -Fq 'ARG:-T' "$FIX/logcat.args"; then
  echo "FAIL missing -T" >&2
  cat "$FIX/logcat.args" >&2
  exit 1
fi
echo "PASS fake su root access and argument quoting"

# unreadable relay environ -> UNKNOWN
rm -f "$FIX/proc/4242/environ"
OUT8="$TMP/relay-unknown.txt"
set +e
PATH="$FIX/bin:$PATH" bash "$CAP" \
  --duration 1 --interval 0.3 --out "$OUT8" \
  --package com.carriez.flutter_hbb \
  --hbbs-log "$FIX/logs/hbbs.log" \
  --hbbr-log "$FIX/logs/hbbr.log" \
  --host-log "$FIX/logs/host.log" \
  --proc-net-dir "$FIX/procnet" \
  --proc-dir "$FIX/proc" \
  --shared-prefs-dir "$FIX/shared_prefs" \
  --meminfo "$FIX/meminfo" > "$TMP/relay-unknown.stdout" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'ALWAYS_USE_RELAY=UNKNOWN' "$OUT8"; then
  echo "FAIL relay unknown rc=$rc" >&2
  cat "$OUT8" >&2 || true
  exit 1
fi
echo "PASS relay UNKNOWN when unreadable"

# detach ready marker
OUT9="$TMP/detach-ready.txt"
rm -f "$OUT9" "$OUT9.ready" "$OUT9.done"
set +e
detach_out="$(PATH="$FIX/bin:$PATH" bash "$CAP" --detach --duration 1 --interval 0.3 --out "$OUT9" \
  --package com.carriez.flutter_hbb \
  --hbbs-log "$FIX/logs/hbbs.log" --hbbr-log "$FIX/logs/hbbr.log" --host-log "$FIX/logs/host.log" \
  --proc-net-dir "$FIX/procnet" --proc-dir "$FIX/proc" --shared-prefs-dir "$FIX/shared_prefs" --meminfo "$FIX/meminfo" 2>&1)"
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq "READY_MARKER=$OUT9.ready" <<< "$detach_out"; then
  echo "FAIL detach ready launch rc=$rc" >&2
  printf '%s\n' "$detach_out" >&2
  exit 1
fi
seen_ready=0
for _ in $(seq 1 40); do
  if [[ -f "$OUT9.ready" ]]; then seen_ready=1; fi
  [[ -f "$OUT9.done" ]] && break
  /bin/sleep 0.25
done
if [[ "$seen_ready" -ne 1 || ! -f "$OUT9.ready" || ! -f "$OUT9.done" ]]; then
  echo "FAIL ready marker" >&2
  printf '%s\n' "$detach_out" >&2
  exit 1
fi
if [[ "$OUT9.ready" -nt "$OUT9.done" ]]; then
  echo "FAIL ready marker written after done marker" >&2
  exit 1
fi
echo "PASS detach ready marker"

echo "RUSTDESK_FOREGROUND_RELAY_CAPTURE_BIST=PASS"
