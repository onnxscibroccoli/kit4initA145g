#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/find-udp-listener-pid.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
PROC="$T/proc"
mkdir -p "$PROC/net"
: > "$PROC/net/udp"

# No row is a normal "not listening" result, distinct from unknown ownership.
set +e
BROCCOLI_PROC_ROOT="$PROC" bash "$SCRIPT" 0100007F:14E9 10347 >/dev/null 2>&1
RC=$?
set -e
[ "$RC" -eq 1 ] || { echo "FAIL: absent listener returned $RC, expected 1" >&2; exit 1; }

make_process() {
  local pid="$1" uid="$2" inode="$3"
  mkdir -p "$PROC/$pid/fd"
  printf 'Name:\tdnsmasq\nUid:\t%s\t%s\t%s\t%s\n' "$uid" "$uid" "$uid" "$uid" > "$PROC/$pid/status"
  ln -sfn "socket:[$inode]" "$PROC/$pid/fd/3"
}
write_udp_row() {
  local address="$1" inode="$2"
  printf '  0: %s 00000000:0000 07 00000000:00000000 00:00000000 00000000 10347 0 %s\n' "$address" "$inode" >> "$PROC/net/udp"
}

# Same-UID process discovery does not depend on netstat -p privileges.
make_process 4242 10347 12345
write_udp_row 0100007F:14E9 12345
FOUND="$(BROCCOLI_PROC_ROOT="$PROC" bash "$SCRIPT" 0100007F:14E9 10347)"
[ "$FOUND" = "4242" ] || { echo "FAIL: expected PID 4242, got $FOUND" >&2; exit 1; }

# An active socket with no inspectable process in the owner UID must fail closed.
printf 'Name:\tdnsmasq\nUid:\t10000\t10000\t10000\t10000\n' > "$PROC/4242/status"
set +e
BROCCOLI_PROC_ROOT="$PROC" bash "$SCRIPT" 0100007F:14E9 10347 > "$T/foreign-owner.out" 2>&1
RC=$?
set -e
[ "$RC" -eq 78 ] || { echo "FAIL: foreign UID owner returned $RC, expected 78" >&2; exit 1; }
grep -Fq 'no inspectable UID 10347 owner' "$T/foreign-owner.out"

# Two same-UID processes holding the same socket inode are ambiguous.
printf 'Name:\tdnsmasq\nUid:\t10347\t10347\t10347\t10347\n' > "$PROC/4242/status"
make_process 4243 10347 12345
set +e
BROCCOLI_PROC_ROOT="$PROC" bash "$SCRIPT" 0100007F:14E9 10347 > "$T/ambiguous-owner.out" 2>&1
RC=$?
set -e
[ "$RC" -eq 78 ] || { echo "FAIL: duplicate owner returned $RC, expected 78" >&2; exit 1; }
grep -Fq 'shared by multiple UID 10347 processes' "$T/ambiguous-owner.out"

# Multiple proc-net rows for one address are also ambiguous.
printf '  1: 0100007F:14E9 00000000:0000 07 00000000:00000000 00:00000000 00000000 10347 0 12346\n' >> "$PROC/net/udp"
set +e
BROCCOLI_PROC_ROOT="$PROC" bash "$SCRIPT" 0100007F:14E9 10347 > "$T/duplicate-inode.out" 2>&1
RC=$?
set -e
[ "$RC" -eq 78 ] || { echo "FAIL: duplicate inode rows returned $RC, expected 78" >&2; exit 1; }
grep -Fq 'ambiguous socket inode records' "$T/duplicate-inode.out"

echo 'UDP_LISTENER_PROC_INODE_TEST_PASS'
