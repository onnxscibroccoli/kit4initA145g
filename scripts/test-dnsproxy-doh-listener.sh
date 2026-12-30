#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/start-dnsproxy.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

HOME_TEST="$T/home"
PREFIX_TEST="$T/prefix"
PROC_TEST="$T/proc"
BIN_TEST="$T/bin"
PID_TEST=4242
CERT="$PREFIX_TEST/etc/tls/cert.pem"

mkdir -p "$HOME_TEST/broccoli-dns/bin/linux-arm64" \
  "$PREFIX_TEST/etc/tls" "$PROC_TEST/$PID_TEST" "$BIN_TEST"
: > "$HOME_TEST/broccoli-dns/bin/linux-arm64/dnsproxy"
chmod 755 "$HOME_TEST/broccoli-dns/bin/linux-arm64/dnsproxy"
printf 'test CA bundle\n' > "$CERT"

cat > "$BIN_TEST/netstat" <<'NETSTAT'
#!/bin/sh
printf '%s\n' 'tcp 0 0 127.0.0.1:5354 0.0.0.0:* LISTEN 4242/dnsproxy'
NETSTAT
chmod 755 "$BIN_TEST/netstat"

write_doh_process() {
  printf '%s\0' \
    '/data/data/com.termux/files/usr/bin/dnsproxy' \
    '-l' '127.0.0.1' '-p' '5354' \
    '-u' 'https://dns.google/dns-query' \
    '-u' 'https://cloudflare-dns.com/dns-query' \
    '--upstream-mode=parallel' \
    > "$PROC_TEST/$PID_TEST/cmdline"
  printf '%s\0' "SSL_CERT_FILE=$CERT" > "$PROC_TEST/$PID_TEST/environ"
}
run_launcher() {
  HOME="$HOME_TEST" PREFIX="$PREFIX_TEST" \
    BROCCOLI_PROC_ROOT="$PROC_TEST" PATH="$BIN_TEST:$PATH" \
    bash "$SCRIPT"
}

write_doh_process
GOOD_OUTPUT="$(run_launcher)"
grep -Fq 'verified parallel DoH' <<< "$GOOD_OUTPUT"
grep -Fq "pid=$PID_TEST" <<< "$GOOD_OUTPUT"

# An old DoT daemon on the same port must not be accepted as healthy and must
# not be killed/restarted by this guard.
printf '%s\0' \
  '/data/data/com.termux/files/usr/bin/dnsproxy' \
  '-l' '127.0.0.1' '-p' '5354' \
  '-u' 'tls://dns.google' \
  > "$PROC_TEST/$PID_TEST/cmdline"
if run_launcher > "$T/old-dot.out" 2>&1; then
  echo 'FAIL: old DoT listener was accepted as a healthy DoH resolver' >&2
  exit 1
fi
grep -Fq 'BROCCOLI_DOH_LISTENER_MISMATCH' "$T/old-dot.out"
grep -Fq 'missing required DoH argument' "$T/old-dot.out"

# A DoH command line without the expected CA bundle is also rejected.
write_doh_process
printf '%s\0' 'SSL_CERT_FILE=/wrong/ca.pem' > "$PROC_TEST/$PID_TEST/environ"
if run_launcher > "$T/wrong-ca.out" 2>&1; then
  echo 'FAIL: listener without the configured CA bundle was accepted' >&2
  exit 1
fi
grep -Fq 'BROCCOLI_DOH_LISTENER_MISMATCH' "$T/wrong-ca.out"
grep -Fq 'not using the configured Termux CA bundle' "$T/wrong-ca.out"

echo 'DNSPROXY_DOH_LISTENER_GUARD_PASS'
