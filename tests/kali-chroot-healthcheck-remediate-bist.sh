#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
HC="$ROOT/scripts/kali-chroot-healthcheck-remediate.sh"
SUP="$ROOT/scripts/nethunter-rustdesk-chroot-supervisor.sh"
XS="$ROOT/scripts/nethunter-rustdesk-xstartup.sh"
TMP="$(mktemp -d)"
trap 'jobs -p | xargs -r kill 2>/dev/null || true; rm -rf "$TMP"' EXIT

bash -n "$HC"
bash -n "$SUP"
sh -n "$XS"
if grep -Eq '(^|[[:space:];|&])(setprop|apt|apt-get|dpkg)([[:space:]]|$)' "$HC"; then
  echo "healthcheck changes packages or properties" >&2
  exit 1
fi
if grep -Eq 'lmkd|ro\.lmk|lowmemorykiller' "$HC"; then
  echo "healthcheck touches lmkd" >&2
  exit 1
fi
if grep -Eq 'librustdesk\.so' "$HC"; then
  echo "healthcheck changes capture library" >&2
  exit 1
fi
grep -Fq 'SECTION 1 MEMORY PRESSURE' "$HC"
grep -Fq 'devpts' "$SUP"
grep -Fq 'mode=1777' "$SUP"
grep -Fq 'RUSTDESK_GUI=SKIPPED_LOW_MEMORY' "$SUP"
grep -Fq 'start_once' "$XS"
grep -Fq 'XFCE_PROFILE=LOW_MEMORY' "$XS"
python3 -c "from pathlib import Path; b=Path('$HC').read_bytes(); raise SystemExit(1 if bytes([0]) in b else 0)"
echo "PASS static guards"

FIX="$TMP/fix"
mkdir -p "$FIX/bin" "$FIX/rootfs/proc" "$FIX/rootfs/sys" "$FIX/rootfs/dev/pts" "$FIX/rootfs/dev/shm" "$FIX/rootfs/run" "$FIX/rootfs/tmp/.X11-unix" "$FIX/rootfs/tmp/runtime-root-rustdesk" "$FIX/rootfs/root/.config" "$FIX/proc/11" "$FIX/proc/12"
printf 'MemTotal: 4000000 kB\nMemAvailable: 900000 kB\nSwapTotal: 2000000 kB\nSwapFree: 1000000 kB\n' > "$FIX/meminfo"
printf 'Pss: 1234 kB\n' > "$FIX/proc/11/smaps_rollup"
printf 'Pss: 2222 kB\n' > "$FIX/proc/12/smaps_rollup"
cat > "$FIX/mounts" <<EOF
proc $FIX/rootfs/proc proc rw 0 0
EOF
FAKE_ID="1712345678"
FAKE_KEY="AbCdEfGhIjKlMnOpQrStUvWxYz0123456789+/abcd="

cat > "$FIX/bin/su" <<'EOF'
#!/usr/bin/env bash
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
cat > "$FIX/bin/dumpsys" <<EOF
#!/usr/bin/env bash
echo "exit-info: reason=3 LOW_MEMORY id $FAKE_ID"
echo "licence_key=$FAKE_KEY"
EOF
cat > "$FIX/bin/iptables" <<'EOF'
#!/usr/bin/env bash
echo "-A INPUT -i lo -j ACCEPT"
EOF
chmod 755 "$FIX/bin"/*
for name in xfdesktop xfce4-panel; do
  cat > "$FIX/bin/$name" <<'EOF'
#!/usr/bin/env bash
exec -a "$(basename "$0")" sleep 120
EOF
  chmod 755 "$FIX/bin/$name"
done

start_named() {
  local name="$1"
  bash -c "exec -a '$name' sleep 120" </dev/null >/dev/null 2>&1 &
  echo $!
}

xfdesktop_pid="$(start_named xfdesktop)"
panel_pid="$(start_named xfce4-panel)"
xvnc_pid="$(start_named Xvnc)"
bash -c "exec -a rustdesk sleep 120" </dev/null >/dev/null 2>&1 &
server_pid=$!
hbbs_pid="$(start_named hbbs)"
sleep 0.2

PS="$FIX/ps.txt"
ps -A -o pid=,rss=,comm=,args= > "$PS"
printf '999001 100 xfdesktop xfdesktop\n999002 100 xfdesktop xfdesktop\n' >> "$PS"

OUT="$TMP/report.txt"
set +e
PATH="$FIX/bin:$PATH" bash "$HC" \
  --phase before \
  --rootfs "$FIX/rootfs" \
  --proc-dir "$FIX/proc" \
  --mounts "$FIX/mounts" \
  --meminfo "$FIX/meminfo" \
  --ps-file "$PS" \
  --data-dir "$TMP" \
  --state-file "$TMP/low.state" > "$OUT" 2>"$TMP/err"
rc=$?
set -e
if [[ "$rc" -ne 0 ]]; then
  echo "FAIL healthcheck rc=$rc" >&2
  cat "$OUT" "$TMP/err" >&2
  exit 1
fi

first_section="$(grep -n '^=== SECTION' "$OUT" | head -n 1 || true)"
if [[ "$first_section" != *"SECTION 1 MEMORY PRESSURE"* ]]; then
  echo "FAIL memory section is not first: $first_section" >&2
  cat "$OUT" >&2
  exit 1
fi
for needle in MemTotal_kB=4000000 MemAvailable_kB=900000 SwapTotal_kB=2000000 SwapFree_kB=1000000 'DUPLICATE comm=xfdesktop' EXIT_INFO_LOW_MEMORY=YES 'MOUNT sys=MISSING' 'MOUNT shm=INFORMATIONAL_MISSING' LOOPBACK_BIND=OK IPTABLES_LOOPBACK=PRESENT; do
  if ! grep -Fq "$needle" "$OUT"; then
    echo "FAIL missing $needle" >&2
    cat "$OUT" >&2
    exit 1
  fi
done
if grep -Fq 'MOUNT sys=REMEDIATED' "$OUT"; then
  echo "FAIL read-only mode remediated mounts" >&2
  exit 1
fi
for secret in "$FAKE_ID" "$FAKE_KEY"; do
  if grep -Fq "$secret" "$OUT"; then
    echo "FAIL secret leaked" >&2
    exit 1
  fi
done
echo "PASS memory first, duplicates, low memory exit, missing mounts, redaction"

alive() { kill -0 "$1" 2>/dev/null; }

MOCKPS="$FIX/mockps.txt"
printf '%s\n'   "$xfdesktop_pid 100 xfdesktop xfdesktop"   "$panel_pid 100 xfce4-panel xfce4-panel"   "$xvnc_pid 100 Xvnc Xvnc :1"   "$server_pid 100 rustdesk rustdesk --server"   "$hbbs_pid 100 hbbs hbbs" > "$MOCKPS"
OUT2="$TMP/enable.txt"
set +e
PATH="$FIX/bin:$PATH" bash "$HC" --low-memory-mode enable \
  --rootfs "$FIX/rootfs" --proc-dir "$FIX/proc" --mounts "$FIX/mounts" --meminfo "$FIX/meminfo" \
  --ps-file "$FIX/mockps.txt" --data-dir "$TMP" --state-file "$TMP/low.state" > "$OUT2" 2>&1
rc=$?
set -e
sleep 0.3
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'LOW_MEMORY_MODE=ENABLED' "$OUT2"; then
  echo "FAIL enable rc=$rc" >&2
  cat "$OUT2" >&2
  exit 1
fi
if alive "$xfdesktop_pid" || alive "$panel_pid"; then
  echo "FAIL allowlisted desktop component still running" >&2
  cat "$OUT2" >&2
  ps -A -o pid=,comm=,args= | grep -E 'xfdesktop|xfce4-panel' >&2 || true
  exit 1
fi
if ! alive "$xvnc_pid" || ! alive "$server_pid" || ! alive "$hbbs_pid"; then
  echo "FAIL protected process was stopped" >&2
  cat "$OUT2" >&2
  exit 1
fi
if [[ ! -s "$TMP/low.state" ]] || [[ ! -f "$FIX/rootfs/root/.config/rustdesk-low-mem" ]]; then
  echo "FAIL state file missing" >&2
  cat "$TMP/low.state" >&2 || true
  exit 1
fi
echo "PASS low-memory enable stops only allowlisted components"

OUT3="$TMP/status.txt"
PATH="$FIX/bin:$PATH" bash "$HC" --low-memory-mode status \
  --rootfs "$FIX/rootfs" --proc-dir "$FIX/proc" --mounts "$FIX/mounts" --meminfo "$FIX/meminfo" \
  --ps-file "$FIX/mockps.txt" --data-dir "$TMP" --state-file "$TMP/low.state" > "$OUT3"
grep -Fq 'LOW_MEMORY_MODE=ENABLED' "$OUT3"
echo "PASS low-memory status"

OUT4="$TMP/disable.txt"
PATH="$FIX/bin:$PATH" bash "$HC" --low-memory-mode disable \
  --rootfs "$FIX/rootfs" --proc-dir "$FIX/proc" --mounts "$FIX/mounts" --meminfo "$FIX/meminfo" \
  --ps-file "$FIX/mockps.txt" --data-dir "$TMP" --state-file "$TMP/low.state" > "$OUT4"
grep -Fq 'LOW_MEMORY_MODE=DISABLED' "$OUT4"
sleep 0.3
if ! ps -A -o args= | grep -Eq "(^|/)xfdesktop( |$)" || ! ps -A -o args= | grep -Eq "(^|/)xfce4-panel( |$)"; then
  echo "FAIL disable did not restore desktop components" >&2
  cat "$OUT4" >&2
  exit 1
fi
if [[ -f "$TMP/low.state" || -f "$FIX/rootfs/root/.config/rustdesk-low-mem" ]]; then
  echo "FAIL disable left state behind" >&2
  exit 1
fi
if ! alive "$xvnc_pid" || ! alive "$server_pid" || ! alive "$hbbs_pid"; then
  echo "FAIL protected process missing after disable" >&2
  exit 1
fi
echo "PASS low-memory disable restores components"


# disk pressure mock
cat > "$FIX/bin/df" <<'EOF'
#!/usr/bin/env bash
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
echo "/dev/block 10000000 9700000 300000 97% /data"
EOF
chmod 755 "$FIX/bin/df"

# proot vs chroot fixtures
mkdir -p "$FIX/proc/7001" "$FIX/proc/7002" "$FIX/proc/7000"
printf 'proot -0 -r /data/local/tmp/kali/rootfs Xvnc :1\0' > "$FIX/proc/7001/cmdline"
printf 'Name:\tXvnc\nPPid:\t7000\n' > "$FIX/proc/7001/status"
printf 'chroot /data/local/tmp/kali/rootfs rustdesk --server\0' > "$FIX/proc/7002/cmdline"
printf 'Name:\trustdesk\nPPid:\t1\n' > "$FIX/proc/7002/status"
printf '7001 1000 Xvnc proot Xvnc :1\n7002 2000 rustdesk chroot rustdesk --server\n' >> "$PS"

OUTD="$TMP/disk.txt"
set +e
PATH="$FIX/bin:$PATH" bash "$HC" --phase after \
  --rootfs "$FIX/rootfs" --proc-dir "$FIX/proc" --mounts "$FIX/mounts" --meminfo "$FIX/meminfo" \
  --ps-file "$PS" --data-dir "$TMP" --state-file "$TMP/low.state" > "$OUTD" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'DATA_DISK_PRESSURE=WARNING' "$OUTD" || ! grep -Fq 'DATA_USED_PCT=97' "$OUTD"; then
  echo "FAIL disk warning rc=$rc" >&2
  cat "$OUTD" >&2
  exit 1
fi
if ! grep -Fq 'RUNTIME pid=7001 comm=Xvnc kind=PROOT' "$OUTD" || ! grep -Fq 'RUNTIME pid=7002 comm=rustdesk kind=KERNEL_CHROOT' "$OUTD"; then
  echo "FAIL proot vs chroot detection" >&2
  grep 'RUNTIME ' "$OUTD" >&2 || true
  exit 1
fi
if ! grep -Fq 'ACTIVE_TRANSPORT_ANCESTORS' "$OUTD" || ! grep -Fq 'DESKTOP_COMMANDER_REPORT' "$OUTD"; then
  echo "FAIL transport ancestor report" >&2
  exit 1
fi
echo "PASS disk warning, proot/chroot detection, transport ancestors"

# refuse mount over Android /dev
mkdir -p "$TMP/android-root"
: > "$TMP/empty-mounts"
OUTM="$TMP/mount-guard.txt"
set +e
PATH="$FIX/bin:$PATH" bash "$HC" --remediate \
  --rootfs / --proc-dir "$FIX/proc" --mounts "$TMP/empty-mounts" --meminfo "$FIX/meminfo" \
  --ps-file "$PS" --data-dir "$TMP" --state-file "$TMP/low.state" > "$OUTM" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'MOUNT_GUARD=REFUSED_ANDROID_DEV' "$OUTM"; then
  echo "FAIL android dev mount guard rc=$rc" >&2
  cat "$OUTM" >&2
  exit 1
fi
if grep -Eq 'MOUNT .*REMEDIATED' "$OUTM"; then
  echo "FAIL guard still remediated a mount" >&2
  cat "$OUTM" >&2
  exit 1
fi
echo "PASS refuse mount over Android /dev"

# node / desktop commander never killed
bash -c "exec -a node sleep 120" </dev/null >/dev/null 2>&1 &
node_pid=$!
sleep 0.2
printf "%s\n" "$node_pid 100 node node desktop-commander" >> "$FIX/mockps.txt"
OUTN="$TMP/node-enable.txt"
set +e
PATH="$FIX/bin:$PATH" bash "$HC" --low-memory-mode enable \
  --rootfs "$FIX/rootfs" --proc-dir "$FIX/proc" --mounts "$FIX/mounts" --meminfo "$FIX/meminfo" \
  --ps-file "$FIX/mockps.txt" --data-dir "$TMP" --state-file "$TMP/node.state" > "$OUTN" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! kill -0 "$node_pid" 2>/dev/null; then
  echo "FAIL node process was killed rc=$rc" >&2
  cat "$OUTN" >&2
  exit 1
fi
if ! grep -Fq 'action=NEVER_KILL' "$OUTN"; then
  echo "FAIL node report missing" >&2
  cat "$OUTN" >&2
  exit 1
fi
echo "PASS desktop commander node reported and never killed"
kill "$node_pid" 2>/dev/null || true


# Case A/B: ensure_proc is non-fatal for /dev/pts and does not bind whole /dev
SUP="$ROOT/scripts/nethunter-rustdesk-chroot-supervisor.sh"
mkdir -p "$FIX/suproot/proc" "$FIX/suproot/sys" "$FIX/suproot/dev/pts" "$FIX/suproot/dev/shm" "$FIX/bin"
cat > "$FIX/bin/mount" <<'EOF'
#!/usr/bin/env bash
printf 'mount' >> "$MOUNT_LOG"
for a in "$@"; do printf ' <%s>' "$a" >> "$MOUNT_LOG"; done
printf '\n' >> "$MOUNT_LOG"
exit 0
EOF
chmod 755 "$FIX/bin/mount"
export MOUNT_LOG="$TMP/mount.log"
: > "$MOUNT_LOG"
printf 'proc %s/proc proc rw 0 0\n' "$FIX/suproot" > "$FIX/sup-mounts"
set +e
outA="$(KIT_NH_ROOTFS="$FIX/suproot" SUPERVISOR_MOUNTS="$FIX/sup-mounts" PATH="$FIX/bin:$PATH" bash "$SUP" --ensure-mounts 2>&1)"
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || grep -Fq 'MOUNT_GUARD=REFUSED_ANDROID_DEV' <<< "$outA" || grep -Eq 'mount .*--bind </dev>' "$MOUNT_LOG"; then
  echo "FAIL case A rc=$rc" >&2
  printf '%s\n' "$outA" >&2
  cat "$MOUNT_LOG" >&2
  exit 1
fi
if ! grep -Fq 'MOUNT_STATUS=/dev:skipped_no_bind' <<< "$outA"; then
  echo "FAIL case A missing dev skip" >&2
  printf '%s\n' "$outA" >&2
  exit 1
fi
echo "PASS case A ensure_proc succeeds without binding /dev"

set +e
outB="$(KIT_NH_ROOTFS="$FIX/suproot" SUPERVISOR_MOUNTS="$FIX/sup-mounts" PATH="$FIX/bin:$PATH" bash "$SUP" --ensure-mounts 2>&1)"
rc=$?
set -e
if [[ "$rc" -ne 0 ]]; then
  echo "FAIL case B rc=$rc" >&2
  printf '%s\n' "$outB" >&2
  exit 1
fi
echo "PASS case B repeat ensure_proc is idempotent"

# Case C: remediate must not mount over tmp/run and must keep sockets
mkdir -p "$FIX/rootfs/tmp/.X11-unix" "$FIX/rootfs/tmp/RustDesk-0" "$FIX/rootfs/run/RustDesk-0"
python3 - "$FIX/rootfs/tmp/.X11-unix/X1" "$FIX/rootfs/run/RustDesk-0/ipc" <<'PY'
import socket, sys
for path in sys.argv[1:]:
    s = socket.socket(socket.AF_UNIX)
    s.bind(path)
    s.close()
PY
: > "$MOUNT_LOG"
OUTC="$TMP/casec.txt"
set +e
PATH="$FIX/bin:$PATH" bash "$HC" --remediate \
  --rootfs "$FIX/rootfs" --proc-dir "$FIX/proc" --mounts "$FIX/mounts" --meminfo "$FIX/meminfo" \
  --ps-file "$FIX/mockps.txt" --data-dir "$TMP" --state-file "$TMP/casec.state" > "$OUTC" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || [[ ! -S "$FIX/rootfs/tmp/.X11-unix/X1" ]] || [[ ! -S "$FIX/rootfs/run/RustDesk-0/ipc" ]]; then
  echo "FAIL case C sockets rc=$rc" >&2
  cat "$OUTC" >&2
  exit 1
fi
if grep -Eq '<.+/tmp>|<.+tmpfs>' "$MOUNT_LOG" && grep -Eq 'tmp>|/run>' "$MOUNT_LOG"; then
  echo "FAIL case C mount called on tmp or run" >&2
  cat "$MOUNT_LOG" >&2
  exit 1
fi
if grep -Eq '<[^>]+/rootfs/(tmp|run)>' "$MOUNT_LOG"; then
  echo "FAIL case C mount log mentions tmp or run" >&2
  cat "$MOUNT_LOG" >&2
  exit 1
fi
if ! grep -Fq 'DIR tmp=OK' "$OUTC" || ! grep -Fq 'DIR run=OK' "$OUTC"; then
  echo "FAIL case C plain dirs not OK" >&2
  cat "$OUTC" >&2
  exit 1
fi
echo "PASS case C remediate keeps tmp and run sockets"

# Case D: failed kill / missing pid must be STOP_FAILED
printf '%s\n' '999991 100 xfdesktop xfdesktop' > "$FIX/deadps.txt"
OUTD2="$TMP/cased.txt"
set +e
PATH="$FIX/bin:$PATH" bash "$HC" --low-memory-mode enable \
  --rootfs "$FIX/rootfs" --proc-dir "$FIX/proc" --mounts "$FIX/mounts" --meminfo "$FIX/meminfo" \
  --ps-file "$FIX/deadps.txt" --data-dir "$TMP" --state-file "$TMP/cased.state" > "$OUTD2" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'STOP_FAILED' "$OUTD2" || grep -Fq 'STOPPED pid=999991' "$OUTD2"; then
  echo "FAIL case D rc=$rc" >&2
  cat "$OUTD2" >&2
  exit 1
fi
echo "PASS case D failed stop is STOP_FAILED"

# Case E: restore hook that does not bring process back
printf '%s\t%s\t%s\n' '999992' 'tumblerd' 'tumblerd' > "$TMP/casee.state"
cat > "$FIX/bin/restore-noop" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod 755 "$FIX/bin/restore-noop"
OUTE="$TMP/casee.txt"
set +e
RUSTDESK_LOW_MEM_RESTORE_CMD="$FIX/bin/restore-noop" PATH="$FIX/bin:$PATH" bash "$HC" --low-memory-mode disable \
  --rootfs "$FIX/rootfs" --proc-dir "$FIX/proc" --mounts "$FIX/mounts" --meminfo "$FIX/meminfo" \
  --ps-file "$FIX/deadps.txt" --data-dir "$TMP" --state-file "$TMP/casee.state" > "$OUTE" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'RESTORE_FAILED comm=tumblerd' "$OUTE" || grep -Fq 'RESTORED comm=tumblerd' "$OUTE"; then
  echo "FAIL case E rc=$rc" >&2
  cat "$OUTE" >&2
  exit 1
fi
echo "PASS case E failed restore is RESTORE_FAILED"

echo "KALI_CHROOT_HEALTHCHECK_REMEDIATE_BIST=PASS"
