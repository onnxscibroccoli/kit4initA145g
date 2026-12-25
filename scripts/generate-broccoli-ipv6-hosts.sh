#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail

DIRTYINIT="${DISU_DIRTYINIT:-$HOME/dirtyinit}"
HOSTS="${BROCCOLI_HOSTS_FILE:-/system/etc/hosts}"
EXPECTED_HOSTS_SHA256="127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954"
OUT_DIR="$HOME/broccoli-dns"
TMP="$OUT_DIR/.hosts-ipv6.tmp.$$"
LOCAL_OUT="$OUT_DIR/hosts-ipv6"
DEST="/data/local/tmp/broccoli-dns/hosts-ipv6"
MANIFEST="$OUT_DIR/hosts-ipv6.sha256"

fail() { echo "Broccoli IPv6 hosts: $*" >&2; rm -f "$TMP"; exit 1; }
trap 'rm -f "$TMP"' EXIT HUP INT TERM

[ -x "$DIRTYINIT" ] || fail "DirtyInit relay unavailable"
[ -r "$HOSTS" ] || fail "approved hosts file unreadable"
ACTUAL_HOSTS_SHA256="$(sha256sum "$HOSTS" | awk '{print $1}')"
[ "$ACTUAL_HOSTS_SHA256" = "$EXPECTED_HOSTS_SHA256" ] || fail "approved hosts hash mismatch: $ACTUAL_HOSTS_SHA256"

mkdir -p "$OUT_DIR"
awk '$1 == "0.0.0.0" { $1 = "::"; print }' "$HOSTS" | LC_ALL=C sort -u > "$TMP"
COUNT="$(awk '$1 == "::" {n++} END {print n+0}' "$TMP")"
[ "$COUNT" -ge 200000 ] || fail "unexpected IPv6 sinkhole entry count: $COUNT"
chmod 0644 "$TMP"
HASH="$(sha256sum "$TMP" | awk '{print $1}')"
mv -f "$TMP" "$LOCAL_OUT"
printf '%s  %s\n' "$HASH" "$(basename "$LOCAL_OUT")" > "$MANIFEST"

"$DIRTYINIT" mkdir -p /data/local/tmp/broccoli-dns
"$DIRTYINIT" cp "$LOCAL_OUT" "$DEST"
"$DIRTYINIT" chmod 0644 "$DEST"
DEST_HASH="$(sha256sum "$DEST" | awk '{print $1}')"
[ "$DEST_HASH" = "$HASH" ] || fail "copied IPv6 hosts hash mismatch: $DEST_HASH != $HASH"
printf 'BROCCOLI_IPV6_HOSTS_READY entries=%s sha256=%s source_hosts_sha256=%s\n' "$COUNT" "$HASH" "$ACTUAL_HOSTS_SHA256"
