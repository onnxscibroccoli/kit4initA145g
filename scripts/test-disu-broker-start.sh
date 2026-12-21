#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0
ok() { pass=$((pass+1)); echo "ok $pass - $1"; }
fail() { echo "not ok - $1" >&2; exit 1; }

mkdir -p "$T/base" "$T/bin"
printf 'jar-fixture\n' > "$T/jar"
printf 'lib-fixture\n' > "$T/lib"
cat > "$T/bin/disu-ctl" <<'EOF'
#!/bin/sh
[ "$1" = status ] || exit 64
if [ "$FAKE_HEALTHY" = 1 ] || [ -e "$FAKE_STARTED" ]; then
  printf '%s\n' "admin_uid=10347 manager_uid=10411 allow_all_cli=false grants=3 transport=app_process"
  exit 0
fi
echo "unavailable"
exit 1
EOF
cat > "$T/fake-dirtyinit" <<'EOF'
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
    if [ "$FAKE_PROCESS" = 1 ]; then echo "123 app_process org.onnxscibroccoli.disu.DisuBroker"; else echo "no broker process"; fi
    exit 0
    ;;
  cat)
    if [ "$1" = /proc/net/unix ]; then
      [ -n "$FAKE_UNIX_SOCKET_ENTRY" ] && echo "$FAKE_UNIX_SOCKET_ENTRY"
      exit 0
    fi
    echo "$FAKE_PID"; exit 0 ;;
  rm) rm -f "$@"; exit $? ;;
  status)
    [ "$FAKE_PID_LIVE" = 1 ] && exit 0
    exit 1
    ;;
  sha256sum) sha256sum "$1"; exit $? ;;
  cp) cp "$1" "$2"; exit $? ;;
  chmod) chmod "$1" "$2"; exit $? ;;
  dexec)
    printf '%s\n' "$*" > "$FAKE_DEXEC_ARGS"
    python3 - "$DISU_SOCKET" <<'PY'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PY
    touch "$FAKE_STARTED"
    exit 0
    ;;
  *) exit 64 ;;
esac
EOF
cat > "$T/fake-dexec" <<'EOF'
#!/bin/sh
printf 'stable-dexec %s\n' "$*" >> "$FAKE_DEXEC_BIN_LOG"
exec "$FAKE_DIRTYINIT" "$@"
EOF
chmod +x "$T/bin/disu-ctl" "$T/fake-dirtyinit" "$T/fake-dexec"
JAR_HASH="$(sha256sum "$T/jar" | awk '{print $1}')"
LIB_HASH="$(sha256sum "$T/lib" | awk '{print $1}')"
COMMON_ENV="DISU_DIRTYINIT=$T/fake-dirtyinit DISU_DEXEC_BIN=$T/fake-dexec FAKE_DIRTYINIT=$T/fake-dirtyinit FAKE_DEXEC_BIN_LOG=$T/dexec-bin.log DISU_ADMIN_UID=10347 DISU_CTL=$T/bin/disu-ctl DISU_BASE=$T/base DISU_SOCKET=$T/base/su.sock DISU_PIDFILE=$T/base/dirtyinit-sud.pid DISU_BROKER_JAR=$T/jar DISU_PTY_LIBRARY=$T/lib DISU_BROKER_JAR_SHA256=$JAR_HASH DISU_PTY_LIB_SHA256=$LIB_HASH DISU_LAUNCHER_DEST=$T/base/launch.sh FAKE_STARTED=$T/started FAKE_DEXEC_ARGS=$T/dexec.args FAKE_DINIT_LOG=$T/dinit.log"
# Healthy broker: no relay command or DEXEC is invoked.
python3 - "$T/base/su.sock" <<'PY'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PY
env $COMMON_ENV FAKE_HEALTHY=1 bash "$ROOT/scripts/disu-broker-start" >/dev/null || fail "healthy broker should be a no-op"
[ ! -e "$T/dinit.log" ] && ok "healthy broker no-op leaves relay and process state untouched" || fail "healthy path invoked DirtyInit"
rm -f "$T/base/su.sock" "$T/dinit.log"

# Missing broker: verified artifacts and empty process/socket state allow one daemon start.
env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=0 FAKE_PID= bash "$ROOT/scripts/disu-broker-start" >/dev/null || fail "missing broker should start through DEXEC"
[ -e "$T/base/launch.sh" ] && ok "launcher staged with hash verification" || fail "launcher not staged"
grep -q -- '-d toolbox /system/bin/sh' "$T/dexec.args" && ok "start uses toolbox DEXEC and shell launcher" || fail "wrong DEXEC invocation"
grep -q '^stable-dexec dexec -d toolbox /system/bin/sh' "$T/dexec-bin.log" && ok "launch uses the separate stable DEXEC binary" || fail "stable DEXEC binary was bypassed"
grep -q -- '10347' "$T/dexec.args" && ok "start passes the expected admin UID" || fail "admin UID not passed"
rm -f "$T/base/su.sock" "$T/started" "$T/dexec.args" "$T/dinit.log" "$T/base/launch.sh"

# A socket inode without a PID file is ambiguous and must remain untouched.
python3 - "$T/base/su.sock" <<'PY'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PY
if env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=0 bash "$ROOT/scripts/disu-broker-start" >/dev/null 2>&1; then fail "socket without PID evidence must fail closed"; fi
[ -e "$T/base/su.sock" ] || fail "ambiguous socket was removed"
ok "socket without PID evidence is preserved"
rm -f "$T/base/su.sock" "$T/dinit.log"

# A kernel-visible socket remains protected even when the PID appears dead.
python3 - "$T/base/su.sock" <<'PY'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PY
printf '123\n' > "$T/base/dirtyinit-sud.pid"
if env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=0 FAKE_PID=123 FAKE_UNIX_SOCKET_ENTRY="$T/base/su.sock" bash "$ROOT/scripts/disu-broker-start" >/dev/null 2>&1; then fail "kernel-visible socket must fail closed"; fi
[ -e "$T/base/su.sock" ] || fail "kernel-visible socket was removed"
ok "kernel-visible socket blocks stale cleanup"
rm -f "$T/base/su.sock" "$T/base/dirtyinit-sud.pid" "$T/dinit.log"

# Reboot-stale endpoint: no broker, no kernel listener, numeric dead PID.
python3 - "$T/base/su.sock" <<'PY'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PY
printf '8854\n' > "$T/base/dirtyinit-sud.pid"
env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=0 FAKE_PID=8854 FAKE_UNIX_SOCKET_ENTRY= bash "$ROOT/scripts/disu-broker-start" >"$T/reclaim.log" || fail "proven stale endpoint should be reclaimed and broker started"
grep -q 'DISU_STALE_ENDPOINT_RECLAIMED pid=8854' "$T/reclaim.log" || fail "stale endpoint reclaim was not logged"
[ -e "$T/started" ] && ok "proven reboot-stale endpoint reclaimed before broker start" || fail "stale endpoint recovery did not start broker"
rm -f "$T/base/su.sock" "$T/base/dirtyinit-sud.pid" "$T/started" "$T/dexec.args" "$T/dinit.log" "$T/base/launch.sh"

# Orphan broker process: refuse to create a second daemon without a healthy socket.
if env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=1 FAKE_PID_LIVE=0 bash "$ROOT/scripts/disu-broker-start" >/dev/null 2>&1; then fail "orphan broker process must fail closed"; fi
ok "orphan broker process blocks duplicate start"
rm -f "$T/dinit.log"

# Live PID file: do not assume a missing socket means the recorded process is stale.
touch "$T/base/dirtyinit-sud.pid"
if env $COMMON_ENV FAKE_HEALTHY=0 FAKE_PROCESS=0 FAKE_PID_LIVE=1 FAKE_PID=123 bash "$ROOT/scripts/disu-broker-start" >/dev/null 2>&1; then fail "live PID file must fail closed"; fi
ok "live PID-file process blocks duplicate start"
echo "DISU_BROKER_START_TEST_PASS checks=$pass"
