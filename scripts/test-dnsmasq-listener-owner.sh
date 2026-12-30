#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/start-dnsmasq.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

HOME_TEST="$T/home"
PREFIX_TEST="$T/prefix"
PROC_TEST="$T/proc"
BIN_TEST="$T/bin"
DNSPID=4242
MASQPID=4243
CERT="$PREFIX_TEST/etc/tls/cert.pem"
DNSROOT="$HOME_TEST/broccoli-dns"

mkdir -p "$DNSROOT/bin/linux-arm64" "$DNSROOT/run" "$DNSROOT/logs" \
  "$PREFIX_TEST/etc/tls" "$PREFIX_TEST/bin" "$PROC_TEST/$DNSPID" "$PROC_TEST/$MASQPID" \
  "$PROC_TEST/net" "$BIN_TEST"
: > "$DNSROOT/bin/linux-arm64/dnsproxy"
chmod 755 "$DNSROOT/bin/linux-arm64/dnsproxy"
printf 'test CA bundle\n' > "$CERT"
printf 'port=5353\nlisten-address=127.0.0.1\nserver=127.0.0.1#5354\n' > "$DNSROOT/dnsmasq.conf"
printf '127.0.0.1 localhost\n' > "$T/android-hosts"
printf '%s\n' '0100007F:14EA' '0100007F:14E9' > "$PROC_TEST/net/udp"

cat > "$BIN_TEST/netstat" <<'NETSTAT'
#!/bin/sh
printf '%s\n' \
  'tcp 0 0 127.0.0.1:5354 0.0.0.0:* LISTEN 4242/dnsproxy' \
  'tcp 0 0 127.0.0.1:5353 0.0.0.0:* LISTEN 4243/dnsmasq'
NETSTAT
chmod 755 "$BIN_TEST/netstat"

cat > "$BIN_TEST/dnsmasq" <<'DNSMASQ'
#!/bin/sh
case "${1:-}" in
  --test) echo 'dnsmasq config test passed'; exit 0 ;;
  --version) echo 'Dnsmasq version 2.90'; exit 0 ;;
esac
echo 'FAIL: attempted to start a second dnsmasq' >&2
exit 99
DNSMASQ
chmod 755 "$BIN_TEST/dnsmasq"
cp "$BIN_TEST/dnsmasq" "$PREFIX_TEST/bin/dnsmasq"

printf '%s\0' \
  '/data/data/com.termux/files/usr/bin/dnsproxy' \
  '-l' '127.0.0.1' '-p' '5354' \
  '-u' 'https://dns.google/dns-query' \
  '-u' 'https://cloudflare-dns.com/dns-query' \
  '--upstream-mode=parallel' \
  > "$PROC_TEST/$DNSPID/cmdline"
printf '%s\0' "SSL_CERT_FILE=$CERT" > "$PROC_TEST/$DNSPID/environ"

write_dnsmasq_process() {
  ln -sfn "$PREFIX_TEST/bin/dnsmasq" "$PROC_TEST/$MASQPID/exe"
  printf '%s\0' \
    "$PREFIX_TEST/bin/dnsmasq" \
    '--no-daemon' "--conf-file=$DNSROOT/dnsmasq.conf" \
    > "$PROC_TEST/$MASQPID/cmdline"
}
write_manual_dnsmasq_process() {
  ln -sfn "$BIN_TEST/dnsmasq" "$PROC_TEST/$MASQPID/exe"
  printf '%s\0' \
    "$BIN_TEST/dnsmasq" \
    '--no-daemon' "--conf-file=$DNSROOT/dnsmasq.conf" \
    > "$PROC_TEST/$MASQPID/cmdline"
}
run_launcher() {
  HOME="$HOME_TEST" PREFIX="$PREFIX_TEST" \
    BROCCOLI_PROC_ROOT="$PROC_TEST" \
    BROCCOLI_DNSMASQ_BIN="$BIN_TEST/dnsmasq" \
    BROCCOLI_SYSTEM_HOSTS="$T/android-hosts" \
    PATH="$BIN_TEST:$PATH" \
    bash "$SCRIPT"
}

write_dnsmasq_process
GOOD_OUTPUT="$(run_launcher)"
grep -Fq 'dnsmasq already listening with verified Broccoli config' <<< "$GOOD_OUTPUT"
grep -Fxq "$MASQPID" "$DNSROOT/run/dnsmasq.pid"

# The manual Android system dnsmasq binary is an allowed owner too.
write_manual_dnsmasq_process
GOOD_SYSTEM_OUTPUT="$(run_launcher)"
grep -Fq 'dnsmasq already listening with verified Broccoli config' <<< "$GOOD_SYSTEM_OUTPUT"

# A process on 5353 using another config must not be accepted or replaced.
printf '%s\0' \
  "$PREFIX_TEST/bin/dnsmasq" \
  '--no-daemon' "--conf-file=$DNSROOT/unapproved.conf" \
  > "$PROC_TEST/$MASQPID/cmdline"
if run_launcher > "$T/wrong-config.out" 2>&1; then
  echo 'FAIL: dnsmasq with an unapproved config was accepted' >&2
  exit 1
fi
grep -Fq 'BROCCOLI_DNSMASQ_LISTENER_MISMATCH' "$T/wrong-config.out"

# Termux dnsmasq 2.51 is explicitly rejected by the runit installer; a
# pre-existing 2.51 service must not be reused by the manual path either.
cat > "$PREFIX_TEST/bin/dnsmasq" <<'DNSMASQ_251'
#!/bin/sh
case "${1:-}" in
  --test) echo 'dnsmasq config test passed'; exit 0 ;;
  --version) echo 'Dnsmasq version 2.51'; exit 0 ;;
esac
exit 99
DNSMASQ_251
chmod 755 "$PREFIX_TEST/bin/dnsmasq"
write_dnsmasq_process
if run_launcher > "$T/termux-251.out" 2>&1; then
  echo 'FAIL: known-busy-loop Termux dnsmasq 2.51 was reused' >&2
  exit 1
fi
grep -Fq 'known-busy-loop Termux dnsmasq 2.51' "$T/termux-251.out"
cp "$BIN_TEST/dnsmasq" "$PREFIX_TEST/bin/dnsmasq"

# An arbitrary executable with the same config is not an approved owner.
: > "$BIN_TEST/unapproved-dnsmasq"
ln -sfn "$BIN_TEST/unapproved-dnsmasq" "$PROC_TEST/$MASQPID/exe"
printf '%s\0' '/tmp/unapproved/dnsmasq' '--no-daemon' "--conf-file=$DNSROOT/dnsmasq.conf" > "$PROC_TEST/$MASQPID/cmdline"
if run_launcher > "$T/wrong-binary.out" 2>&1; then
  echo 'FAIL: unapproved dnsmasq executable was reused' >&2
  exit 1
fi
grep -Fq 'executable is not an approved system or Termux binary' "$T/wrong-binary.out"

write_dnsmasq_process
if grep -Fq 'FAIL: attempted to start a second dnsmasq' "$T/wrong-config.out"; then
  echo 'FAIL: mismatched dnsmasq was followed by a second launch' >&2
  exit 1
fi

# If UDP port 5353 is occupied but netstat cannot identify its owner, fail
# closed rather than creating a competing resolver.
cat > "$BIN_TEST/netstat" <<'NETSTAT_UNKNOWN'
#!/bin/sh
printf '%s\n' \
  'tcp 0 0 127.0.0.1:5354 0.0.0.0:* LISTEN 4242/dnsproxy' \
  'udp 0 0 127.0.0.1:5353 0.0.0.0:* -'
NETSTAT_UNKNOWN
if run_launcher > "$T/unknown-owner.out" 2>&1; then
  echo 'FAIL: unknown port-5353 owner was accepted' >&2
  exit 1
fi
grep -Fq 'BROCCOLI_DNSMASQ_LISTENER_OWNER_UNKNOWN' "$T/unknown-owner.out"

echo 'DNSMASQ_LISTENER_OWNER_GUARD_PASS'
