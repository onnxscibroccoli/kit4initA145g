#!/usr/bin/env bash
set -Eeuo pipefail

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: $0 HEX_LOCAL_ADDRESS [OWNER_UID]" >&2
  exit 64
fi
ADDRESS="$1"
OWNER_UID="${2:-$(id -u)}"
PROC_ROOT="${BROCCOLI_PROC_ROOT:-/proc}"
UDP_TABLE="$PROC_ROOT/net/udp"

if [ ! -r "$UDP_TABLE" ]; then
  echo "UDP proc table is not readable: $UDP_TABLE" >&2
  exit 78
fi

if ! RAW_INODES="$(awk -v address="$ADDRESS" '$2 == address {print $10}' "$UDP_TABLE" 2>/dev/null)"; then
  echo "Unable to parse UDP socket table: $UDP_TABLE" >&2
  exit 78
fi
INODES=()
while IFS= read -r INODE; do
  [ -n "$INODE" ] && INODES+=("$INODE")
done <<< "$RAW_INODES"
if [ "${#INODES[@]}" -eq 0 ]; then
  exit 1
fi
if [ "${#INODES[@]}" -ne 1 ] || ! [[ "${INODES[0]}" =~ ^[0-9]+$ ]]; then
  echo "UDP listener address $ADDRESS has ambiguous socket inode records" >&2
  exit 78
fi

SOCKET_LINK="socket:[${INODES[0]}]"
FOUND_PID=""
for PROC_DIR in "$PROC_ROOT"/[0-9]*; do
  [ -d "$PROC_DIR/fd" ] || continue
  PID="${PROC_DIR##*/}"
  [[ "$PID" =~ ^[0-9]+$ ]] || continue
  STATUS="$PROC_DIR/status"
  [ -r "$STATUS" ] || continue
  PROC_UID="$(awk '$1 == "Uid:" {print $2; exit}' "$STATUS" 2>/dev/null || true)"
  [ "$PROC_UID" = "$OWNER_UID" ] || continue

  for FD in "$PROC_DIR"/fd/*; do
    [ -L "$FD" ] || continue
    TARGET="$(readlink "$FD" 2>/dev/null || true)"
    if [ "$TARGET" = "$SOCKET_LINK" ]; then
      if [ -n "$FOUND_PID" ] && [ "$FOUND_PID" != "$PID" ]; then
        echo "UDP listener address $ADDRESS is shared by multiple UID $OWNER_UID processes" >&2
        exit 78
      fi
      FOUND_PID="$PID"
      break
    fi
  done
done

if [ -z "$FOUND_PID" ]; then
  echo "UDP listener address $ADDRESS is active but no inspectable UID $OWNER_UID owner was found" >&2
  exit 78
fi

printf '%s\n' "$FOUND_PID"
