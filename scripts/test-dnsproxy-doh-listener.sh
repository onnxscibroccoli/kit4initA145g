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
  "$PREFIX_TEST/etc/tls" "$PROC_TEST/$PID_TEST/fd" "$PROC_TEST/net" "$BIN_TEST"
: > "$HOME_TEST/broccoli-dns/bin/linux-arm64/dnsproxy"
chmod 755 "$HOME_TEST/broccoli-dns/bin/linux-arm64/dnsproxy"
: > "$BIN_TEST/unapproved-dnsproxy"
chmod 755 "$BIN_TEST/unapproved-dnsproxy"
printf 'test CA bundle\n' > "$CERT"
printf '  0: 0100007F:14EA 00000000:0000 07 00000000:00000000 00:00000000 00000000 10347 0 12345\n' > "$PROC_TEST/net/udp"

write_doh_process() {
  ln -sfn "$HOME_TEST/broccoli-dns/bin/linux-arm64/dnsproxy" "$PROC_TEST/$PID_TEST/exe"
  printf '%s\0' \
    "$HOME_TEST/broccoli-dns/bin/linux-arm64/dnsproxy" \
    '-l' '127.0.0.1' '-p' '5354' \
    '-u' 'https://dns.google/dns-query' \
    '-u' 'https://cloudflare-dns.com/dns-query' \
    '--upstream-mode=parallel' \
    '-b' '8.8.8.8:53' '-b' '1.1.1.1:53' \
    '--cache' '--timeout=8s' '--verbose' \
    "--output=$HOME_TEST/broccoli-dns/logs/dnsproxy-doh.log" \
    > "$PROC_TEST/$PID_TEST/cmdline"
  printf '%s\0' "SSL_CERT_FILE=$CERT" > "$PROC_TEST/$PID_TEST/environ"
  printf 'Name:\tdnsproxy\nUid:\t10347\t10347\t10347\t10347\n' > "$PROC_TEST/$PID_TEST/status"
  ln -sfn 'socket:[12345]' "$PROC_TEST/$PID_TEST/fd/3"
}
run_launcher() {
  HOME="$HOME_TEST" PREFIX="$PREFIX_TEST" \
    BROCCOLI_PROC_ROOT="$PROC_TEST" BROCCOLI_DNS_SERVICE_UID=10347 PATH="$BIN_TEST:$PATH" \
    bash "$SCRIPT"
}

write_doh_process
GOOD_OUTPUT="$(run_launcher)"
grep -Fq 'verified parallel DoH' <<< "$GOOD_OUTPUT"
grep -Fq "pid=$PID_TEST" <<< "$GOOD_OUTPUT"

# An old DoT daemon on the same port must not be accepted as healthy and must
# not be killed/restarted by this guard.
printf '%s\0' \
  "$HOME_TEST/broccoli-dns/bin/linux-arm64/dnsproxy" \
  '-l' '127.0.0.1' '-p' '5354' \
  '-u' 'tls://dns.google' \
  > "$PROC_TEST/$PID_TEST/cmdline"
if run_launcher > "$T/old-dot.out" 2>&1; then
  echo 'FAIL: old DoT listener was accepted as a healthy DoH resolver' >&2
  exit 1
fi
grep -Fq 'BROCCOLI_DOH_LISTENER_MISMATCH' "$T/old-dot.out"
grep -Fq 'argv length does not match the approved DoH invocation' "$T/old-dot.out"

# A DoH command line without the expected CA bundle is also rejected.
write_doh_process
printf '%s\0' 'SSL_CERT_FILE=/wrong/ca.pem' > "$PROC_TEST/$PID_TEST/environ"
if run_launcher > "$T/wrong-ca.out" 2>&1; then
  echo 'FAIL: listener without the configured CA bundle was accepted' >&2
  exit 1
fi
grep -Fq 'BROCCOLI_DOH_LISTENER_MISMATCH' "$T/wrong-ca.out"
grep -Fq 'not using the configured Termux CA bundle' "$T/wrong-ca.out"

# Extra argv is rejected even when both DoH URLs and CA remain correct.
write_doh_process
printf '%s\0' "$HOME_TEST/broccoli-dns/bin/linux-arm64/dnsproxy" \
  '-l' '127.0.0.1' '-p' '5354' \
  '-u' 'https://dns.google/dns-query' \
  '-u' 'https://cloudflare-dns.com/dns-query' \
  '--upstream-mode=parallel' \
  '-b' '8.8.8.8:53' '-b' '1.1.1.1:53' \
  '--cache' '--timeout=8s' '--verbose' \
  "--output=$HOME_TEST/broccoli-dns/logs/dnsproxy-doh.log" '--insecure' \
  > "$PROC_TEST/$PID_TEST/cmdline"
if run_launcher > "$T/extra-arg.out" 2>&1; then
  echo 'FAIL: extra insecure DNSProxy argument was accepted' >&2; exit 1
fi
grep -Fq 'argv length does not match the approved DoH invocation' "$T/extra-arg.out"

# Correct arguments with a different process image are rejected.
write_doh_process
ln -sfn "$BIN_TEST/unapproved-dnsproxy" "$PROC_TEST/$PID_TEST/exe"
if run_launcher > "$T/wrong-exe.out" 2>&1; then
  echo 'FAIL: unapproved DNSProxy executable image was accepted' >&2; exit 1
fi
grep -Fq 'executable image does not match' "$T/wrong-exe.out"

# An active socket whose process is outside the service UID must fail closed.
printf 'Name:\tdnsproxy\nUid:\t10000\t10000\t10000\t10000\n' > "$PROC_TEST/$PID_TEST/status"
if run_launcher > "$T/unknown-owner.out" 2>&1; then
  echo 'FAIL: inaccessible socket owner was treated as no listener' >&2
  exit 1
fi
grep -Fq 'BROCCOLI_DOH_LISTENER_OWNER_UNKNOWN' "$T/unknown-owner.out"

echo 'DNSPROXY_DOH_LISTENER_GUARD_PASS'
