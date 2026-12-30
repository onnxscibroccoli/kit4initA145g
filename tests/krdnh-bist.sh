#!/usr/bin/env bash
# Fake-su BIST for scripts/krdnh (one-shot post-boot Kali + RustDesk reinit).
# Hermetic: every path is redirected into a temporary fixture; no real su, mount,
# port, or process on this host is touched.
set -Eeuo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/krdnh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FAILS=0

pass() { echo "PASS $*"; }
fail() { echo "FAIL $*" >&2; FAILS=$((FAILS + 1)); }
assert_has() { if grep -Fq -- "$2" "$1"; then pass "$3"; else fail "$3 (missing: $2)"; sed 's/^/    | /' "$1" >&2; fi; }
assert_not() { if grep -Fq -- "$2" "$1"; then fail "$3 (unexpected: $2)"; else pass "$3"; fi; }

bash -n "$SCRIPT"
[ -x "$SCRIPT" ] && pass "scripts/krdnh is executable" || fail "scripts/krdnh not executable"
head -n 1 "$SCRIPT" | grep -Fxq '#!/usr/bin/env bash' && pass "portable shebang" || fail "shebang"
if grep -Eq '[0-9]{9,10}' "$SCRIPT"; then fail "possible RustDesk ID literal in scripts/krdnh"; else pass "no ID-like literals"; fi

FIX="$TMP/fix"
ROOTFS="$FIX/rootfs"
THOME="$FIX/termux-home"
TPREFIX="$FIX/prefix"
REPO="$THOME/kit4initA145g-rustdesk"
MOCK="$FIX/bin"
STATE="$FIX/state"
PORTS="$STATE/ports"
MOUNTS="$STATE/mounts"
LOG="$STATE/actions.log"

new_fixture() {
  rm -rf "$FIX"
  mkdir -p "$ROOTFS/dev" "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/root/.config/tigervnc" \
    "$ROOTFS/tmp/.X11-unix" "$ROOTFS/tmp/RustDesk-0" \
    "$THOME/.local/libexec/rustdesk-server" "$THOME/.local/share/broccoli-local-remote/server" \
    "$THOME/.local/state/rustdesk-desktop" "$REPO/scripts" "$TPREFIX/bin" "$TPREFIX/var/service" \
    "$MOCK" "$STATE" "$PORTS"
  : >"$MOUNTS"
  : >"$LOG"
  printf 'boot-fixture\n' >"$STATE/boot_id"
  printf 'synthetic-public-key-fixture\n' >"$THOME/.local/share/broccoli-local-remote/server/id_ed25519.pub"
  cp "$ROOT/scripts/nethunter-rustdesk-xstartup.sh" "$REPO/scripts/"
  ln -sf /bin/bash "$TPREFIX/bin/bash"
  ln -sf "$(command -v nohup)" "$TPREFIX/bin/nohup"
  for t in touch rm mkdir cp chmod ln readlink grep cat sleep; do ln -sf "$(command -v $t)" "$TPREFIX/bin/$t"; done

  cat >"$MOCK/su" <<'EOF'
#!/usr/bin/env bash
# fake su: records and runs the -c command with fixture mocks on PATH.
echo "SU $*" >>"$KRDNH_TEST_LOG"
while [ "$#" -gt 0 ]; do
  case "$1" in
    -M|-m) shift ;;
    -c) shift; break ;;
    *) shift ;;
  esac
done
cmd="$*"
# kill is a bash builtin; route it to the fixture mock.
mockbin="$(dirname "$0")"
cmd="${cmd//kill -TERM/$mockbin/kill -TERM}"
exec bash -c "$cmd"
EOF

  cat >"$MOCK/mount" <<'EOF'
#!/usr/bin/env bash
echo "MOUNT $*" >>"$KRDNH_TEST_LOG"
target="$(printf '%s\n' "$@" | tail -n 1)"
fstype=none
opts=""
prev=""
for a in "$@"; do
  case "$prev" in
    -t) fstype="$a" ;;
    -o) opts="$a" ;;
  esac
  prev="$a"
done
if [[ "$opts" == remount,* ]]; then
  # Model an in-place remount: replace the existing mount record rather than
  # adding another devpts instance.
  opts="$(printf '%s' "$opts" | sed 's/^remount,//')"
  tmp="$KRDNH_TEST_MOUNTS.tmp"
  awk -v target="$target" '$2 != target {print}' "$KRDNH_TEST_MOUNTS" >"$tmp"
  mv "$tmp" "$KRDNH_TEST_MOUNTS"
  fstype=devpts
  opts="rw,$opts"
elif [ "$fstype" = devpts ]; then
  opts="rw,$opts"
else
  [ -n "$opts" ] || opts=rw
fi
[ "$fstype" = none ] && fstype=bind
printf '%s %s %s %s 0 0\n' "$fstype" "$target" "$fstype" "$opts" >>"$KRDNH_TEST_MOUNTS"
EOF

  cat >"$MOCK/chroot" <<'EOF'
#!/usr/bin/env bash
echo "CHROOT $*" >>"$KRDNH_TEST_LOG"
case "$*" in
  *xdpyinfo*) [ -e "$KRDNH_TEST_STATE/x11" ] && exit 0 || exit 1 ;;
  *"--server"*) touch "$KRDNH_TEST_STATE/rdserver"; exit 0 ;;
esac
exit 0
EOF

  cat >"$MOCK/ps" <<'EOF'
#!/usr/bin/env bash
echo "PS $*" >>"$KRDNH_TEST_LOG"
if [[ "$*" == *stat* ]]; then
  [ -e "$KRDNH_TEST_STATE/rdserver" ] && echo "42001 S rustdesk /usr/share/rustdesk/rustdesk --server"
  [ -e "$KRDNH_TEST_STATE/hbbs" ] && echo "41001 S hbbs /fixture/hbbs -p 21116 -r 127.0.0.1:21117"
  [ -e "$KRDNH_TEST_STATE/hbbr" ] && echo "41002 S hbbr /fixture/hbbr -p 21117 -k x"
else
  [ -e "$KRDNH_TEST_STATE/rdserver" ] && echo "42001 rustdesk /usr/share/rustdesk/rustdesk --server"
  [ -e "$KRDNH_TEST_STATE/hbbs" ] && echo "41001 hbbs /fixture/hbbs -p 21116 -r 127.0.0.1:21117"
  [ -e "$KRDNH_TEST_STATE/hbbr" ] && echo "41002 hbbr /fixture/hbbr -p 21117 -k x"
fi
exit 0
EOF

  cat >"$MOCK/kill" <<'EOF'
#!/usr/bin/env bash
echo "KILL $*" >>"$KRDNH_TEST_LOG"
for p in "$@"; do
  case "$p" in
    42001) rm -f "$KRDNH_TEST_STATE/rdserver" ;;
    41001) rm -f "$KRDNH_TEST_STATE/hbbs" "$KRDNH_TEST_PORTS/21116" ;;
    41002) rm -f "$KRDNH_TEST_STATE/hbbr" "$KRDNH_TEST_PORTS/21117" ;;
  esac
done
exit 0
EOF

  cat >"$MOCK/df" <<'EOF'
#!/usr/bin/env bash
pct="$(cat "$KRDNH_TEST_STATE/dfpct" 2>/dev/null || echo 50)"
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
echo "/dev/block 100000000 50000000 1457160 ${pct}% /data"
EOF

  cat >"$MOCK/termux-wake-lock" <<'EOF'
#!/usr/bin/env bash
echo "WAKELOCK" >>"$KRDNH_TEST_LOG"
EOF

  for d in hbbs hbbr; do
    port=21116; [ "$d" = hbbr ] && port=21117
    cat >"$THOME/.local/libexec/rustdesk-server/$d" <<EOF
#!/usr/bin/env bash
echo "START_$d \$* ALWAYS_USE_RELAY=\${ALWAYS_USE_RELAY:-unset} cwd=\$PWD" >>"\$KRDNH_TEST_LOG"
touch "\$KRDNH_TEST_STATE/$d" "\$KRDNH_TEST_PORTS/$port"
EOF
    chmod 755 "$THOME/.local/libexec/rustdesk-server/$d"
  done

  cat >"$REPO/scripts/kit-nethunter" <<'EOF'
#!/usr/bin/env bash
printf "KIT argc=%s |" "$#" >>"$KRDNH_TEST_LOG"; printf " <%s>" "$@" >>"$KRDNH_TEST_LOG"; echo >>"$KRDNH_TEST_LOG"
case "$*" in
  *"vncserver -kill :1"*) rm -f "$KRDNH_TEST_STATE/x11" ;;
  *"vncserver :1"*) touch "$KRDNH_TEST_STATE/x11" ;;
esac
EOF
  chmod 755 "$REPO/scripts/kit-nethunter"

  cat >"$REPO/scripts/stop-nethunter-xfce-session.sh" <<'EOF'
#!/usr/bin/env bash
echo "STOP_XFCE" >>"$KRDNH_TEST_LOG"
EOF
  chmod 755 "$MOCK/su" "$MOCK/mount" "$MOCK/chroot" "$MOCK/ps" "$MOCK/kill" "$MOCK/df" "$MOCK/termux-wake-lock"
}

mark_running() {
  touch "$STATE/x11" "$STATE/rdserver" "$STATE/hbbs" "$STATE/hbbr" "$PORTS/21116" "$PORTS/21117"
  printf 'proc %s/proc proc rw 0 0\n' "$ROOTFS" >>"$MOUNTS"
  printf 'sysfs %s/sys sysfs rw 0 0\n' "$ROOTFS" >>"$MOUNTS"
  printf 'devpts %s/dev/pts devpts rw,newinstance,mode=620,ptmxmode=666,gid=5 0 0\n' "$ROOTFS" >>"$MOUNTS"
  ln -sfn pts/ptmx "$ROOTFS/dev/ptmx"
}

run_krdnh() {
  env -i PATH="$MOCK:$TPREFIX/bin:/usr/bin:/bin" HOME="$THOME" \
    KRDNH_TERMUX_HOME="$THOME" KRDNH_PREFIX="$TPREFIX" KRDNH_ROOTFS="$ROOTFS" KRDNH_REPO="$REPO" \
    KRDNH_SU="$MOCK/su" KRDNH_MOUNTS="$MOUNTS" KRDNH_PORT_STATE="$PORTS" \
    KRDNH_BOOT_ID_FILE="$STATE/boot_id" KRDNH_DATA_PATH="$FIX/data" \
    KRDNH_WAIT_TRIES=4 KRDNH_SLEEP=0.05 \
    KRDNH_TEST_LOG="$LOG" KRDNH_TEST_STATE="$STATE" KRDNH_TEST_PORTS="$PORTS" KRDNH_TEST_MOUNTS="$MOUNTS" \
    bash "$SCRIPT" "$@"
}

snapshot() { (cd "$FIX" && find . -path ./state/actions.log -prune -o -print | sort; cat state/mounts; readlink "$ROOTFS/dev/ptmx" 2>/dev/null || true) | sha256sum | cut -d' ' -f1; }

# ---------------------------------------------------------------- --help
new_fixture
if run_krdnh --help >"$TMP/help.out" 2>&1; then pass "--help exit 0"; else fail "--help exit"; fi
assert_has "$TMP/help.out" "--dry-run" "--help lists --dry-run"
assert_has "$TMP/help.out" "--restart" "--help lists --restart"
[ ! -s "$LOG" ] && pass "--help runs no su" || fail "--help invoked su"

# ---------------------------------------------------------------- cold status (read-only)
new_fixture
before="$(snapshot)"
if run_krdnh --status >"$TMP/status-cold.out" 2>&1; then fail "--status cold should be NOT_READY"; else pass "--status cold exits nonzero"; fi
after="$(snapshot)"
[ "$before" = "$after" ] && pass "--status cold changes nothing" || fail "--status cold mutated fixture"
assert_has "$TMP/status-cold.out" "HBBS=STOPPED" "cold status hbbs stopped"
assert_has "$TMP/status-cold.out" "DEVPTS=MISSING" "cold status devpts missing"
assert_has "$TMP/status-cold.out" "PTMX=MISSING" "cold status ptmx missing"
assert_has "$TMP/status-cold.out" "XVNC_1=STOPPED" "cold status xvnc stopped"
assert_has "$TMP/status-cold.out" "KRDNH_STATUS=NOT_READY" "cold status not ready"
assert_not "$LOG" "MOUNT " "cold status mounts nothing"
assert_not "$LOG" "START_hbbs" "cold status starts nothing"

# ---------------------------------------------------------------- dry-run cold (no mutations)
new_fixture
before="$(snapshot)"
run_krdnh --dry-run >"$TMP/dry.out" 2>&1 || true
after="$(snapshot)"
[ "$before" = "$after" ] && pass "--dry-run changes nothing" || fail "--dry-run mutated fixture"
assert_has "$TMP/dry.out" "ALWAYS_USE_RELAY=N" "dry-run shows hbbs ALWAYS_USE_RELAY=N"
assert_has "$TMP/dry.out" "-p 21116 -r 127.0.0.1:21117" "dry-run shows hbbs flags"
assert_has "$TMP/dry.out" "hbbr" "dry-run shows hbbr"
assert_has "$TMP/dry.out" "newinstance,mode=620,ptmxmode=666,gid=5" "dry-run shows devpts options"
assert_has "$TMP/dry.out" "ln -s pts/ptmx" "dry-run shows ptmx symlink"
assert_has "$TMP/dry.out" "kit-nethunter start --mode proot" "dry-run shows PRoot Xvnc start"
assert_has "$TMP/dry.out" "vncserver :1 -localhost yes" "dry-run shows vncserver :1"
assert_has "$TMP/dry.out" "rustdesk --server" "dry-run shows chroot rustdesk --server"
assert_has "$TMP/dry.out" "DRY_RUN=DONE changes=0" "dry-run done marker"
assert_not "$LOG" "MOUNT " "dry-run mounts nothing"
assert_not "$LOG" "START_hbbs" "dry-run starts no hbbs"
assert_not "$LOG" "KIT " "dry-run starts no desktop"
assert_not "$LOG" "WAKELOCK" "dry-run takes no wake lock"

# ---------------------------------------------------------------- cold boot default run
new_fixture
if run_krdnh >"$TMP/cold.out" 2>&1; then pass "cold run exit 0"; else fail "cold run exit"; sed 's/^/    | /' "$TMP/cold.out" >&2; fi
assert_has "$LOG" "WAKELOCK" "cold run takes wake lock"
assert_has "$LOG" "START_hbbs -p 21116 -r 127.0.0.1:21117 ALWAYS_USE_RELAY=N" "cold run starts hbbs with proven flags"
assert_has "$LOG" "broccoli-local-remote/server" "hbbs runs in server dir (keys/DB preserved)"
assert_has "$LOG" "START_hbbr -p 21117 -k" "cold run starts hbbr with existing key"
assert_has "$LOG" "mount --bind" "cold run binds /proc"
assert_has "$LOG" "devpts -o newinstance,mode=620,ptmxmode=666,gid=5 devpts $ROOTFS/dev/pts" "cold run mounts devpts with live options"
[ "$(readlink "$ROOTFS/dev/ptmx")" = "pts/ptmx" ] && pass "cold run links /dev/ptmx -> pts/ptmx" || fail "ptmx symlink"
assert_has "$LOG" "start --mode proot" "cold run starts PRoot desktop"
assert_has "$LOG" "vncserver :1 -localhost yes -SecurityTypes None -geometry 1280x720 -depth 24 -xstartup /root/.config/tigervnc/xstartup-rustdesk-server" "cold run uses proven vncserver command"
assert_has "$LOG" "rustdesk --server" "cold run starts chroot rustdesk --server"
assert_has "$LOG" "DISPLAY=:1" "rustdesk --server uses DISPLAY=:1"
assert_has "$TMP/cold.out" "KRDNH_STATUS=READY" "cold run ends READY"
assert_has "$TMP/cold.out" "Open RustDesk app (Use WebSocket = OFF)." "reminder line"
l_hbbs=$(grep -n 'START_hbbs' "$LOG" | head -1 | cut -d: -f1)
l_hbbr=$(grep -n 'START_hbbr' "$LOG" | head -1 | cut -d: -f1)
l_pts=$(grep -n 'newinstance' "$LOG" | head -1 | cut -d: -f1)
l_vnc=$(grep -n 'vncserver :1 -localhost' "$LOG" | head -1 | cut -d: -f1)
l_srv=$(grep 'CHROOT' "$LOG" | grep -n -- '--server' | head -1 | cut -d: -f1)
l_srv=$(grep -n 'CHROOT .*--server' "$LOG" | head -1 | cut -d: -f1)
if [ -n "$l_srv" ] && [ "$l_hbbs" -lt "$l_hbbr" ] && [ "$l_hbbr" -lt "$l_pts" ] && [ "$l_pts" -lt "$l_vnc" ] && [ "$l_vnc" -lt "$l_srv" ]; then
  pass "startup order hbbs -> hbbr -> devpts -> Xvnc :1 -> rustdesk --server"
else
  fail "startup order ($l_hbbs $l_hbbr $l_pts $l_vnc $l_srv)"
fi
if grep -Eq "MOUNT .* /dev( |$)|MOUNT .* /dev/pts( |$)" "$LOG"; then fail "mounted over Android /dev"; else pass "never mounts Android /dev"; fi

# ---------------------------------------------------------------- already running (idempotent)
: >"$LOG"
if run_krdnh >"$TMP/warm.out" 2>&1; then pass "warm run exit 0"; else fail "warm run exit"; sed 's/^/    | /' "$TMP/warm.out" >&2; fi
assert_has "$TMP/warm.out" "HBBS=ALREADY_RUNNING" "warm run keeps hbbs"
assert_has "$TMP/warm.out" "HBBR=ALREADY_RUNNING" "warm run keeps hbbr"
assert_has "$TMP/warm.out" "DEVPTS=OPTIONS_VERIFIED" "warm run keeps valid devpts options"
assert_has "$TMP/warm.out" "PTMX=ALREADY_LINKED" "warm run keeps ptmx"
assert_has "$TMP/warm.out" "XVNC_1=ALREADY_RUNNING" "warm run keeps Xvnc :1"
assert_has "$TMP/warm.out" "RUSTDESK_SERVER=ALREADY_RUNNING" "warm run keeps rustdesk --server"
assert_not "$LOG" "START_hbbs" "warm run does not duplicate hbbs"
assert_not "$LOG" "START_hbbr" "warm run does not duplicate hbbr"
assert_not "$LOG" "MOUNT " "warm run does not remount"
assert_not "$LOG" "vncserver" "warm run does not restart Xvnc"
assert_not "$LOG" "KILL" "warm run kills nothing"
assert_not "$LOG" "STOP_XFCE" "warm run stops no desktop"
[ "$(grep -c " $ROOTFS/dev/pts " "$MOUNTS")" = 1 ] && pass "devpts mounted once" || fail "devpts duplicated"

# ---------------------------------------------------------------- remount unusable inherited devpts in place
new_fixture
mark_running
sed -i 's/rw,newinstance,mode=620,ptmxmode=666,gid=5/rw,mode=600,ptmxmode=000,gid=5/' "$MOUNTS"
: >"$LOG"
if run_krdnh >"$TMP/remount.out" 2>&1; then pass "bad devpts options repaired"; else fail "bad devpts repair exit"; sed 's/^/    | /' "$TMP/remount.out" >&2; fi
assert_has "$TMP/remount.out" "DEVPTS=RECONFIGURING_EXISTING_MOUNT options=rw,mode=600,ptmxmode=000,gid=5" "detects inherited bad devpts options"
assert_has "$TMP/remount.out" "DEVPTS=REPAIRED mode=620 ptmxmode=666 gid=5" "reports devpts remount repair"
assert_has "$LOG" "MOUNT -o remount,mode=620,ptmxmode=666,gid=5 $ROOTFS/dev/pts" "remounts existing devpts in place"
assert_not "$LOG" "MOUNT -t devpts" "does not create a duplicate devpts instance during repair"
[ "$(grep -c " $ROOTFS/dev/pts " "$MOUNTS")" = 1 ] && pass "remount preserves one devpts instance" || fail "remount duplicated devpts"
assert_has "$TMP/remount.out" "KRDNH_STATUS=READY" "repaired devpts restores ready status"

# ---------------------------------------------------------------- status running (read-only)
before="$(snapshot)"
if run_krdnh --status >"$TMP/status-warm.out" 2>&1; then pass "--status running exit 0"; else fail "--status running exit"; sed 's/^/    | /' "$TMP/status-warm.out" >&2; fi
after="$(snapshot)"
[ "$before" = "$after" ] && pass "--status running changes nothing" || fail "--status running mutated fixture"
assert_has "$TMP/status-warm.out" "KRDNH_STATUS=READY" "running status ready"
assert_has "$TMP/status-warm.out" "PTMX=OK" "running status ptmx ok"

# ---------------------------------------------------------------- --restart
: >"$LOG"
if run_krdnh --restart >"$TMP/restart.out" 2>&1; then pass "--restart exit 0"; else fail "--restart exit"; sed 's/^/    | /' "$TMP/restart.out" >&2; fi
assert_has "$TMP/restart.out" "RUSTDESK_SERVER=STOPPED" "restart stops rustdesk --server"
assert_has "$TMP/restart.out" "XVNC_1=STOPPED" "restart stops Xvnc :1"
assert_has "$TMP/restart.out" "HBBS=STOPPED" "restart stops hbbs"
assert_has "$TMP/restart.out" "HBBR=STOPPED" "restart stops hbbr"
assert_has "$LOG" "START_hbbs" "restart starts hbbs again"
assert_has "$LOG" "START_hbbr" "restart starts hbbr again"
assert_has "$LOG" "vncserver :1 -localhost" "restart starts Xvnc again"
assert_has "$TMP/restart.out" "DEVPTS=OPTIONS_VERIFIED" "restart keeps valid devpts options"
assert_has "$TMP/restart.out" "PTMX=ALREADY_LINKED" "restart keeps ptmx"
assert_not "$LOG" "MOUNT " "restart does not touch mounts"
assert_has "$TMP/restart.out" "KRDNH_STATUS=READY" "restart ends READY"

# ---------------------------------------------------------------- storage warning does not abort
new_fixture
echo 98 >"$STATE/dfpct"
if run_krdnh >"$TMP/full.out" 2>&1; then pass "98% /data run exit 0"; else fail "98% /data aborted"; sed 's/^/    | /' "$TMP/full.out" >&2; fi
assert_has "$TMP/full.out" "WARNING: /data is 98% full" "storage warning printed"
assert_has "$TMP/full.out" "KRDNH_STATUS=READY" "storage warning does not block startup"

# ---------------------------------------------------------------- gated runit wrapper bypassed without writing boot authorization
new_fixture
mkdir -p "$TPREFIX/var/service/rustdesk-hbbs/supervise" "$TPREFIX/var/service/rustdesk-hbbr/supervise"
for d in hbbs hbbr; do printf '#!/bin/sh\n# gated by authorized_boot_id\n' >"$TPREFIX/var/service/rustdesk-$d/run"; done
cat >"$MOCK/sv" <<'EOF'
#!/usr/bin/env bash
echo "SV $*" >>"$KRDNH_TEST_LOG"
EOF
chmod 755 "$MOCK/sv"
run_krdnh >"$TMP/gated.out" 2>&1 || true
assert_has "$TMP/gated.out" "RUNIT_WAITING_FOR_BOOT_AUTH" "gated runit detected"
[ ! -e "$THOME/.local/state/rustdesk-desktop/authorized_boot_id" ] && pass "boot authorization marker not written" || fail "wrote authorized_boot_id"
assert_has "$LOG" "START_hbbs" "gated case starts hbbs directly"
assert_not "$LOG" "SV up" "gated case does not sv up"

if [ "$FAILS" -eq 0 ]; then echo "KRDNH_BIST=PASS"; else echo "KRDNH_BIST=FAIL failures=$FAILS"; exit 1; fi
