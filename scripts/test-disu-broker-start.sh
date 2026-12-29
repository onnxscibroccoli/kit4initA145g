#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
trap 'rc=$?; if [ "$rc" -eq 0 ]; then rm -rf "$T"; else echo TEST_TMP="$T" >&2; fi; exit "$rc"' EXIT
pass=0
ok() { pass=$((pass+1)); echo "ok $pass - $1"; }
fail() { echo "not ok - $1" >&2; exit 1; }

bash -n "$ROOT/tests/test-kali-disu-uid0-live.sh"

mkdir -p "$T/base" "$T/bin"
printf 'jar-fixture\n' > "$T/jar"
printf 'lib-fixture\n' > "$T/lib"
cat > "$T/bin/disu-ctl" <<'CTL'
#!/bin/sh
[ "$1" = status ] || exit 64
if [ "$FAKE_HEALTHY" = 1 ] || [ -e "$FAKE_STARTED" ]; then
  printf '%s\n' "admin_uid=10347 manager_uid=10411 allow_all_cli=false grants=3 transport=app_process"
  exit 0
fi
echo "unavailable"
exit 1
CTL
cat > "$T/fake-dirtyinit" <<'DINIT'
#!/bin/sh
cmd="$1"; shift
[ -n "$FAKE_DINIT_LOG" ] && printf '%s\n' "$cmd $*" >> "$FAKE_DINIT_LOG"
case "$cmd" in
  id) echo "uid=0(root) gid=0(root) context=u:r:init:s0"; exit 0 ;;
  ls)
    path="$2"
    [ -e "$path" ] && exit 0 || exit 1
    ;;
  ps)
    if [ "$FAKE_PROCESS" = 1 ]; then
      echo "123 app_process org.onnxscibroccoli.disu.DisuBroker"
    else
      echo "no broker process"
    fi
    exit 0
    ;;
  sha256sum) sha256sum "$1"; exit $? ;;
  cp) cp "$1" "$2"; exit $? ;;
  chmod) chmod "$1" "$2"; exit $? ;;
  *) exit 64 ;;
esac
DINIT
cat > "$T/fake-root-su" <<'ROOTSU'
#!/bin/sh
[ "$1" = "-M" ] && [ "$2" = "-c" ] || exit 64
cmd="$3"
[ -n "$FAKE_ROOT_LOG" ] && printf '%s\n' "$cmd" >> "$FAKE_ROOT_LOG"
if [ "$cmd" = "cat /proc/net/unix" ]; then
  [ -n "$FAKE_UNIX_SOCKET_ENTRY" ] && echo "$FAKE_UNIX_SOCKET_ENTRY"
  exit 0
fi
kill() { [ "$FAKE_PID_LIVE" = 1 ]; }
eval "$cmd"
ROOTSU
cat > "$T/fake-dexec" <<'DEXEC'
#!/bin/sh
printf 'stable-dexec %s\n' "$*" >> "$FAKE_DEXEC_BIN_LOG"
if [ "$1" = dexec ] && [ "$2" = -d ] && [ "$3" = toolbox ] &&
   [ "$4" = /system/bin/sh ] && [ "$5" = -c ]; then
  if [ "$FAKE_ENTRYPOINT_BLOCK" = 1 ]; then
    echo "SELinux entrypoint check failed" >&2
    exit 1
  fi
  if [ "$FAKE_ENTRYPOINT_BLOCK" = 2 ]; then
    echo "relay permission denied" >&2
    exit 1
  fi
  exit 0
fi
if [ "$1" = dexec ] && [ "$2" = -d ] && [ "$3" = toolbox ] &&
   [ "$4" = /system/bin/sh ]; then
  printf '%s\n' "$*" > "$FAKE_DEXEC_ARGS"
  python3 - "$DISU_SOCKET" <<'PYTHON'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PYTHON
  touch "$FAKE_STARTED"
  exit 0
fi
if [ "$1" = dexec ] && [ "$2" = -d ] && [ "$3" = zygote ] &&
   [ "$4" = /system/bin/app_process ]; then
  printf '%s\n' "$*" > "$FAKE_DEXEC_ARGS"
  python3 - "$DISU_SOCKET" <<'PYTHON'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PYTHON
  touch "$FAKE_STARTED"
  exit 0
fi
exit 64
DEXEC
chmod +x "$T/bin/disu-ctl" "$T/fake-dirtyinit" "$T/fake-root-su" "$T/fake-dexec"
grep -Fq 'EXPECTED_JAR=3fce54b3251db6b263c5e70ce28e819407b295fa1d9c2bdd080db0d0d7a98fe0' "$ROOT/scripts/disu-broker-start" || fail "broker helper is not pinned to the CI-built property-aware DEX"
grep -Fq 'EXPECTED_LIB=f2bb0e539d65af52e38672151d8a9545745be77df5f6a64fcb1b5259490d5869' "$ROOT/scripts/disu-broker-start" || fail "broker helper PTY library pin changed unexpectedly"
ok "broker and PTY artifacts are pinned to verified CI SHA-256 values"

JAR_HASH="$(sha256sum "$T/jar" | awk '{print $1}')"
LIB_HASH="$(sha256sum "$T/lib" | awk '{print $1}')"
COMMON_ENV="DISU_DIRTYINIT=$T/fake-dirtyinit DISU_DEXEC_BIN=$T/fake-dexec DISU_ROOT_SU=$T/fake-root-su FAKE_ROOT_LOG=$T/root.log FAKE_DINIT_LOG=$T/dinit.log FAKE_DEXEC_BIN_LOG=$T/dexec-bin.log DISU_ADMIN_UID=10347 DISU_CTL=$T/bin/disu-ctl DISU_BASE=$T/base DISU_SOCKET=$T/base/su.sock DISU_PIDFILE=$T/base/dirtyinit-sud.pid DISU_BROKER_JAR=$T/jar DISU_PTY_LIBRARY=$T/lib DISU_BROKER_JAR_SHA256=$JAR_HASH DISU_PTY_LIB_SHA256=$LIB_HASH DISU_LAUNCHER_DEST=$T/base/launch.sh FAKE_STARTED=$T/started FAKE_DEXEC_ARGS=$T/dexec.args"

# Healthy broker: no relay, root inspection or DEXEC is invoked.
python3 - "$T/base/su.sock" <<'PY'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PY
env $COMMON_ENV FAKE_HEALTHY=1 bash "$ROOT/scripts/disu-broker-start" >/dev/null || fail "healthy broker should be a no-op"
[ ! -e "$T/dinit.log" ] && [ ! -e "$T/root.log" ] && ok "healthy broker no-op leaves relay, root and process state untouched" || fail "healthy path invoked privileged inspection"
rm -f "$T/base/su.sock"

# Current DEXEC entrypoint gate: fall back to app_process's valid zygote entrypoint.
env $COMMON_ENV DISU_ROOT_SU= KSU_SU_BIN="$T/fake-root-su" FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=0 FAKE_ENTRYPOINT_BLOCK=1 bash "$ROOT/scripts/disu-broker-start" >"$T/fallback.log" || fail "entrypoint rejection should use zygote app_process fallback"
grep -q 'launch_mode=zygote-app-process' "$T/fallback.log" || fail "zygote fallback mode not recorded"
grep -q '^dexec -d zygote /system/bin/app_process' "$T/dexec.args" || fail "fallback did not use the zygote app_process entrypoint"
grep -q -- '-Ddisu.base=' "$T/dexec.args" || fail "fallback omitted broker base property"
grep -q -- '-Ddisu.pty.library=' "$T/dexec.args" || fail "fallback omitted PTY library property"
grep -q -- '--admin-uid 10347' "$T/dexec.args" || fail "fallback omitted admin UID"
[ ! -e "$T/base/launch.sh" ] && ok "current DEXEC uses app_process directly without an invalid shell entrypoint" || fail "fallback unnecessarily staged shell launcher"
rm -f "$T/base/su.sock" "$T/started" "$T/dexec.args" "$T/dexec-bin.log" "$T/dinit.log" "$T/root.log"

# Older DEXEC builds retain the historical toolbox + shell launcher.
env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=0 FAKE_ENTRYPOINT_BLOCK=0 bash "$ROOT/scripts/disu-broker-start" >"$T/historical.log" || fail "historical toolbox entrypoint should remain supported"
grep -q 'launch_mode=toolbox-shell' "$T/historical.log" || fail "historical launch mode not recorded"
grep -q -- '-d toolbox /system/bin/sh' "$T/dexec.args" || fail "historical toolbox launcher was not used"
[ -e "$T/base/launch.sh" ] && ok "historical toolbox DEXEC path remains supported and hash-stages its launcher" || fail "historical launcher was not staged"
rm -f "$T/base/su.sock" "$T/base/dirtyinit-sud.pid" "$T/base/launch.sh" "$T/started" "$T/dexec.args" "$T/dexec-bin.log" "$T/dinit.log" "$T/root.log"

# A socket inode without a PID file is ambiguous and must remain untouched.
python3 - "$T/base/su.sock" <<'PY'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PY
if env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=0 FAKE_ENTRYPOINT_BLOCK=1 bash "$ROOT/scripts/disu-broker-start" >/dev/null 2>&1; then fail "socket without PID evidence must fail closed"; fi
[ -S "$T/base/su.sock" ] || fail "ambiguous socket was removed"
ok "socket without PID evidence is preserved"
rm -f "$T/base/su.sock" "$T/dinit.log" "$T/root.log"

# A kernel-visible socket remains protected even when the PID appears dead.
python3 - "$T/base/su.sock" <<'PY'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PY
printf '123\n' > "$T/base/dirtyinit-sud.pid"
if env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=0 FAKE_PID=123 FAKE_UNIX_SOCKET_ENTRY="$T/base/su.sock" FAKE_ENTRYPOINT_BLOCK=1 bash "$ROOT/scripts/disu-broker-start" >/dev/null 2>&1; then fail "kernel-visible socket must fail closed"; fi
[ -S "$T/base/su.sock" ] || fail "kernel-visible socket was removed"
ok "kernel-visible socket blocks stale cleanup"
rm -f "$T/base/su.sock" "$T/base/dirtyinit-sud.pid" "$T/dinit.log" "$T/root.log"

# Reboot-stale endpoint: no broker, no kernel listener, numeric dead PID.
python3 - "$T/base/su.sock" <<'PY'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PY
printf '8854\n' > "$T/base/dirtyinit-sud.pid"
env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=0 FAKE_ENTRYPOINT_BLOCK=1 bash "$ROOT/scripts/disu-broker-start" >"$T/reclaim.log" || fail "proven stale endpoint should be reclaimed and broker started"
grep -q 'DISU_STALE_ENDPOINT_RECLAIMED pid=8854' "$T/reclaim.log" || fail "stale endpoint reclaim was not logged"
[ -S "$T/base/su.sock" ] && [ ! -e "$T/base/dirtyinit-sud.pid" ] && [ -e "$T/started" ] && ok "proven reboot-stale endpoint reclaimed through KernelSU before broker start" || fail "stale endpoint recovery did not complete"
rm -f "$T/base/su.sock" "$T/started" "$T/dexec.args" "$T/dexec-bin.log" "$T/dinit.log" "$T/root.log"

# A stale PID file without a socket is also reclaimed only after a dead-PID check.
printf '8855\n' > "$T/base/dirtyinit-sud.pid"
env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=0 FAKE_ENTRYPOINT_BLOCK=1 bash "$ROOT/scripts/disu-broker-start" >"$T/pid-reclaim.log" || fail "dead PID-only endpoint should be reclaimed"
grep -q 'DISU_STALE_PID_RECLAIMED pid=8855' "$T/pid-reclaim.log" || fail "stale PID-only reclaim was not logged"
[ ! -e "$T/base/dirtyinit-sud.pid" ] && ok "dead PID-only endpoint reclaimed" || fail "stale PID file remained"
rm -f "$T/base/su.sock" "$T/started" "$T/dexec.args" "$T/dexec-bin.log" "$T/dinit.log" "$T/root.log"

# Orphan broker process: refuse to create a second daemon without a healthy socket.
if env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=1 FAKE_PID_LIVE=0 FAKE_ENTRYPOINT_BLOCK=1 bash "$ROOT/scripts/disu-broker-start" >/dev/null 2>&1; then fail "orphan broker process must fail closed"; fi
ok "orphan broker process blocks duplicate start"
rm -f "$T/dinit.log" "$T/root.log"

# Live PID file: do not assume a missing socket means the recorded process is stale.
printf '123\n' > "$T/base/dirtyinit-sud.pid"
if env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=1 FAKE_ENTRYPOINT_BLOCK=1 bash "$ROOT/scripts/disu-broker-start" >/dev/null 2>&1; then fail "live PID file must fail closed"; fi
[ -e "$T/base/dirtyinit-sud.pid" ] || fail "live PID file was removed"
ok "live PID-file process blocks duplicate start"

# Do not reinterpret arbitrary DEXEC failures as an entrypoint incompatibility.
rm -f "$T/base/dirtyinit-sud.pid"
if env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=0 FAKE_ENTRYPOINT_BLOCK=2 bash "$ROOT/scripts/disu-broker-start" >/dev/null 2>&1; then fail "unexpected DEXEC failure must not trigger fallback"; fi
[ ! -e "$T/started" ] || fail "unexpected DEXEC failure started a broker"
ok "unexpected DEXEC failures remain fail-closed"

echo "DISU_BROKER_START_TEST_PASS checks=$pass"
