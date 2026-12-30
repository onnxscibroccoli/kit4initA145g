#!/system/bin/sh
set -eu
GUARD="${1:?usage: test-broccoli-app-oom-guard.sh /absolute/path/to/guard}"
[ "$(id -u)" = 0 ] || { echo 'TEST_REQUIRES_ROOT=FAIL'; exit 77; }
if [ -n "${BROCCOLI_OOM_TEST_TMP_BASE:-}" ]; then
  TMP_BASE="$BROCCOLI_OOM_TEST_TMP_BASE"
elif [ -d /data/local/tmp ]; then
  TMP_BASE=/data/local/tmp
else
  TMP_BASE="${TMPDIR:-/tmp}"
fi
mkdir -p "$TMP_BASE"
TMP="$(mktemp -d "$TMP_BASE/oomguard-test.XXXXXX")"
TEST_SHELL="$(command -v sh)"
if command -v readlink >/dev/null 2>&1; then
  TEST_SHELL="$(readlink "/proc/$$/exe" 2>/dev/null || printf '%s' "$TEST_SHELL")"
fi
[ -x "$TEST_SHELL" ] || TEST_SHELL="$(command -v sh)"
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
PROC="$TMP/proc"
STATE="$TMP/state"
BIN="$TMP/bin"
mkdir -p "$PROC/sys/kernel/random" "$PROC/1234" "$PROC/2345" "$PROC/3456" "$PROC/4567" "$PROC/5678" "$PROC/6789" "$PROC/7890" "$PROC/7900" "$PROC/7910" "$PROC/7920" "$PROC/7930" "$PROC/7940" "$PROC/8901" "$STATE" "$BIN"
printf 'test-boot-id\n' > "$PROC/sys/kernel/random/boot_id"
cat > "$PROC/meminfo" <<'MEM'
MemTotal: 3670016 kB
MemAvailable: 1048576 kB
SwapTotal: 3145728 kB
SwapFree: 1572864 kB
MEM
cat > "$PROC/1234/status" <<'STATUS'
Name: com.termux
Uid: 10347 10347 10347 10347
VmRSS: 40960 kB
VmSwap: 1024 kB
STATUS
cat > "$PROC/2345/status" <<'STATUS'
Name: hbbs
Uid: 10347 10347 10347 10347
VmRSS: 4096 kB
STATUS
printf 'hbbs\0' > "$PROC/2345/cmdline"
printf 'hbbs\n' > "$PROC/2345/comm"
printf '200\n' > "$PROC/2345/oom_score_adj"
cat > "$PROC/3456/status" <<'STATUS'
Name: app_process64
Uid: 10347 10347 10347 10347
VmRSS: 45056 kB
STATUS
cat > "$PROC/4567/status" <<'STATUS'
Name: app_process64
Uid: 10347 10347 10347 10347
VmRSS: 32768 kB
STATUS
cat > "$PROC/5678/status" <<'STATUS'
Name: firefox-esr
Uid: 0 0 0 0
VmRSS: 65536 kB
STATUS
printf 'app_process64\n' > "$PROC/3456/comm"
printf 'com.openai.chatgpt\0' > "$PROC/3456/cmdline"
printf '200\n' > "$PROC/3456/oom_score_adj"
printf 'app_process64\n' > "$PROC/4567/comm"
printf 'com.carriez.flutter_hbb\0' > "$PROC/4567/cmdline"
printf '200\n' > "$PROC/4567/oom_score_adj"
printf 'firefox-esr\n' > "$PROC/5678/comm"
printf 'firefox-esr\0' > "$PROC/5678/cmdline"
printf '200\n' > "$PROC/5678/oom_score_adj"
cat > "$PROC/8901/status" <<'STATUS'
Name: app_process64
Uid: 10347 10347 10347 10347
VmRSS: 16384 kB
STATUS
printf 'app_process64\n' > "$PROC/8901/comm"
printf 'com.termux.api\0' > "$PROC/8901/cmdline"
printf '200\n' > "$PROC/8901/oom_score_adj"
cat > "$PROC/6789/status" <<'STATUS'
Name: app_process64
Uid: 10219 10219 10219 10219
VmRSS: 196608 kB
STATUS
printf 'app_process64\n' > "$PROC/6789/comm"
printf 'com.android.chrome\0' > "$PROC/6789/cmdline"
printf '200\n' > "$PROC/6789/oom_score_adj"
cat > "$PROC/7890/status" <<'STATUS'
Name: node
PPid: 7900
Uid: 1000 1000 1000 1000
VmRSS: 32768 kB
STATUS
cat > "$PROC/7900/status" <<'STATUS'
Name: npm
PPid: 7910
Uid: 1000 1000 1000 1000
VmRSS: 8192 kB
STATUS
cat > "$PROC/7910/status" <<'STATUS'
Name: bash
PPid: 7920
Uid: 1000 1000 1000 1000
VmRSS: 4096 kB
STATUS
cat > "$PROC/7920/status" <<'STATUS'
Name: runsv
PPid: 1
Uid: 1000 1000 1000 1000
VmRSS: 2048 kB
STATUS
cat > "$PROC/7930/status" <<'STATUS'
Name: node
PPid: 7940
Uid: 1000 1000 1000 1000
VmRSS: 32768 kB
STATUS
cat > "$PROC/7940/status" <<'STATUS'
Name: bash
PPid: 1
Uid: 1000 1000 1000 1000
VmRSS: 4096 kB
STATUS
for spec in '7890 node' '7900 npm' '7910 bash' '7920 runsv' '7930 node' '7940 bash'; do
  set -- $spec
  printf '%s\n' "$2" > "$PROC/$1/comm"
done
printf 'node\0/data/data/com.termux/files/usr/lib/node_modules/@wonderwhy-er/desktop-commander/dist/index.js\0remote\0' > "$PROC/7890/cmdline"
printf 'npm\0exec\0@wonderwhy-er/desktop-commander@latest\0remote\0' > "$PROC/7900/cmdline"
printf '200\n' > "$PROC/7890/oom_score_adj"
printf '200\n' > "$PROC/7900/oom_score_adj"
printf 'node\0/data/data/com.termux/files/usr/lib/node_modules/@wonderwhy-er/desktop-commander/dist/index.js\0remote\0' > "$PROC/7930/cmdline"
printf '200\n' > "$PROC/7930/oom_score_adj"
printf 'app_process64\n' > "$PROC/1234/comm"
printf 'com.termux\0' > "$PROC/1234/cmdline"
printf '200\n' > "$PROC/1234/oom_score_adj"
write_stat() {
  pid="$1" comm="$2" start="$3"
  printf '%s (%s) S 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 %s 0 0\n' "$pid" "$comm" "$start" > "$PROC/$pid/stat"
}
write_stat 1234 com.termux 123456
write_stat 2345 hbbs 234567
write_stat 3456 app_process64 345678
write_stat 4567 app_process64 456789
write_stat 5678 firefox-esr 567890
write_stat 6789 app_process64 678901
write_stat 8901 app_process64 890100
write_stat 7890 node 789000
write_stat 7900 npm 790000
write_stat 7930 node 793000
printf '#!%s\n' "$TEST_SHELL" > "$BIN/pidof"
cat >> "$BIN/pidof" <<'PIDOF'
[ "${1:-}" = com.termux ]
exit 0
PIDOF
chmod 755 "$BIN/pidof"
printf '#!%s\n' "$TEST_SHELL" > "$BIN/ps"
cat >> "$BIN/ps" <<'PS'
[ -z "${BROCCOLI_OOM_PS_CALLS:-}" ] || printf 'x' >> "$BROCCOLI_OOM_PS_CALLS"
cat <<'OUT'
PID COMMAND
1234 app_process64 com.termux
2345 hbbs hbbs -p 21116
3456 app_process64 com.openai.chatgpt
4567 app_process64 com.carriez.flutter_hbb
5678 firefox-esr firefox-esr --no-remote
6789 app_process64 com.android.chrome
8901 app_process64 com.termux.api
7890 node node /data/data/com.termux/files/usr/lib/node_modules/@wonderwhy-er/desktop-commander/dist/index.js remote
7900 npm npm exec @wonderwhy-er/desktop-commander@latest remote
7930 node node /data/data/com.termux/files/usr/lib/node_modules/@wonderwhy-er/desktop-commander/dist/index.js remote
OUT
PS
chmod 755 "$BIN/ps"
export BROCCOLI_OOM_PROC_ROOT="$PROC"
export BROCCOLI_OOM_MEMINFO="$PROC/meminfo"
export BROCCOLI_OOM_BOOT_ID_FILE="$PROC/sys/kernel/random/boot_id"
export BROCCOLI_OOM_PIDOF="$BIN/pidof"
export BROCCOLI_OOM_PS="$BIN/ps"
export BROCCOLI_OOM_GUARD_STATE_DIR="$STATE"
export BROCCOLI_OOM_GUARD_LOG="$TMP/guard.log"
PS_CALLS="$TMP/ps-calls"
: > "$PS_CALLS"
export BROCCOLI_OOM_PS_CALLS="$PS_CALLS"
export BROCCOLI_OOM_PROTECT_PACKAGES="com.termux com.termux.api com.openai.chatgpt com.android.chrome com.carriez.flutter_hbb desktop-commander hbbs firefox-esr"
export BROCCOLI_OOM_MIN_MEM_AVAILABLE_KB=1
export BROCCOLI_OOM_MIN_SWAP_FREE_KB=1
export BROCCOLI_OOM_MAX_APP_RSS_KB=524288
export BROCCOLI_OOM_PROTECT_ADJ=-200
export BROCCOLI_OOM_TERMUX_ADJ=-900
export BROCCOLI_OOM_PROCESS_ADJ=-250
export BROCCOLI_OOM_CHATGPT_ADJ=-500
export BROCCOLI_OOM_RUSTDESK_ADJ=-300

# One-shot must apply the score and restore it before exiting.
sh "$GUARD" --once >/dev/null
PS_COUNT="$(wc -c < "$PS_CALLS" | tr -d ' ')"
[ "$PS_COUNT" = 1 ] || { echo "SCAN_PROCESS_SNAPSHOT_COUNT=FAIL count=$PS_COUNT"; exit 1; }
sh "$GUARD" --status >/dev/null
PS_COUNT="$(wc -c < "$PS_CALLS" | tr -d ' ')"
[ "$PS_COUNT" = 2 ] || { echo "STATUS_PROCESS_SNAPSHOT_COUNT=FAIL count=$PS_COUNT"; exit 1; }
[ "$(cat "$PROC/1234/oom_score_adj")" = 200 ] || { echo 'ONCE_RESTORE=FAIL'; exit 1; }
grep -q 'PROTECTED package=com.termux pid=1234' "$TMP/guard.log" && grep -q 'protected_adj=-900' "$TMP/guard.log" || { echo 'ONCE_APPLY=FAIL'; exit 1; }
grep -q 'RESTORED pid=1234 oom_score_adj=200' "$TMP/guard.log" || { echo 'ONCE_RESTORE_LOG=FAIL'; exit 1; }
[ ! -f "$STATE/1234.adj" ] && [ ! -f "$STATE/2345.adj" ] && [ ! -f "$STATE/3456.adj" ] && [ ! -f "$STATE/4567.adj" ] && [ ! -f "$STATE/5678.adj" ] && [ ! -f "$STATE/6789.adj" ] && [ ! -f "$STATE/8901.adj" ] && [ ! -f "$STATE/7890.adj" ] && [ ! -f "$STATE/7900.adj" ] && [ ! -f "$STATE/7930.adj" ] || { echo 'ONCE_STATE_CLEANUP=FAIL'; exit 1; }
grep -q 'PROTECTED package=hbbs pid=2345' "$TMP/guard.log" && grep -q 'protected_adj=-250' "$TMP/guard.log" || { echo 'SERVER_PROCESS_PROTECTION=FAIL'; exit 1; }
[ "$(cat "$PROC/2345/oom_score_adj")" = 200 ] || { echo 'SERVER_PROCESS_RESTORE=FAIL'; exit 1; }
[ "$(cat "$PROC/3456/oom_score_adj")" = 200 ] || { echo 'CHATGPT_RESTORE=FAIL'; exit 1; }
[ "$(cat "$PROC/4567/oom_score_adj")" = 200 ] || { echo 'RUSTDESK_RESTORE=FAIL'; exit 1; }
[ "$(cat "$PROC/5678/oom_score_adj")" = 200 ] || { echo 'FIREFOX_RESTORE=FAIL'; exit 1; }
[ "$(cat "$PROC/6789/oom_score_adj")" = 200 ] || { echo 'CHROME_RESTORE=FAIL'; exit 1; }
[ "$(cat "$PROC/8901/oom_score_adj")" = 200 ] || { echo 'TERMUX_API_RESTORE=FAIL'; exit 1; }
[ "$(cat "$PROC/7890/oom_score_adj")" = 200 ] && [ "$(cat "$PROC/7900/oom_score_adj")" = 200 ] || { echo 'DESKTOP_COMMANDER_RESTORE=FAIL'; exit 1; }
[ "$(cat "$PROC/7930/oom_score_adj")" = 200 ] && [ ! -f "$STATE/7930.adj" ] || { echo 'MANUAL_COMMANDER_NOT_PROTECTED=FAIL'; exit 1; }
grep -q 'PROTECTED package=com.openai.chatgpt pid=3456' "$TMP/guard.log" && grep -q 'protected_adj=-500' "$TMP/guard.log" || { echo 'CHATGPT_PRIORITY=FAIL'; exit 1; }
grep -q 'PROTECTED package=com.carriez.flutter_hbb pid=4567' "$TMP/guard.log" && grep -q 'protected_adj=-300' "$TMP/guard.log" || { echo 'RUSTDESK_PRIORITY=FAIL'; exit 1; }
grep -q 'PROTECTED package=firefox-esr pid=5678' "$TMP/guard.log" && grep -q 'protected_adj=-200' "$TMP/guard.log" || { echo 'FIREFOX_PRIORITY=FAIL'; exit 1; }
grep -q 'PROTECTED package=com.android.chrome pid=6789' "$TMP/guard.log" && grep -q 'protected_adj=-500' "$TMP/guard.log" || { echo 'CHROME_PRIORITY=FAIL'; exit 1; }
grep -q 'PROTECTED package=com.termux.api pid=8901' "$TMP/guard.log" && grep -q 'protected_adj=-250' "$TMP/guard.log" || { echo 'TERMUX_API_PRIORITY=FAIL'; exit 1; }
grep -q 'PROTECTED package=desktop-commander pid=7890' "$TMP/guard.log" && grep -q 'protected_adj=-250' "$TMP/guard.log" || { echo 'RUNIT_COMMANDER_PRIORITY=FAIL'; exit 1; }
grep -q 'PROTECTED package=desktop-commander pid=7900' "$TMP/guard.log" && grep -q 'protected_adj=-250' "$TMP/guard.log" || { echo 'RUNIT_COMMANDER_WRAPPER_PRIORITY=FAIL'; exit 1; }
! grep -q 'PROTECTED package=desktop-commander pid=7930' "$TMP/guard.log" || { echo 'MANUAL_COMMANDER_SHOULD_NOT_BE_PROTECTED=FAIL'; exit 1; }
[ ! -d "$STATE/lock" ] || { echo 'ONCE_LOCK_CLEANUP=FAIL'; exit 1; }

# Termux stays at -900 below the secondary-target memory gate while under its RSS cap.
cat > "$PROC/meminfo" <<'MEMCRITICAL'
MemTotal: 3670016 kB
MemAvailable: 0 kB
SwapTotal: 3145728 kB
SwapFree: 0 kB
MEMCRITICAL
printf '200\n' > "$PROC/1234/oom_score_adj"
printf '200\n' > "$PROC/3456/oom_score_adj"
export BROCCOLI_OOM_MIN_MEM_AVAILABLE_KB=65536
export BROCCOLI_OOM_GUARD_LOG="$TMP/guard-low-memory.log"
sh "$GUARD" --once >/dev/null
[ "$(cat "$PROC/1234/oom_score_adj")" = 200 ] || { echo 'TERMUX_LOW_MEMORY_RESTORE=FAIL'; exit 1; }
[ "$(cat "$PROC/3456/oom_score_adj")" = 200 ] || { echo 'CHATGPT_LOW_MEMORY_RESTORE=FAIL'; exit 1; }
grep -q 'PROTECTED package=com.termux pid=1234' "$TMP/guard-low-memory.log" && grep -q 'protected_adj=-900' "$TMP/guard-low-memory.log" || { echo 'TERMUX_LOW_MEMORY_PRIORITY=FAIL'; exit 1; }
! grep -q 'PROTECTED package=com.openai.chatgpt pid=3456' "$TMP/guard-low-memory.log" || { echo 'SECONDARY_TARGET_SHOULD_BE_GATED=FAIL'; exit 1; }
! grep -q 'PROTECTED package=com.termux.api pid=8901' "$TMP/guard-low-memory.log" || { echo 'TERMUX_API_SHOULD_BE_GATED=FAIL'; exit 1; }
export BROCCOLI_OOM_MIN_MEM_AVAILABLE_KB=1
export BROCCOLI_OOM_GUARD_LOG="$TMP/guard.log"

# A reused PID with a different starttime must never receive the old process's
# original score. The stale state is discarded and the current score is kept.
cat > "$STATE/1234.adj" <<STATEFILE
boot_id=test-boot-id
starttime=123456
uid=10347
comm=com.termux
package=com.termux
original_adj=200
STATEFILE
printf '%s\n' -500 > "$PROC/1234/oom_score_adj"
write_stat 1234 com.termux 123457
cat > "$PROC/meminfo" <<'MEMLOW'
MemTotal: 3670016 kB
MemAvailable: 0 kB
SwapTotal: 3145728 kB
SwapFree: 0 kB
MEMLOW
sh "$GUARD" --once >/dev/null
[ "$(cat "$PROC/1234/oom_score_adj")" = -500 ] || { echo 'PID_REUSE_PROTECTION=FAIL'; exit 1; }
[ ! -f "$STATE/1234.adj" ] || { echo 'PID_REUSE_STATE_CLEANUP=FAIL'; exit 1; }

# All targets, including Termux, remain subject to the RSS ceiling.
cat > "$PROC/meminfo" <<'MEMHIGH'
MemTotal: 3670016 kB
MemAvailable: 1048576 kB
SwapTotal: 3145728 kB
SwapFree: 1572864 kB
MEMHIGH
sed -i 's/VmRSS: 40960 kB/VmRSS: 600000 kB/' "$PROC/1234/status"
sed -i 's/VmRSS: 45056 kB/VmRSS: 600000 kB/' "$PROC/3456/status"
printf '200\n' > "$PROC/1234/oom_score_adj"
printf '200\n' > "$PROC/3456/oom_score_adj"
export BROCCOLI_OOM_GUARD_LOG="$TMP/guard-rss.log"
sh "$GUARD" --once >/dev/null
[ "$(cat "$PROC/1234/oom_score_adj")" = 200 ] && [ "$(cat "$PROC/3456/oom_score_adj")" = 200 ] || { echo 'RSS_RESTORE=FAIL'; exit 1; }
! grep -q 'PROTECTED package=com.termux pid=1234' "$TMP/guard-rss.log" || { echo 'TERMUX_RSS_CEILING=FAIL'; exit 1; }
! grep -q 'PROTECTED package=com.openai.chatgpt pid=3456' "$TMP/guard-rss.log" || { echo 'CHATGPT_RSS_CEILING=FAIL'; exit 1; }

printf 'OOM_GUARD_TESTS=PASS\n'