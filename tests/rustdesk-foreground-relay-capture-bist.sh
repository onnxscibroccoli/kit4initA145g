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
FAKE_ID9="391559704"
FAKE_ID10="2656321750"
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
echo "RUSTDESK_FOREGROUND_RELAY_CAPTURE_BIST=PASS"
