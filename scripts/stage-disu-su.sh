#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <compiled-disu-shim> <absolute-/data/local/tmp-destination-dir>" >&2
  exit 64
fi

source_bin="$1"
dest_dir="$2"
relay="${DIRTYINIT:-$HOME/dirtyinit}"

if [[ ! -x "$source_bin" || ! -f "$source_bin" ]]; then
  echo "stage-disu-su: source is not an executable file: $source_bin" >&2
  exit 66
fi
case "$dest_dir" in
  /data/local/tmp/*) ;;
  *) echo "stage-disu-su: destination must be below /data/local/tmp" >&2; exit 64 ;;
esac
if [[ "$dest_dir" == *"/../"* || "$dest_dir" == */.. || "$dest_dir" == *:* ]]; then
  echo "stage-disu-su: unsafe destination path" >&2
  exit 64
fi
if [[ ! -x "$relay" ]]; then
  echo "stage-disu-su: DirtyInit relay unavailable: $relay" >&2
  exit 69
fi

source_sha="$(sha256sum "$source_bin" | awk '{print $1}')"
dest="$dest_dir/su"
tmp="$dest_dir/.su.new.$$"

"$relay" mkdir -p "$dest_dir"
if "$relay" ls "$dest" >/dev/null 2>&1; then
  existing_sha="$("$relay" sha256sum "$dest" 2>/dev/null | awk '{print $1}' || true)"
  if [[ "$existing_sha" == "$source_sha" ]]; then
    echo "stage-disu-su: already staged; SHA-256 $source_sha"
    exit 0
  fi
  echo "stage-disu-su: destination exists with a different hash; refusing to overwrite: $dest" >&2
  echo "existing=${existing_sha:-unreadable} source=$source_sha" >&2
  exit 73
fi

"$relay" cp "$source_bin" "$tmp"
"$relay" chmod 0755 "$tmp"
remote_sha="$("$relay" sha256sum "$tmp" | awk '{print $1}')"
if [[ "$remote_sha" != "$source_sha" ]]; then
  "$relay" rm -f "$tmp" || true
  echo "stage-disu-su: staged hash mismatch: source=$source_sha remote=$remote_sha" >&2
  exit 74
fi
"$relay" mv "$tmp" "$dest"
"$relay" chmod 0755 "$dest"
final_sha="$("$relay" sha256sum "$dest" | awk '{print $1}')"
if [[ "$final_sha" != "$source_sha" ]]; then
  echo "stage-disu-su: final hash mismatch: expected=$source_sha actual=$final_sha" >&2
  exit 74
fi
"$relay" ls -lZ "$dest"
printf 'DISU_SU_STAGED path=%s sha256=%s mode=0755 owner=root\n' "$dest" "$final_sha"
