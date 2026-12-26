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

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  echo "usage: $0  (downloads/verifies RustDesk 1.5.5 ARM64 and installs it in Kali PRoot)"
  exit 0
fi
[ "$#" -eq 0 ] || { echo "unexpected arguments" >&2; exit 64; }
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
if [ "$MEM_AVAILABLE_KB" -lt 786432 ] || [ "$SWAP_FREE_KB" -lt 1310720 ]; then
  echo "RUSTDESK_CLIENT_INSTALL=BLOCKED_LOW_MEMORY MemAvailable_kB=$MEM_AVAILABLE_KB SwapFree_kB=$SWAP_FREE_KB"
  echo "Retry only after Android memory pressure has recovered."
  exit 75
fi

"$PREPARE" --check || {
  echo "Run '$PREPARE --apply' once, then retry this installer." >&2
  exit 77
}

GUEST_DEB="/android$DEB"
KIT_NH_ROOTFS="$ROOTFS" bash "$KIT" start --mode proot -- /bin/bash -lc \
  "set -e; export DEBIAN_FRONTEND=noninteractive; apt-get update -o Acquire::Retries=1 -o Acquire::http::Timeout=20; apt-get install -y --no-install-recommends '$GUEST_DEB'; rustdesk --version"
