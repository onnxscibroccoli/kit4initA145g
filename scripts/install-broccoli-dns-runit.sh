#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME_TERMUX="${HOME:-/data/data/com.termux/files/home}"
ROOT="$HOME_TERMUX/broccoli-dns"
SERVICE_ROOT="$PREFIX/var/service"
DNSPROXY_SERVICE="$SERVICE_ROOT/broccoli-dnsproxy"
DNSMASQ_SERVICE="$SERVICE_ROOT/broccoli-dnsmasq"
DNSPROXY_BIN="$ROOT/bin/linux-arm64/dnsproxy"
DNSMASQ_BIN="$PREFIX/bin/dnsmasq"
CERT="$PREFIX/etc/tls/cert.pem"
TS="$(date -u +%Y%m%dT%H%M%SZ)"

fail() { echo "BROCCOLI_DNS_RUNIT_INSTALL=FAIL reason=$*" >&2; exit 1; }

[ -d "$SERVICE_ROOT" ] || fail "Termux runit service root missing: $SERVICE_ROOT"
[ -x "$DNSPROXY_BIN" ] || fail "dnsproxy binary missing: $DNSPROXY_BIN"
[ -x "$DNSMASQ_BIN" ] || fail "Termux dnsmasq missing: $DNSMASQ_BIN"
[ -r "$CERT" ] || fail "TLS CA bundle missing: $CERT"
[ -r "$ROOT/dnsmasq.conf" ] || fail "dnsmasq config missing"
DNSMASQ_VERSION="$("$DNSMASQ_BIN" --version 2>/dev/null | sed -n '1p')"
case "$DNSMASQ_VERSION" in
  *"2.51"*) fail "refusing known-busy-loop Android dnsmasq 2.51" ;;
esac
"$DNSMASQ_BIN" --test --conf-file="$ROOT/dnsmasq.conf" >/dev/null || fail "Termux dnsmasq config validation failed"

mkdir -p "$ROOT/run" "$ROOT/logs" "$DNSPROXY_SERVICE" "$DNSMASQ_SERVICE"

backup_run() {
  local path="$1"
  if [ -f "$path" ]; then
    cp -p "$path" "$path.pre-runit-$TS"
    echo "BACKUP=$path.pre-runit-$TS"
  fi
}

backup_run "$DNSPROXY_SERVICE/run"
backup_run "$DNSMASQ_SERVICE/run"

cat > "$DNSPROXY_SERVICE/run" <<'RUN_DNSPROXY'
#!/data/data/com.termux/files/usr/bin/sh
set -eu
HOME=/data/data/com.termux/files/home
PREFIX=/data/data/com.termux/files/usr
ROOT="$HOME/broccoli-dns"
AUTH="$ROOT/run/authorized_boot_id"
LOG="$ROOT/logs/dnsproxy-runit.log"
mkdir -p "$ROOT/run" "$ROOT/logs"
while :; do
  BOOT_ID="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)"
  AUTH_ID="$(cat "$AUTH" 2>/dev/null || true)"
  [ -n "$BOOT_ID" ] && [ "$AUTH_ID" = "$BOOT_ID" ] && break
  sleep 2
done
exec >> "$LOG" 2>&1
echo "BROCCOLI_DNSPROXY_START boot_id=$BOOT_ID pid=$$"
export SSL_CERT_FILE="$PREFIX/etc/tls/cert.pem"
export LD_LIBRARY_PATH="$PREFIX/lib"
exec "$ROOT/bin/linux-arm64/dnsproxy" -l 127.0.0.1 -p 5354 -u https://dns.google/dns-query -u https://cloudflare-dns.com/dns-query --upstream-mode=parallel -b 8.8.8.8:53 -b 1.1.1.1:53 --cache --timeout=8s --verbose --output="$ROOT/logs/dnsproxy-doh.log"
RUN_DNSPROXY

cat > "$DNSMASQ_SERVICE/run" <<'RUN_DNSMASQ'
#!/data/data/com.termux/files/usr/bin/sh
set -eu
HOME=/data/data/com.termux/files/home
PREFIX=/data/data/com.termux/files/usr
ROOT="$HOME/broccoli-dns"
AUTH="$ROOT/run/authorized_boot_id"
LOG="$ROOT/logs/dnsmasq-runit.log"
mkdir -p "$ROOT/run" "$ROOT/logs"
while :; do
  BOOT_ID="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)"
  AUTH_ID="$(cat "$AUTH" 2>/dev/null || true)"
  [ -n "$BOOT_ID" ] && [ "$AUTH_ID" = "$BOOT_ID" ] && break
  sleep 2
done
# Do not start the filtering forwarder until the certificate-verified DoH proxy is listening.
while ! grep -Fq '0100007F:14EA' /proc/net/udp 2>/dev/null; do sleep 1; done
exec >> "$LOG" 2>&1
echo "BROCCOLI_DNSMASQ_START boot_id=$BOOT_ID pid=$$"
export LD_LIBRARY_PATH="$PREFIX/lib"
exec "$PREFIX/bin/dnsmasq" --no-daemon --conf-file="$ROOT/dnsmasq.conf"
RUN_DNSMASQ

chmod 755 "$DNSPROXY_SERVICE/run" "$DNSMASQ_SERVICE/run"
bash -n "$DNSPROXY_SERVICE/run"
bash -n "$DNSMASQ_SERVICE/run"

echo "BROCCOLI_DNS_RUNIT_INSTALLED dnsproxy=$DNSPROXY_SERVICE dnsmasq=$DNSMASQ_SERVICE version=$DNSMASQ_VERSION"
echo "BOOT_GATE=$ROOT/run/authorized_boot_id (must equal current kernel boot_id)"
echo "SERVICES_WAIT_FOR_MANUAL_INIT=YES"
