#!/usr/bin/env bash
# Read-only foreground Android connect capture for the local RustDesk relay path.
# Does not restart services, does not change configuration, and redacts IDs and keys.
set -Eeuo pipefail

DURATION=25
INTERVAL=0.5
OUT=""
PACKAGE="com.carriez.flutter_hbb"
HOME_TERMUX="${HOME:-/data/data/com.termux/files/home}"
BASE="$HOME_TERMUX/.local/share/broccoli-local-remote"
HBBS_LOG="$BASE/logs/hbbs.log"
HBBR_LOG="$BASE/logs/hbbr.log"
HOST_LOG="/data/local/tmp/kali/rootfs/root/rd-chroot-server.log"
PROC_NET_DIR="/proc/net"
PROC_DIR="/proc"

usage() {
  cat <<'EOF'
usage: capture-rustdesk-foreground-relay-diag.sh [--duration <sec>] [--interval <sec>] [--out <file>] [--package <pkg>] [--hbbs-log <file>] [--hbbr-log <file>] [--host-log <file>] [--proc-net-dir <dir>] [--proc-dir <dir>]
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --duration) DURATION="${2:-}"; shift 2 ;;
    --interval) INTERVAL="${2:-}"; shift 2 ;;
    --out) OUT="${2:-}"; shift 2 ;;
    --package) PACKAGE="${2:-}"; shift 2 ;;
    --hbbs-log) HBBS_LOG="${2:-}"; shift 2 ;;
    --hbbr-log) HBBR_LOG="${2:-}"; shift 2 ;;
    --host-log) HOST_LOG="${2:-}"; shift 2 ;;
    --proc-net-dir) PROC_NET_DIR="${2:-}"; shift 2 ;;
    --proc-dir) PROC_DIR="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unexpected argument: $1" >&2; usage >&2; exit 64 ;;
  esac
done

[[ "$DURATION" =~ ^[0-9]+([.][0-9]+)?$ ]] || { echo "invalid --duration" >&2; exit 64; }
[[ "$INTERVAL" =~ ^[0-9]+([.][0-9]+)?$ ]] || { echo "invalid --interval" >&2; exit 64; }
[[ "$PACKAGE" =~ ^[A-Za-z0-9._]+$ ]] || { echo "invalid --package" >&2; exit 64; }

if [[ -z "$OUT" ]]; then
  OUT="${TMPDIR:-/tmp}/rustdesk-foreground-relay-diag-$(date +%Y%m%d-%H%M%S).txt"
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

read_file() {
  local path="$1"
  if [[ -r "$path" ]]; then
    cat -- "$path"
    return 0
  fi
  if command -v su >/dev/null 2>&1; then
    su -M -c "cat -- '$path'" 2>/dev/null && return 0
  fi
  return 1
}

file_size() {
  local path="$1" size
  size="$(read_file "$path" 2>/dev/null | wc -c | tr -d ' ')" || size=0
  [[ "$size" =~ ^[0-9]+$ ]] || size=0
  printf '%s\n' "$size"
}

delta_file() {
  local path="$1" offset="$2"
  read_file "$path" 2>/dev/null | tail -c +"$((offset + 1))" || true
}

resolve_uid() {
  local uid=""
  if command -v cmd >/dev/null 2>&1; then
    uid="$(cmd package list packages -U "$PACKAGE" 2>/dev/null | sed -n "s/^package:${PACKAGE} uid:\([0-9][0-9]*\).*/\1/p" | head -n 1 || true)"
  fi
  if [[ -z "$uid" && -d "/data/data/$PACKAGE" ]]; then
    uid="$(stat -c '%u' "/data/data/$PACKAGE" 2>/dev/null || true)"
  fi
  if [[ -z "$uid" ]] && command -v dumpsys >/dev/null 2>&1; then
    uid="$(dumpsys package "$PACKAGE" 2>/dev/null | sed -n 's/.*userId=\([0-9][0-9]*\).*/\1/p' | head -n 1 || true)"
  fi
  printf '%s\n' "$uid"
}

collect_ids() {
  local f
  : > "$WORK/ids.txt"
  for f in \
    "$BASE/server/id_ed25519.pub" \
    "/data/data/$PACKAGE/shared_prefs" \
    "/data/local/tmp/kali/rootfs/root/.config/rustdesk/RustDesk.toml" \
    "/data/local/tmp/kali/rootfs/root/.config/rustdesk/RustDesk2.toml" \
    "$HOME_TERMUX/.config/rustdesk/RustDesk.toml"; do
    [[ -e "$f" ]] || continue
    if [[ -d "$f" ]]; then
      continue
    fi
    read_file "$f" 2>/dev/null | grep -Eo '(^|[^0-9])[0-9]{9,10}([^0-9]|$)' | grep -Eo '[0-9]{9,10}' >> "$WORK/ids.txt" || true
  done
  # Android shared prefs, read-only, best effort.
  if [[ -d "/data/data/$PACKAGE" ]]; then
    :
  fi
  sort -u "$WORK/ids.txt" -o "$WORK/ids.txt" || true
}

redact() {
  python3 /dev/fd/3 "$WORK/ids.txt" 3<<'PY'
import re, sys
ids = []
try:
    ids = [line.strip() for line in open(sys.argv[1], encoding="utf-8", errors="replace") if line.strip()]
except OSError:
    pass
uuid_re = re.compile(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")
text = sys.stdin.read()
held = []
def hold(m):
    held.append(m.group(0))
    return f"@@UUID{len(held)-1}@@"
text = uuid_re.sub(hold, text)
for ident in sorted(set(ids), key=len, reverse=True):
    if ident:
        text = text.replace(ident, "[REDACTED_ID]")
text = re.sub(r"(?i)\b(licence_key|license_key|enc_id|password|passwd|secret)\b\s*[=:]\s*\S+", r"\1=[REDACTED_KEY]", text)
text = re.sub(r"(?i)\bkey\b\s*[=:]\s*\S+", "key=[REDACTED_KEY]", text)
text = re.sub(r"(?i)(-k)\s+\S+", r"\1 [REDACTED_KEY]", text)
text = re.sub(r"\bid_ed25519(?:\.pub)?\b\s*[:=]?\s*\S+", "id_ed25519=[REDACTED_KEY]", text)
text = re.sub(r"(?i)\b(peer[ _-]?id|remote_id|local_id|my_id)\b\s*[=: ]+\s*[0-9]{8,12}\b", r"\1=[REDACTED_ID]", text)
text = re.sub(r"(?i)\bid\b\s*[=:]\s*[0-9]{8,12}\b", "id=[REDACTED_ID]", text)
text = re.sub(r"(?i)\b(from|to)\s+[0-9]{8,12}\b", r"\1 [REDACTED_ID]", text)
text = re.sub(r"(?i)\bid:\s*[0-9]{8,12}\b", "id: [REDACTED_ID]", text)

def standalone(m):
    value = m.group(0)
    start = m.start()
    prefix = text[max(0, start-12):start]
    # Keep unix epoch seconds/millis and values attached to ports or byte counts.
    if re.search(r"(port|bytes|pid|uid|adj)[=: ]*$", prefix, re.I):
        return value
    if len(value) == 10 and value.startswith(("17", "16", "18")):
        return value
    return "[REDACTED_ID]"

text = re.sub(r"(?<![0-9A-Fa-f:.])\b[0-9]{9,10}\b(?![0-9A-Fa-f:.])", standalone, text)
for i, value in enumerate(held):
    text = text.replace(f"@@UUID{i}@@", value)
sys.stdout.write(text)
PY
}

sample_sockets() {
  local uid="$1" stamp="$2"
  python3 - "$PROC_NET_DIR" "$PROC_DIR" "$uid" "$stamp" "$PACKAGE" <<'PY'
import os, sys, glob
proc_net, proc_dir, uid, stamp, package = sys.argv[1:6]
ports = {21115, 21116, 21117, 21118, 21119}

def dec_v4(token):
    ip, port = token.split(":")
    raw = bytes.fromhex(ip)
    addr = ".".join(str(b) for b in raw[::-1])
    return addr, int(port, 16)

def dec_v6(token):
    ip, port = token.split(":")
    raw = bytes.fromhex(ip)
    # /proc stores each 32-bit word little-endian.
    words = [raw[i:i+4][::-1] for i in range(0, 16, 4)]
    packed = b"".join(words)
    if packed[:12] == b"\x00" * 10 + b"\xff\xff":
        addr = ".".join(str(b) for b in packed[12:])
    elif packed == b"\x00" * 15 + b"\x01":
        addr = "::1"
    else:
        addr = ":".join(f"{int.from_bytes(packed[i:i+2], 'big'):x}" for i in range(0, 16, 2))
    return addr, int(port, 16)

rows = []
for name, decoder, proto in (
    ("tcp", dec_v4, "tcp"),
    ("udp", dec_v4, "udp"),
    ("tcp6", dec_v6, "tcp6"),
    ("udp6", dec_v6, "udp6"),
):
    path = os.path.join(proc_net, name)
    try:
        lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    except OSError:
        continue
    for line in lines[1:]:
        parts = line.split()
        if len(parts) < 8:
            continue
        try:
            lip, lport = decoder(parts[1])
            rip, rport = decoder(parts[2])
            sock_uid = parts[7]
        except Exception:
            continue
        if sock_uid == uid or lport in ports or rport in ports:
            rows.append(f"{stamp} proto={proto} local={lip}:{lport} remote={rip}:{rport} uid={sock_uid} state={parts[3]}")

# oom_score_adj for processes whose uid matches, best effort and read-only.
oom = []
if uid:
    for status in glob.glob(os.path.join(proc_dir, "[0-9]*", "status")):
        try:
            body = open(status, encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        proc_uid = ""
        name = ""
        pid = os.path.basename(os.path.dirname(status))
        for line in body.splitlines():
            if line.startswith("Uid:"):
                proc_uid = line.split()[1]
            elif line.startswith("Name:"):
                name = line.split()[1]
        if proc_uid != uid:
            continue
        adj_path = os.path.join(proc_dir, pid, "oom_score_adj")
        try:
            adj = open(adj_path, encoding="utf-8", errors="replace").read().strip()
        except OSError:
            adj = "unreadable"
        oom.append(f"{stamp} pid={pid} name={name} uid={proc_uid} oom_score_adj={adj}")

print(f"SAMPLE {stamp} app_uid={uid or 'unknown'}")
if rows:
    print("\n".join(rows))
else:
    print(f"{stamp} sockets=none")
if oom:
    print("\n".join(oom))
else:
    print(f"{stamp} oom_score_adj=unavailable")
PY
}

highlight() {
  local label="$1"
  shift
  echo "=== HIGHLIGHT $label ==="
  grep -E "$@" || true
}

HBBS_OFF="$(file_size "$HBBS_LOG")"
HBBR_OFF="$(file_size "$HBBR_LOG")"
HOST_OFF="$(file_size "$HOST_LOG")"
START_EPOCH="$(date +%s)"
START_LOGCAT="$(date '+%m-%d %H:%M:%S.000')"
APP_UID="$(resolve_uid)"
collect_ids

{
  echo "CAPTURE_START=$START_LOGCAT"
  echo "APP_UID=${APP_UID:-unknown}"
  echo "HBBS_OFFSET=$HBBS_OFF"
  echo "HBBR_OFFSET=$HBBR_OFF"
  echo "HOST_OFFSET=$HOST_OFF"
  echo "CAPTURE_READY"
  echo "Trigger one foreground Android connect attempt now."
} | redact | tee "$WORK/report.txt"

end_epoch="$(python3 - "$START_EPOCH" "$DURATION" <<'PY'
import sys
print(float(sys.argv[1]) + float(sys.argv[2]))
PY
)"

: > "$WORK/samples.txt"
while python3 - "$end_epoch" <<'PY'
import sys, time
sys.exit(0 if time.time() < float(sys.argv[1]) else 1)
PY
do
  sample_sockets "$APP_UID" "$(date '+%Y-%m-%dT%H:%M:%S%z')" >> "$WORK/samples.txt" || true
  sleep "$INTERVAL"
done

{
  echo "=== SOCKET SAMPLES ==="
  cat "$WORK/samples.txt"

  echo "=== HBBS DELTA ==="
  delta_file "$HBBS_LOG" "$HBBS_OFF"
  echo "=== HBBR DELTA ==="
  delta_file "$HBBR_LOG" "$HBBR_OFF"
  echo "=== HOST DELTA ==="
  delta_file "$HOST_LOG" "$HOST_OFF"

  echo "=== CORRELATED HIGHLIGHTS ==="
  echo "--- hbbs ---"
  delta_file "$HBBS_LOG" "$HBBS_OFF" | grep -E 'Authentication failed|invalid key|Handle intranet' || true
  echo "--- hbbr ---"
  delta_file "$HBBR_LOG" "$HBBR_OFF" | grep -E 'New relay request|got paired|Relay authentication failed|Relayrequest' || true
  echo "--- host ---"
  delta_file "$HOST_LOG" "$HOST_OFF" | grep -E 'Handle intranet|Server listening on|Failed to handle intranet|declined a LAN listen|Failed to accept connection from|create_relay requested|Failed to create relay connection|Failed to receive public key' || true

  echo "=== LOGCAT ==="
  if command -v logcat >/dev/null 2>&1; then
    logcat -d -T "$START_LOGCAT" 2>/dev/null | grep -Ei 'flutter_hbb|rustdesk|hbb|ActivityManager|LowMemoryKiller|punch attempt|Hole Punched|is_local|peer address|request relay attempt|relay requested from peer|Failed to connect to relay server|Failed to connect via relay server|Timeout|Reset by the peer|model .* closed|licence_key|password|enc_id' || true
    echo "=== LOGCAT model closed context ==="
    logcat -d -T "$START_LOGCAT" 2>/dev/null | grep -E -B 5 'model .* closed' || true
  else
    echo "logcat=unavailable"
  fi

  echo "=== EXIT INFO ==="
  if command -v dumpsys >/dev/null 2>&1; then
    dumpsys activity exit-info "$PACKAGE" 2>/dev/null || echo "exit-info=unavailable"
  else
    echo "exit-info=unavailable"
  fi
  echo "CAPTURE_DONE"
} | redact >> "$WORK/report.txt"

mkdir -p "$(dirname -- "$OUT")"
cp "$WORK/report.txt" "$OUT"
cat "$OUT"
echo "CAPTURE_REPORT=$OUT"
