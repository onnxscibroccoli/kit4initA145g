#!/data/data/com.termux/files/usr/bin/sh
# Reversible PRoot rootfs directory-group preparation; never changes file modes/owners.
set -eu
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname "$0")" && pwd)"
ROOTFS="${KIT_NH_ROOTFS:-/data/local/tmp/kali/rootfs}"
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

check_writable() {
  failed=0
  for rel in var/lib/apt/lists var/lib/dpkg var/cache/apt usr/bin usr/lib etc; do
    if [ ! -d "$ROOTFS/$rel" ] || [ ! -w "$ROOTFS/$rel" ]; then
      echo "NOT_WRITABLE=$ROOTFS/$rel"
      failed=1
    fi
  done
  if [ "$failed" -eq 0 ]; then
    echo "KALI_PROOT_ROOTFS_WRITABLE=PASS"
    return 0
  fi
  echo "KALI_PROOT_ROOTFS_WRITABLE=FAIL"
  return 77
}

case "$ACTION" in
  --check)
    check_writable
    ;;
  --apply)
    [ -x "$DISU_SU" ] || { echo "DISU root bridge unavailable: $DISU_SU" >&2; exit 69; }
    mkdir -p "$STATE"
    chmod 700 "$STATE"
    APP_UID="$(id -u)"
    APP_GID="$(id -g)"
    "$DISU_SU" -u 0 -g 0 -c "$PYTHON '$HELPER' apply '$ROOTFS' '$APP_UID' '$APP_GID' '$MANIFEST'"
    check_writable
    ;;
  --restore)
    [ -x "$DISU_SU" ] && [ -f "$MANIFEST" ] || {
      echo "DISU bridge or restore manifest unavailable" >&2
      exit 69
    }
    "$DISU_SU" -u 0 -g 0 -c "$PYTHON '$HELPER' restore '$ROOTFS' '$(id -u)' '$(id -g)' '$MANIFEST'"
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
