#!/data/data/com.termux/files/usr/bin/bash
# Set/verify Kali RustDesk permanent password through the live PRoot IPC server.
# Password input is read from the local Termux TTY and piped into Kali stdin.
set -Eeuo pipefail

HOME_TERMUX=/data/data/com.termux/files/home
PREFIX=/data/data/com.termux/files/usr
ROOTFS=/data/local/tmp/kali/rootfs
KIT="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/kit-nethunter"
GUEST_SCRIPT=/android/data/data/com.termux/files/home/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-set-password.sh
KSU_SU="${KIT_KSU_SU_BIN:-$(command -v su 2>/dev/null || true)}"

guest_main() {
  local mode="${1:-}"
  local rd=/usr/bin/rustdesk
  local config=/root/.config/rustdesk/RustDesk.toml
  local config2=/root/.config/rustdesk/RustDesk"2.toml"

  [ -x "$rd" ] || { echo "RUSTDESK_CLIENT=NOT_INSTALLED"; return 69; }

  case "$mode" in
    --guest-status)
      local server_pid
      server_pid="$(ps -eo pid,comm,args | awk '$2 == "rustdesk" && $0 ~ /--server/ {print $1; exit}')"
      if [ -n "$server_pid" ]; then
        echo "RUSTDESK_SERVER_DAEMON=RUNNING pid=$server_pid"
      else
        echo "RUSTDESK_SERVER_DAEMON=NOT_RUNNING"
        return 1
      fi
      if [ -S /tmp/RustDesk-0/ipc ] && grep -Fq "/tmp/RustDesk-0/ipc" /proc/net/unix; then
        echo "RUSTDESK_MAIN_IPC=READY"
      else
        echo "RUSTDESK_MAIN_IPC=NOT_READY"
        return 1
      fi
      python3 - "$config" "$config2" <<'PY'
import pathlib, sys, tomllib
one = tomllib.loads(pathlib.Path(sys.argv[1]).read_text())
two = tomllib.loads(pathlib.Path(sys.argv[2]).read_text())
options = two.get("options", {})
print("RUSTDESK_PASSWORD_CONFIGURED=" + ("YES" if bool(one.get("password")) else "NO"))
print("RUSTDESK_APPROVE_MODE=" + str(options.get("approve-mode", "<unset>")))
print("RUSTDESK_VERIFICATION_METHOD=" + str(options.get("verification-method", "<unset>")))
print("RUSTDESK_RENDEZVOUS=" + str(options.get("custom-rendezvous-server", "<unset>")))
print("RUSTDESK_RELAY=" + str(options.get("relay-server", "<unset>")))
if options.get("approve-mode") != "password":
    raise SystemExit("approve-mode is not password")
if options.get("verification-method") != "use-permanent-password":
    raise SystemExit("verification-method is not use-permanent-password")
PY
      ;;
    --guest-set-password)
      local server_pid pw output rc
      server_pid="$(ps -eo pid,comm,args | awk '$2 == "rustdesk" && $0 ~ /--server/ {print $1; exit}')"
      [ -n "$server_pid" ] || { echo "RUSTDESK_PASSWORD_SET=BLOCKED_NO_SERVER_DAEMON"; return 1; }
      [ -S /tmp/RustDesk-0/ipc ] && grep -Fq "/tmp/RustDesk-0/ipc" /proc/net/unix || {
        echo "RUSTDESK_PASSWORD_SET=BLOCKED_IPC_NOT_READY"
        return 1
      }
      IFS= read -r pw || { echo "RUSTDESK_PASSWORD_SET=FAIL_NO_INPUT"; return 64; }
      if [ "${#pw}" -lt 12 ] || [ "${#pw}" -gt 128 ]; then
        unset pw
        echo "RUSTDESK_PASSWORD_SET=FAIL_LENGTH"
        return 64
      fi
      set +e
      output="$(timeout 20 "$rd" --password "$pw" 2>&1)"
      rc=$?
      set -e
      unset pw
      printf '%s\n' "$output"
      if ! printf '%s\n' "$output" | grep -Fxq 'Done!'; then
        echo "RUSTDESK_PASSWORD_SET=FAIL cli_rc=$rc"
        return 1
      fi
      sleep 1
      python3 - "$config" "$config2" <<'PY'
import pathlib, sys, tomllib
one = tomllib.loads(pathlib.Path(sys.argv[1]).read_text())
two = tomllib.loads(pathlib.Path(sys.argv[2]).read_text())
options = two.get("options", {})
if not one.get("password"):
    raise SystemExit("RUSTDESK_PASSWORD_SET=FAIL config_password_empty")
if options.get("approve-mode") != "password":
    raise SystemExit("RUSTDESK_PASSWORD_SET=FAIL approve_mode")
if options.get("verification-method") != "use-permanent-password":
    raise SystemExit("RUSTDESK_PASSWORD_SET=FAIL verification_method")
print("RUSTDESK_PASSWORD_CONFIG=NONEMPTY")
print("RUSTDESK_PASSWORD_SET=PASS")
PY
      ;;
    *)
      echo "usage: $0 --guest-status|--guest-set-password" >&2
      return 64
      ;;
  esac
}

if [ "${1:-}" = "--guest-status" ] || [ "${1:-}" = "--guest-set-password" ]; then
  guest_main "$1"
  exit $?
fi

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
  echo "usage: $0 [--status]"
  echo "Prompts locally for a permanent Kali RustDesk password; does not save plaintext."
  exit 0
fi

[ -x "$KIT" ] || { echo "ERROR: kit-nethunter launcher missing: $KIT" >&2; exit 69; }
[ -n "$KSU_SU" ] && [ -x "$KSU_SU" ] || { echo "ERROR: KernelSU su bridge missing" >&2; exit 69; }
[ "$("$KSU_SU" -M -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ] || {
  echo "ERROR: KernelSU root verification failed"
  exit 77
}

run_guest() {
  local mode="$1"
  local host_cmd
  host_cmd="export HOME='$HOME_TERMUX' PREFIX='$PREFIX' PATH='$PREFIX/bin:/system/bin:/system/xbin' KIT_NH_ROOTFS='$ROOTFS' KIT_NH_PROOT_LIB_DIR='$HOME_TERMUX/.local/lib/kali-proot' KIT_NH_PROOT_TMP='$HOME_TERMUX/.cache/kali-proot'; exec '$PREFIX/bin/bash' '$KIT' start --mode proot -- /bin/bash '$GUEST_SCRIPT' '$mode'"
  "$KSU_SU" -M -c "$host_cmd"
}

if [ "${1:-}" = "--status" ]; then
  run_guest --guest-status
  exit $?
fi

[ "$#" -eq 0 ] || { echo "Unexpected arguments; use --status or --help." >&2; exit 64; }
[ -t 0 ] || { echo "Run this script interactively in Termux." >&2; exit 64; }

STATUS="$(run_guest --guest-status)" || {
  printf '%s\n' "$STATUS" 2>/dev/null || true
  echo "ERROR: Kali RustDesk IPC daemon is not ready. Start the NetHunter RustDesk desktop first." >&2
  exit 1
}
printf '%s\n' "$STATUS"
printf '%s\n' "$STATUS" | grep -Fq 'RUSTDESK_SERVER_DAEMON=RUNNING' || exit 1
printf '%s\n' "$STATUS" | grep -Fq 'RUSTDESK_MAIN_IPC=READY' || exit 1

echo
read -rsp "New permanent RustDesk password (12-128 characters): " PW
echo
read -rsp "Confirm password: " PW2
echo
if [ "$PW" != "$PW2" ] || [ "${#PW}" -lt 12 ] || [ "${#PW}" -gt 128 ]; then
  unset PW PW2
  echo "ERROR: Passwords do not match or length is outside 12-128 characters."
  exit 64
fi

echo "Applying password through the active Kali RustDesk IPC server..."
set +e
printf '%s\n' "$PW" | run_guest --guest-set-password
RC=$?
set -e
unset PW PW2
exit "$RC"
