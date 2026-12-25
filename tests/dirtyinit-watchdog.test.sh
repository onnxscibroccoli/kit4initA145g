#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/bin"
export HOME="$TMP/home"
export DIRTYINIT_WATCH_STATE_DIR="$TMP/state"
export DIRTYINIT_WATCH_BIN="$TMP/bin/dirtyinit"
export KSUINIT_ENTRYPOINT="$TMP/home/ksuinit"
export KSU_INIT_ENTRYPOINT="$TMP/home/init"
cat > "$DIRTYINIT_WATCH_BIN" <<'SH'
#!/bin/sh
[ "$1" = id ] || exit 2
[ -f "$DIRTYINIT_READY" ] || { echo 'relay unavailable' >&2; exit 1; }
echo 'uid=0(root) gid=0(root) context=u:r:init:s0'
SH
cat > "$KSUINIT_ENTRYPOINT" <<'SH'
#!/bin/sh
echo "KSUINIT_TEST_RAN" >> "$KSUINIT_CALLS"
exit "${KSUINIT_TEST_RC:-0}"
SH
touch "$KSU_INIT_ENTRYPOINT"
chmod 0700 "$DIRTYINIT_WATCH_BIN" "$KSUINIT_ENTRYPOINT"
chmod 0600 "$KSU_INIT_ENTRYPOINT" # ksuinit runs it through bash; executable mode is not required
export DIRTYINIT_READY="$TMP/ready"
export KSUINIT_CALLS="$TMP/calls"
rc=0
bash "$ROOT/scripts/dirtyinit-watchdog.sh" --once > "$TMP/wait.out" 2>&1 || rc=$?
[ "$rc" -eq 10 ]
[ ! -e "$KSUINIT_CALLS" ]
touch "$DIRTYINIT_READY"
bash "$ROOT/scripts/dirtyinit-watchdog.sh" --once > "$TMP/run.out" 2>&1
grep -Fq 'IDENTITY_VERIFIED' "$TMP/run.out"
[ "$(wc -l < "$KSUINIT_CALLS")" -eq 1 ]
bash "$ROOT/scripts/dirtyinit-watchdog.sh" --once > "$TMP/repeat.out" 2>&1
grep -Fq 'ALREADY_ATTEMPTED' "$TMP/repeat.out"
[ "$(wc -l < "$KSUINIT_CALLS")" -eq 1 ]
rm -f "$DIRTYINIT_WATCH_STATE_DIR/attempted.$(cat /proc/sys/kernel/random/boot_id)"
rm -f "$KSU_INIT_ENTRYPOINT"
rc=0
bash "$ROOT/scripts/dirtyinit-watchdog.sh" --once > "$TMP/noinit.out" 2>&1 || rc=$?
[ "$rc" -eq 11 ]
[ "$(wc -l < "$KSUINIT_CALLS")" -eq 1 ]
# The baseline alpha explicitly forbids installing an automatic reattach hook.
mkdir -p "$HOME/.termux/boot"
rc=0
bash "$ROOT/scripts/dirtyinit-watchdog.sh" --install > "$TMP/install.out" 2>&1 || rc=$?
[ "$rc" -eq 64 ]
grep -Fq 'AUTO_REATTACH_DISABLED' "$TMP/install.out"
[ ! -e "$HOME/.termux/boot/20-dirtyinit-watchdog" ]
# The supported uninstall path removes any previously installed launcher.
printf '#!/bin/sh\nexit 0\n' > "$HOME/.termux/boot/20-dirtyinit-watchdog"
bash "$ROOT/scripts/dirtyinit-watchdog.sh" --uninstall > "$TMP/uninstall.out" 2>&1
[ ! -e "$HOME/.termux/boot/20-dirtyinit-watchdog" ]
rc=0
bash "$ROOT/scripts/dirtyinit-watchdog.sh" --not-a-mode >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 64 ]

# A failed dispatch is still one attempt per boot; the watcher never retries it.
touch "$KSU_INIT_ENTRYPOINT"
chmod 0600 "$KSU_INIT_ENTRYPOINT"
rm -f "$DIRTYINIT_WATCH_STATE_DIR/attempted.$(cat /proc/sys/kernel/random/boot_id)"
export KSUINIT_TEST_RC=17
rc=0
bash "$ROOT/scripts/dirtyinit-watchdog.sh" --once > "$TMP/fail.out" 2>&1 || rc=$?
[ "$rc" -eq 17 ]
[ "$(wc -l < "$KSUINIT_CALLS")" -eq 2 ]
unset KSUINIT_TEST_RC
bash "$ROOT/scripts/dirtyinit-watchdog.sh" --once > "$TMP/fail-repeat.out" 2>&1
grep -Fq 'ALREADY_ATTEMPTED' "$TMP/fail-repeat.out"
[ "$(wc -l < "$KSUINIT_CALLS")" -eq 2 ]


# A legacy lock directory without an owner file must not block the next boot.
rm -rf "$DIRTYINIT_WATCH_STATE_DIR"
mkdir -p "$DIRTYINIT_WATCH_STATE_DIR/daemon.lock"
touch "$DIRTYINIT_READY" "$KSU_INIT_ENTRYPOINT"
export DIRTYINIT_WATCH_INTERVAL_SECONDS=5
bash "$ROOT/scripts/dirtyinit-watchdog.sh" --daemon > "$TMP/stale-lock.out" 2>&1 &
stale_pid=$!
wait "$stale_pid"
grep -Fq 'DAEMON_STARTED' "$TMP/stale-lock.out"
grep -Fq 'DAEMON_EXIT' "$TMP/stale-lock.out"
[ ! -d "$DIRTYINIT_WATCH_STATE_DIR/daemon.lock" ]
[ "$(wc -l < "$KSUINIT_CALLS")" -eq 3 ]

# Exercise the actual daemon polling loop with a short test interval.
rm -rf "$DIRTYINIT_WATCH_STATE_DIR"
rm -f "$KSUINIT_CALLS" "$DIRTYINIT_READY"
export DIRTYINIT_WATCH_INTERVAL_SECONDS=5
bash "$ROOT/scripts/dirtyinit-watchdog.sh" --daemon > "$TMP/daemon.out" 2>&1 &
watcher_pid=$!
waiting_seen=0
for _ in 1 2 3 4 5; do
  if grep -Fq 'WAITING_FOR_DIRTYINIT' "$TMP/daemon.out"; then waiting_seen=1; break; fi
  sleep 1
done
[ "$waiting_seen" -eq 1 ]
touch "$DIRTYINIT_READY"
for _ in 1 2 3 4 5 6 7 8; do
  if ! kill -0 "$watcher_pid" 2>/dev/null; then break; fi
  sleep 1
done
wait "$watcher_pid"
grep -Fq 'DAEMON_STARTED interval_seconds=5' "$TMP/daemon.out"
grep -Fq 'DAEMON_EXIT' "$TMP/daemon.out"
[ "$(wc -l < "$KSUINIT_CALLS")" -eq 1 ]

echo 'DIRTYINIT_WATCHDOG_TESTS_PASS: identity gate, init gate, one-shot marker, idempotency, stale-lock recovery, invalid mode'
