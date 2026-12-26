#!/data/data/com.termux/files/usr/bin/sh
# Install the pinned official ARM64 RustDesk desktop client inside Kali PRoot.
set -eu
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname "$0")" && pwd)"
ROOTFS="${KIT_NH_ROOTFS:-/data/local/tmp/kali/rootfs}"
KIT="$SCRIPT_DIR/kit-nethunter"
PREPARE="$SCRIPT_DIR/nethunter-rustdesk-prepare-proot.sh"
CACHE="$HOME/.cache/rustdesk-local"
DEB="$CACHE/rustdesk-1.5.5-aarch64.deb"
URL="https://github.com/rustdesk/rustdesk/releases/download/1.5.5/rustdesk-1.5.5-aarch64.deb"
SHA="3d9e5f106b7844a306f6b7041075c47510693b62b3aff3b37d69edb99e5d2520"

WITH_DESKTOP_DEPS=0
if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  echo "usage: $0 [--with-desktop-deps]"
  echo "  default: install/verify pinned RustDesk 1.5.5 ARM64"
  echo "  --with-desktop-deps: also install minimal XFCE icon/pixbuf/file-manager assets"
  exit 0
fi
case "$#:${1:-}" in
  0:) ;;
  1:--with-desktop-deps) WITH_DESKTOP_DEPS=1 ;;
  *) echo "unexpected arguments" >&2; exit 64 ;;
esac
[ -x "$KIT" ] || [ -r "$KIT" ] || { echo "kit-nethunter entrypoint missing" >&2; exit 69; }
[ -x "$PREPARE" ] || { echo "PRoot permission helper missing" >&2; exit 69; }
for tool in curl sha256sum dpkg-deb awk; do
  command -v "$tool" >/dev/null 2>&1 || { echo "required Termux tool missing: $tool" >&2; exit 69; }
done

mkdir -p "$CACHE"
chmod 700 "$CACHE"
if ! printf '%s  %s\n' "$SHA" "$DEB" | sha256sum -c - >/dev/null 2>&1; then
  rm -f "$DEB"
  curl -fL --retry 3 --connect-timeout 20 "$URL" -o "$DEB"
fi
printf '%s  %s\n' "$SHA" "$DEB" | sha256sum -c -
[ "$(dpkg-deb -f "$DEB" Package)" = rustdesk ] || { echo "unexpected Debian package name" >&2; exit 65; }
[ "$(dpkg-deb -f "$DEB" Version)" = 1.5.5 ] || { echo "unexpected RustDesk version" >&2; exit 65; }
[ "$(dpkg-deb -f "$DEB" Architecture)" = arm64 ] || { echo "unexpected Debian architecture" >&2; exit 65; }

# Protect ChatGPT/Termux from Android LMKD pressure during package installation.
MEM_AVAILABLE_KB="$(awk '$1 == "MemAvailable:" {print $2}' /proc/meminfo)"
SWAP_FREE_KB="$(awk '$1 == "SwapFree:" {print $2}' /proc/meminfo)"
[ -n "$MEM_AVAILABLE_KB" ] && [ -n "$SWAP_FREE_KB" ] || {
  echo "RUSTDESK_CLIENT_INSTALL=BLOCKED_RESOURCE_METRICS_UNAVAILABLE" >&2
  exit 78
}
MIN_MEM_AVAILABLE_KB="${RUSTDESK_CLIENT_MIN_MEM_AVAILABLE_KB:-262144}"
MIN_SWAP_FREE_KB="${RUSTDESK_CLIENT_MIN_SWAP_FREE_KB:-524288}"
if [ "$MEM_AVAILABLE_KB" -lt "$MIN_MEM_AVAILABLE_KB" ] || [ "$SWAP_FREE_KB" -lt "$MIN_SWAP_FREE_KB" ]; then
  echo "RUSTDESK_CLIENT_INSTALL=BLOCKED_LOW_MEMORY MemAvailable_kB=$MEM_AVAILABLE_KB SwapFree_kB=$SWAP_FREE_KB required_mem_kB=$MIN_MEM_AVAILABLE_KB required_swap_kB=$MIN_SWAP_FREE_KB"
  echo "Retry only after Android memory pressure has recovered."
  exit 75
fi

"$PREPARE" --check || {
  echo "Run '$PREPARE --apply' once, then retry this installer." >&2
  exit 77
}

# Debian maintainer scripts invoke /usr/bin/ischroot directly or with a
# restricted PATH. The stock binary ptrace-stalls under this PRoot /proc bind.
# Temporarily replace it with a chroot-positive shim and restore the original
# binary on every normal exit. --no-upgrade prevents apt from replacing it.
ISCHROOT_BIN="$ROOTFS/usr/bin/ischroot"
ISCHROOT_BACKUP="$ROOTFS/usr/bin/ischroot.broccoli-original"
ISCHROOT_LOCAL="$ROOTFS/usr/local/bin/ischroot"
ISCHROOT_SHIM_TMP="$CACHE/ischroot-proot-shim"
KSU_SU="${KIT_KSU_SU_BIN:-$(command -v su 2>/dev/null || true)}"
[ -x "$KSU_SU" ] || { echo "KSU su unavailable for temporary rootfs shim" >&2; exit 77; }
[ "$("$KSU_SU" -M -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ] || {
  echo "KSU root verification failed; cannot safely install PRoot ischroot shim." >&2
  exit 77
}
ISCHROOT_CREATED=0
restore_ischroot() {
  if "$KSU_SU" -M -c "test -f '$ISCHROOT_BACKUP'" >/dev/null 2>&1; then
    "$KSU_SU" -M -c "mv -f '$ISCHROOT_BACKUP' '$ISCHROOT_BIN'"
    echo "PROOT_ISCHROOT_RESTORED=PASS"
  elif [ "$ISCHROOT_CREATED" -eq 1 ]; then
    "$KSU_SU" -M -c "rm -f '$ISCHROOT_BIN'"
    echo "PROOT_ISCHROOT_TEMP_SHIM_REMOVED=PASS"
  fi
  rm -f "$ISCHROOT_SHIM_TMP"
}
trap restore_ischroot EXIT
cat > "$ISCHROOT_SHIM_TMP" <<'SHIM'
#!/bin/sh
# BROCCOLI_PROOT_ISCHROOT_SHIM
# PRoot is a user-space guest root; report chroot to Debian maintainer scripts.
exit 0
SHIM
chmod 755 "$ISCHROOT_SHIM_TMP"
if "$KSU_SU" -M -c "test -f '$ISCHROOT_BACKUP'" >/dev/null 2>&1; then
  "$KSU_SU" -M -c "grep -F 'BROCCOLI_PROOT_ISCHROOT_SHIM' '$ISCHROOT_BIN' >/dev/null" || {
    echo "Found backup but target is not the expected temporary shim; refusing." >&2
    exit 77
  }
elif "$KSU_SU" -M -c "test -e '$ISCHROOT_BIN'" >/dev/null 2>&1; then
  "$KSU_SU" -M -c "cp -p '$ISCHROOT_BIN' '$ISCHROOT_BACKUP'"
  "$KSU_SU" -M -c "cp '$ISCHROOT_SHIM_TMP' '$ISCHROOT_BIN' && chmod 755 '$ISCHROOT_BIN'"
  echo "PROOT_ISCHROOT_ORIGINAL_BACKED_UP=PASS"
else
  "$KSU_SU" -M -c "cp '$ISCHROOT_SHIM_TMP' '$ISCHROOT_BIN' && chmod 755 '$ISCHROOT_BIN'"
  ISCHROOT_CREATED=1
  echo "PROOT_ISCHROOT_MISSING=TEMPORARY_SHIM_CREATED"
fi
if "$KSU_SU" -M -c "test -f '$ISCHROOT_LOCAL'" >/dev/null 2>&1 &&
   "$KSU_SU" -M -c "grep -F 'BROCCOLI_PROOT_ISCHROOT_SHIM' '$ISCHROOT_LOCAL' >/dev/null"; then
  "$KSU_SU" -M -c "rm -f '$ISCHROOT_LOCAL'"
fi
echo "PROOT_ISCHROOT_SHIM=READY (temporary /usr/bin override; original will be restored)"

# PRoot guest root maps to the Termux host UID. Remove only stale lock files
# left by older rootfs sessions; never unlink a lock while apt/dpkg is active.
APT_PROCESSES="$("$KSU_SU" -M -c 'for name in apt-get apt dpkg; do pgrep -x "$name" 2>/dev/null || true; done' 2>/dev/null || true)"
if [ -n "$APT_PROCESSES" ]; then
  echo "RUSTDESK_CLIENT_INSTALL=BLOCKED_APT_BUSY processes=$APT_PROCESSES" >&2
  exit 75
fi
for lock in \
  "$ROOTFS/var/lib/apt/lists/lock" \
  "$ROOTFS/var/lib/dpkg/lock" \
  "$ROOTFS/var/lib/dpkg/lock-frontend" \
  "$ROOTFS/var/lib/dpkg/triggers/Lock" \
  "$ROOTFS/var/cache/apt/archives/lock"; do
  if "$KSU_SU" -M -c "test -e '$lock'" >/dev/null 2>&1; then
    "$KSU_SU" -M -c "rm -f '$lock'" || { echo "cannot remove stale apt lock through KSU root: $lock" >&2; exit 77; }
  fi
done

GUEST_DEB="/android$DEB"
GUEST_ROOT="/"
# xdg-user-dirs provides xdg-user-dir, which RustDesk needs to resolve the documents directory.
EXTRA_PACKAGES="xdg-user-dirs"
if [ "$WITH_DESKTOP_DEPS" -eq 1 ]; then
  EXTRA_PACKAGES="$EXTRA_PACKAGES thunar adwaita-icon-theme hicolor-icon-theme librsvg2-common shared-mime-info libgdk-pixbuf2.0-bin xfonts-base desktop-base"
fi
GUEST_CMD="set -e; export DEBIAN_FRONTEND=noninteractive DPKG_ROOT=$GUEST_ROOT SYSTEMD_OFFLINE=1; apt-get update -o Acquire::Retries=1 -o Acquire::http::Timeout=20; apt-get install -y --no-install-recommends --no-upgrade \"$GUEST_DEB\" $EXTRA_PACKAGES; dpkg --configure -a; rustdesk --version; command -v xdg-user-dir >/dev/null"
DNS_SERVER="${KIT_NH_DNS_SERVER:-127.0.0.1}"
HOST_CMD="export HOME='$HOME' PREFIX='$PREFIX' PATH='$PREFIX/bin:/system/bin:/system/xbin' KIT_NH_ROOTFS='$ROOTFS' KIT_NH_DNS_SERVER='$DNS_SERVER'; exec '$PREFIX/bin/bash' '$KIT' start --mode proot -- /bin/bash -lc '$GUEST_CMD'"
echo "KALI_PROOT_EXECUTION=KSU_ROOT DPKG_ROOT=$GUEST_ROOT desktop_deps=$WITH_DESKTOP_DEPS"
"$KSU_SU" -M -c "$HOST_CMD"
