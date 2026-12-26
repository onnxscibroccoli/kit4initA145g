#!/data/data/com.termux/files/usr/bin/sh
# Download and verify official RustDesk Server OSS ARM64 release assets.
set -eu
case "$(uname -m)" in aarch64|arm64) : ;; *) echo "This installer is for ARM64 Android/Termux" >&2; exit 64 ;; esac
HOME_TERMUX="${HOME:-/data/data/com.termux/files/home}"
CACHE="$HOME_TERMUX/.cache/rustdesk-local"
BIN_DIR="$HOME_TERMUX/.local/libexec/rustdesk-server"
ARCHIVE="$CACHE/rustdesk-server-linux-arm64v8.zip"
URL="https://github.com/rustdesk/rustdesk-server/releases/download/1.1.16/rustdesk-server-linux-arm64v8.zip"
SHA="6a4ae3c5ca257a4278ded72fd17eb2ca4eeb0356a5425e63a3e7fcb0ec6c155c"
mkdir -p "$CACHE" "$BIN_DIR"
chmod 700 "$CACHE" "$BIN_DIR"
if ! printf '%s  %s\n' "$SHA" "$ARCHIVE" | sha256sum -c - >/dev/null 2>&1; then
  rm -f "$ARCHIVE"
  curl -fL --retry 3 --connect-timeout 20 "$URL" -o "$ARCHIVE"
fi
printf '%s  %s\n' "$SHA" "$ARCHIVE" | sha256sum -c -
TMP="$(mktemp -d "$BIN_DIR/.install.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
python - "$ARCHIVE" "$TMP" <<'PY'
import pathlib, sys, zipfile
archive, target = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
with zipfile.ZipFile(archive) as z:
    for name in ("arm64v8/hbbs", "arm64v8/hbbr"):
        data = z.read(name)
        out = target / name.rsplit("/", 1)[1]
        out.write_bytes(data)
        out.chmod(0o700)
        print(f"EXTRACTED {out.name} bytes={len(data)}")
PY
"$TMP/hbbs" --help >/dev/null
"$TMP/hbbr" --help >/dev/null
for name in hbbs hbbr; do
  if [ -e "$BIN_DIR/$name" ]; then cp "$BIN_DIR/$name" "$BIN_DIR/$name.previous"; chmod 700 "$BIN_DIR/$name.previous"; fi
  mv "$TMP/$name" "$BIN_DIR/$name"
done
chmod 700 "$BIN_DIR/hbbs" "$BIN_DIR/hbbr"
sha256sum "$BIN_DIR/hbbs" "$BIN_DIR/hbbr"
echo "RUSTDESK_SERVER_OSS_ARM64=INSTALLED"
echo "RUSTDESK_SERVER_VERSION=1.1.16"
