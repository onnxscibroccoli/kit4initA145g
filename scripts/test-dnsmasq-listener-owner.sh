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
  "$PREFIX_TEST/etc/tls" "$PREFIX_TEST/bin" \
  "$PROC_TEST/$DNSPID/fd" "$PROC_TEST/$MASQPID/fd" \
  "$PROC_TEST/net" "$PROC_TEST/sys/kernel/random" "$BIN_TEST"
: > "$DNSROOT/bin/linux-arm64/dnsproxy"
chmod 755 "$DNSROOT/bin/linux-arm64/dnsproxy"
printf 'test CA bundle\n' > "$CERT"
printf 'port=5353\nlisten-address=127.0.0.1\nserver=127.0.0.1#5354\n' > "$DNSROOT/dnsmasq.conf"
printf '127.0.0.1 localhost\n' > "$T/android-hosts"
printf '%s\n' \
  '  0: 0100007F:14EA 00000000:0000 07 00000000:00000000 00:00000000 00000000 10347 0 12345' \
  '  1: 0100007F:14E9 00000000:0000 07 00000000:00000000 00:00000000 00000000 10347 0 12346' \
  > "$PROC_TEST/net/udp"
printf 'test-boot-id\n' > "$PROC_TEST/sys/kernel/random/boot_id"

cat > "$BIN_TEST/dnsmasq" <<'DNSMASQ'
#!/bin/sh
case "${1:-}" in
  --test) echo 'dnsmasq config test passed'; exit 0 ;;
  --version) echo 'Dnsmasq version 2.90'; exit 0 ;;
esac
[ -z "${BROCCOLI_FAKE_DNSMASQ_LAUNCH_MARKER:-}" ] || : > "$BROCCOLI_FAKE_DNSMASQ_LAUNCH_MARKER"
exit 99
DNSMASQ
chmod 755 "$BIN_TEST/dnsmasq"
cp "$BIN_TEST/dnsmasq" "$PREFIX_TEST/bin/dnsmasq"

write_dnsproxy_process() {
  ln -sfn "$HOME_TEST/broccoli-dns/bin/linux-arm64/dnsproxy" "$PROC_TEST/$DNSPID/exe"
  printf '%s\0' \
    "$HOME_TEST/broccoli-dns/bin/linux-arm64/dnsproxy" \
    '-l' '127.0.0.1' '-p' '5354' \
    '-u' 'https://dns.google/dns-query' \
    '-u' 'https://cloudflare-dns.com/dns-query' \
    '--upstream-mode=parallel' \
    '-b' '8.8.8.8:53' '-b' '1.1.1.1:53' \
    '--cache' '--timeout=8s' '--verbose' \
    "--output=$HOME_TEST/broccoli-dns/logs/dnsproxy-doh.log" \
    > "$PROC_TEST/$DNSPID/cmdline"
  printf '%s\0' "SSL_CERT_FILE=$CERT" > "$PROC_TEST/$DNSPID/environ"
  printf 'Name:\tdnsproxy\nUid:\t10347\t10347\t10347\t10347\n' > "$PROC_TEST/$DNSPID/status"
  ln -sfn 'socket:[12345]' "$PROC_TEST/$DNSPID/fd/3"
}

write_dnsmasq_process() {
  ln -sfn "$PREFIX_TEST/bin/dnsmasq" "$PROC_TEST/$MASQPID/exe"
  printf 'Name:\tdnsmasq\nUid:\t10347\t10347\t10347\t10347\n' > "$PROC_TEST/$MASQPID/status"
  ln -sfn 'socket:[12346]' "$PROC_TEST/$MASQPID/fd/3"
  printf '%s\0' \
    "$PREFIX_TEST/bin/dnsmasq" \
    '--no-daemon' "--conf-file=$DNSROOT/dnsmasq.conf" \
    > "$PROC_TEST/$MASQPID/cmdline"
}
write_manual_dnsmasq_process() {
  ln -sfn "$BIN_TEST/dnsmasq" "$PROC_TEST/$MASQPID/exe"
  printf 'Name:\tdnsmasq\nUid:\t10347\t10347\t10347\t10347\n' > "$PROC_TEST/$MASQPID/status"
  ln -sfn 'socket:[12346]' "$PROC_TEST/$MASQPID/fd/3"
  printf '%s\0' \
    "$BIN_TEST/dnsmasq" \
    '--no-daemon' "--conf-file=$DNSROOT/dnsmasq.conf" \
    > "$PROC_TEST/$MASQPID/cmdline"
}
run_launcher() {
  HOME="$HOME_TEST" PREFIX="$PREFIX_TEST" \
    BROCCOLI_PROC_ROOT="$PROC_TEST" BROCCOLI_DNS_SERVICE_UID=10347 \
    BROCCOLI_DNSMASQ_BIN="$BIN_TEST/dnsmasq" \
    BROCCOLI_SYSTEM_HOSTS="$T/android-hosts" \
    BROCCOLI_BOOT_ID_FILE="$PROC_TEST/sys/kernel/random/boot_id" \
    BROCCOLI_FAKE_DNSMASQ_LAUNCH_MARKER="$T/daemon-launched" \
    PATH="$BIN_TEST:$PATH" \
    bash "$SCRIPT"
}

write_dnsproxy_process
write_dnsmasq_process
GOOD_OUTPUT="$(run_launcher)"
grep -Fq 'dnsmasq already listening with verified Broccoli config' <<< "$GOOD_OUTPUT"
grep -Fxq "$MASQPID" "$DNSROOT/run/dnsmasq.pid"
grep -Fxq 'test-boot-id' "$DNSROOT/run/dnsmasq.boot_id"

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
[ ! -e "$T/daemon-launched" ] || { echo 'FAIL: wrong-config listener caused a second daemon launch' >&2; exit 1; }

# Prefix-like config filenames and extra command arguments are not accepted.
write_dnsmasq_process
printf '%s\0' "$PREFIX_TEST/bin/dnsmasq" '--no-daemon' "--conf-file=$DNSROOT/dnsmasq.conf.bak" > "$PROC_TEST/$MASQPID/cmdline"
if run_launcher > "$T/config-prefix.out" 2>&1; then
  echo 'FAIL: config suffix was accepted' >&2; exit 1
fi
grep -Fq 'exact approved command/config' "$T/config-prefix.out"
write_dnsmasq_process
printf '%s\0' "$PREFIX_TEST/bin/dnsmasq" '--no-daemon' "--conf-file=$DNSROOT/dnsmasq.conf" '--server=8.8.8.8' > "$PROC_TEST/$MASQPID/cmdline"
if run_launcher > "$T/extra-arg.out" 2>&1; then
  echo 'FAIL: extra dnsmasq argument was accepted' >&2; exit 1
fi
grep -Fq 'exact approved command/config' "$T/extra-arg.out"

# Termux dnsmasq 2.51 is explicitly rejected by the runit installer.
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
cat > "$PREFIX_TEST/bin/dnsmasq" <<'DNSMASQ_EMPTY_VERSION'
#!/bin/sh
case "${1:-}" in
  --test) exit 0 ;;
  --version) exit 0 ;;
esac
exit 99
DNSMASQ_EMPTY_VERSION
chmod 755 "$PREFIX_TEST/bin/dnsmasq"
write_dnsmasq_process
if run_launcher > "$T/empty-version.out" 2>&1; then
  echo 'FAIL: empty Termux version was accepted' >&2; exit 1
fi
grep -Fq 'version cannot be verified' "$T/empty-version.out"
cat > "$PREFIX_TEST/bin/dnsmasq" <<'DNSMASQ_FAILED_VERSION'
#!/bin/sh
case "${1:-}" in
  --test) exit 0 ;;
  --version) exit 7 ;;
esac
exit 99
DNSMASQ_FAILED_VERSION
chmod 755 "$PREFIX_TEST/bin/dnsmasq"
write_dnsmasq_process
if run_launcher > "$T/failed-version.out" 2>&1; then
  echo 'FAIL: failed Termux version query was accepted' >&2; exit 1
fi
grep -Fq 'version cannot be verified' "$T/failed-version.out"
cp "$BIN_TEST/dnsmasq" "$PREFIX_TEST/bin/dnsmasq"

# An arbitrary executable with the same config is not an approved owner.
: > "$BIN_TEST/unapproved-dnsmasq"
ln -sfn "$BIN_TEST/unapproved-dnsmasq" "$PROC_TEST/$MASQPID/exe"
printf 'Name:\tdnsmasq\nUid:\t10347\t10347\t10347\t10347\n' > "$PROC_TEST/$MASQPID/status"
ln -sfn 'socket:[12346]' "$PROC_TEST/$MASQPID/fd/3"
printf '%s\0' '/tmp/unapproved/dnsmasq' '--no-daemon' "--conf-file=$DNSROOT/dnsmasq.conf" > "$PROC_TEST/$MASQPID/cmdline"
if run_launcher > "$T/wrong-binary.out" 2>&1; then
  echo 'FAIL: unapproved dnsmasq executable was reused' >&2
  exit 1
fi
grep -Fq 'executable is not an approved system or Termux binary' "$T/wrong-binary.out"

# An active socket owned by another UID must not be mistaken for an absent
# listener; the manual launcher must not start a competing resolver.
printf 'Name:\tdnsmasq\nUid:\t10000\t10000\t10000\t10000\n' > "$PROC_TEST/$MASQPID/status"
if run_launcher > "$T/unknown-owner.out" 2>&1; then
  echo 'FAIL: foreign UID port-5353 owner was ignored' >&2
  exit 1
fi
grep -Fq 'BROCCOLI_DNSMASQ_LISTENER_OWNER_UNKNOWN' "$T/unknown-owner.out"
[ ! -e "$T/daemon-launched" ] || { echo 'FAIL: unknown owner caused a second daemon launch' >&2; exit 1; }

# Simulate a reboot: port 5353 is free, but the old PID was recycled by this
# test process. The old boot ID must invalidate the PID file without signaling
# this still-running process; a fresh daemon attempt should follow.
awk '$2 != "0100007F:14E9" {print}' "$PROC_TEST/net/udp" > "$T/udp.no-dnsmasq"
mv "$T/udp.no-dnsmasq" "$PROC_TEST/net/udp"
REUSED_PID="$$"
mkdir -p "$PROC_TEST/$REUSED_PID"
printf 'Name:\ttermux-test\nUid:\t10347\t10347\t10347\t10347\n' > "$PROC_TEST/$REUSED_PID/status"
printf '%s\0' '/system/bin/sh' '-c' 'sleep 60' > "$PROC_TEST/$REUSED_PID/cmdline"
printf '%s\n' "$REUSED_PID" > "$DNSROOT/run/dnsmasq.pid"
printf 'old-boot-id\n' > "$DNSROOT/run/dnsmasq.boot_id"
if run_launcher > "$T/recycled-pid.out" 2>&1; then
  echo 'FAIL: fake daemon unexpectedly reported live listener' >&2; exit 1
fi
grep -Fq 'Discarding stale dnsmasq PID state from a previous boot' "$T/recycled-pid.out"
[ -e "$T/daemon-launched" ] || { echo 'FAIL: stale PID blocked fresh launch' >&2; exit 1; }
[ ! -e "$DNSROOT/run/dnsmasq.pid" ] || { echo 'FAIL: failed fresh launch retained PID state' >&2; exit 1; }
[ ! -e "$DNSROOT/run/dnsmasq.boot_id" ] || { echo 'FAIL: failed fresh launch retained boot state' >&2; exit 1; }
kill -0 "$REUSED_PID" 2>/dev/null || { echo 'FAIL: stale PID recovery signaled the unrelated process' >&2; exit 1; }

echo 'DNSMASQ_LISTENER_OWNER_GUARD_PASS'
