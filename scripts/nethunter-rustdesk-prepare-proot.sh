#!/data/data/com.termux/files/usr/bin/sh
# Reversible PRoot rootfs directory-group preparation; never changes file modes/owners.
set -eu
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname "$0")" && pwd)"
ROOTFS="${KIT_NH_ROOTFS:-/data/local/tmp/kali/rootfs}"
KSU_SU="${KIT_NH_KSU_SU:-${PREFIX:-/data/data/com.termux/files/usr}/bin/su}"
DISU_SU="${KIT_NH_DISU_SU:-/data/local/tmp/disu/bin/su}"
PYTHON="${PREFIX:-/data/data/com.termux/files/usr}/bin/python3"
HELPER="$SCRIPT_DIR/nethunter-rustdesk-prepare-proot.py"
STATE="${HOME}/.local/state/kit-nethunter"
MANIFEST="$STATE/kali-rootfs-directory-access.json"
ACTION="${1:---check}"

case "$ROOTFS" in
  /*) ;;
  *) echo "ROOTFS must be an absolute path" >&2; exit 64 ;;
esac
case "$ROOTFS" in
  *"'"*|*" "*|*'	'*) echo "ROOTFS contains unsupported quoting/whitespace" >&2; exit 64 ;;
esac
[ "$ROOTFS" != "/" ] && [ ! -L "$ROOTFS" ] && [ -d "$ROOTFS" ] || {
  echo "Kali rootfs missing, unsafe, or a symlink: $ROOTFS" >&2
  exit 69
}
[ -x "$PYTHON" ] && [ -r "$HELPER" ] || {
  echo "Termux Python/helper unavailable" >&2
  exit 69
}

root_exec() {
  command="$1"
  if [ "$(id -u)" = 0 ]; then
    /system/bin/sh -c "$command"
  elif [ -x "$KSU_SU" ] && [ "$("$KSU_SU" -M -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ]; then
    "$KSU_SU" -M -c "$command"
  elif [ -x "$DISU_SU" ]; then
    "$DISU_SU" -u 0 -g 0 -c "$command"
  else
    echo "KSU and DISU root bridges unavailable" >&2
    return 69
  fi
}

check_writable() {
  root_exec "$PYTHON '$HELPER' check '$ROOTFS' 0 0 '$MANIFEST'"
}

case "$ACTION" in
  --check)
    check_writable
    ;;
  --apply)
    mkdir -p "$STATE"
    chmod 700 "$STATE"
    APP_UID="$(id -u)"
    APP_GID="$(id -g)"
    root_exec "$PYTHON '$HELPER' apply '$ROOTFS' '$APP_UID' '$APP_GID' '$MANIFEST'"
    check_writable
    ;;
  --restore)
    [ -f "$MANIFEST" ] || { echo "restore manifest unavailable: $MANIFEST" >&2; exit 69; }
    root_exec "$PYTHON '$HELPER' restore '$ROOTFS' '$(id -u)' '$(id -g)' '$MANIFEST'"
    echo "KALI_PROOT_ROOTFS_RESTORED=PASS"
    ;;
  -h|--help)
    echo "usage: $0 {--check|--apply|--restore}"
    ;;
  *)
    echo "usage: $0 {--check|--apply|--restore}" >&2
    exit 64
    ;;
esac
