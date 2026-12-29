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
SHARED_PREFS_DIR=""
MEMINFO=""
DETACH=0
MOCK=0
CHILD=0

usage() {
  cat <<'EOF'
usage: capture-rustdesk-foreground-relay-diag.sh [--duration <sec>] [--interval <sec>] [--out <file>] [--package <pkg>] [--hbbs-log <file>] [--hbbr-log <file>] [--host-log <file>] [--proc-net-dir <dir>] [--proc-dir <dir>] [--shared-prefs-dir <dir>] [--meminfo <file>] [--detach] [--mock]
EOF
}

ORIG_ARGS=("$@")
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
    --shared-prefs-dir) SHARED_PREFS_DIR="${2:-}"; shift 2 ;;
    --meminfo) MEMINFO="${2:-}"; shift 2 ;;
    --detach|--detached) DETACH=1; shift ;;
    --mock) MOCK=1; shift ;;
    --capture-child) CHILD=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unexpected argument: $1" >&2; usage >&2; exit 64 ;;
  esac
done

[[ "$DURATION" =~ ^[0-9]+([.][0-9]+)?$ ]] || { echo "invalid --duration" >&2; exit 64; }
[[ "$INTERVAL" =~ ^[0-9]+([.][0-9]+)?$ ]] || { echo "invalid --interval" >&2; exit 64; }
[[ "$PACKAGE" =~ ^[A-Za-z0-9._]+$ ]] || { echo "invalid --package" >&2; exit 64; }
[[ -n "$SHARED_PREFS_DIR" ]] || SHARED_PREFS_DIR="/data/data/$PACKAGE/shared_prefs"
[[ -n "$MEMINFO" ]] || MEMINFO="$PROC_DIR/meminfo"

if [[ -z "$OUT" ]]; then
  OUT="${TMPDIR:-/tmp}/rustdesk-foreground-relay-diag-$(date +%Y%m%d-%H%M%S).txt"
fi
DONE_MARKER="$OUT.done"
READY_MARKER="$OUT.ready"

if [[ "$DETACH" -eq 1 && "$CHILD" -eq 0 ]]; then
  child_args=(--capture-child --out "$OUT")
  for arg in "${ORIG_ARGS[@]}"; do
    case "$arg" in
      --detach|--detached) ;;
      *) child_args+=("$arg") ;;
    esac
  done
  rm -f "$DONE_MARKER" "$READY_MARKER"
  nohup bash "$0" "${child_args[@]}" </dev/null >/dev/null 2>&1 &
  echo "CAPTURE_DETACHED_PID=$!"
  echo "CAPTURE_REPORT=$OUT"
  echo "READY_MARKER=$READY_MARKER"
  echo "CAPTURE_DONE_MARKER=$DONE_MARKER"
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

root_available() {
  [[ "$MOCK" -eq 0 ]] || return 1
  command -v su >/dev/null 2>&1 || return 1
  [[ "$(su -M -c 'id -u' 2>/dev/null | tail -n 1)" == 0 ]]
}

posix_quote() {
  local s="$1" out="'" i c
  for ((i = 0; i < ${#s}; i++)); do
    c="${s:i:1}"
    if [[ "$c" == "'" ]]; then
      out+="'\''"
    else
      out+="$c"
    fi
  done
  out+="'"
  printf '%s' "$out"
}

ROOT_OK=0
detect_root() {
  ROOT_OK=0
  [[ "$MOCK" -eq 0 ]] || return 0
  command -v su >/dev/null 2>&1 || return 0
  if [[ "$(su -M -c 'id -u' 2>/dev/null | tail -n 1)" == 0 ]]; then
    ROOT_OK=1
  fi
}

note_access() {
  printf '%s\n' "$2" > "$WORK/access.$1"
}

access_of() {
  if [[ -f "$WORK/access.$1" ]]; then
    cat "$WORK/access.$1"
  else
    printf 'unavailable\n'
  fi
}

root_exec() {
  local quoted="" arg
  for arg in "$@"; do
    quoted+="$(posix_quote "$arg") "
  done
  su -M -c "$quoted"
}

read_file() {
  local path="$1"
  if [[ "$ROOT_OK" -eq 1 ]]; then
    if root_exec cat -- "$path" 2>/dev/null; then
      note_access last_read root
      return 0
    fi
  fi
  if [[ -r "$path" ]]; then
    cat -- "$path"
    note_access last_read non-root
    return 0
  fi
  note_access last_read unavailable
  return 1
}

run_root_cmd() {
  if [[ "$ROOT_OK" -eq 1 ]]; then
    if root_exec "$@" 2>/dev/null; then
      note_access last_cmd root
      return 0
    fi
  fi
  if "$@" 2>/dev/null; then
    note_access last_cmd non-root
    return 0
  fi
  note_access last_cmd unavailable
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
  local f listing
  : > "$WORK/ids.txt"
  for f in \
    "$BASE/server/id_ed25519.pub" \
    "/data/local/tmp/kali/rootfs/root/.config/rustdesk/RustDesk.toml" \
    "/data/local/tmp/kali/rootfs/root/.config/rustdesk/RustDesk2.toml" \
    "$HOME_TERMUX/.config/rustdesk/RustDesk.toml"; do
    [[ -e "$f" ]] || continue
    [[ -d "$f" ]] && continue
    read_file "$f" 2>/dev/null | grep -Eo '(^|[^0-9])[0-9]{9,10}([^0-9]|$)' | grep -Eo '[0-9]{9,10}' >> "$WORK/ids.txt" || true
  done
  listing="$(run_root_cmd ls -1 "$SHARED_PREFS_DIR" 2>/dev/null || true)"
  if [[ -n "$listing" ]]; then
    while IFS= read -r name; do
      [[ "$name" == *.xml ]] || continue
      read_file "$SHARED_PREFS_DIR/$name" 2>/dev/null | grep -Eo '(^|[^0-9])[0-9]{9,10}([^0-9]|$)' | grep -Eo '[0-9]{9,10}' >> "$WORK/ids.txt" || true
    done <<< "$listing"
    echo "SHARED_PREFS_SCAN=OK" > "$WORK/prefs.status"
  else
    echo "SHARED_PREFS_SCAN=UNAVAILABLE" > "$WORK/prefs.status"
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
    prefix = text[max(0, start-16):start]
    if re.search(r"(port|bytes|pid|uid|adj)[=: ]*$", prefix, re.I):
        return value
    # Preserve a unix epoch only when it is explicitly labeled as a timestamp.
    if re.search(r"(timestamp|epoch|time)[=: ]*$", prefix, re.I):
        return value
    return "[REDACTED_ID]"

text = re.sub(r"(?<![0-9A-Fa-f:.])\b[0-9]{9,10}\b(?![0-9A-Fa-f:.])", standalone, text)
for i, value in enumerate(held):
    text = text.replace(f"@@UUID{i}@@", value)
sys.stdout.write(text)
PY
}

snapshot_proc_net() {
  local name dest seen_root=0 seen_nonroot=0 seen_ok=0
  mkdir -p "$WORK/procnet" "$WORK/proc"
  for name in tcp tcp6 udp udp6; do
    dest="$WORK/procnet/$name"
    if read_file "$PROC_NET_DIR/$name" > "$dest" 2>/dev/null; then
      echo ok > "$dest.state"
      seen_ok=1
      if [[ "$(access_of last_read)" == root ]]; then seen_root=1; else seen_nonroot=1; fi
    else
      echo unreadable > "$dest.state"
      : > "$dest"
    fi
  done
  if [[ "$seen_root" -eq 1 ]]; then
    note_access sockets root
  elif [[ "$seen_ok" -eq 1 ]]; then
    note_access sockets non-root
  else
    note_access sockets unavailable
  fi
}

snapshot_proc_pids() {
  local pid status
  rm -rf "$WORK/proc"
  mkdir -p "$WORK/proc"
  if [[ "$ROOT_OK" -eq 1 ]]; then
    if root_exec sh -c 'for d in "$1"/[0-9]*; do [ -d "$d" ] || continue; pid=${d##*/}; echo PID:$pid; echo STATUS; cat "$d/status" 2>/dev/null; echo ADJ; cat "$d/oom_score_adj" 2>/dev/null; done' sh "$PROC_DIR" > "$WORK/proc.bundle" 2>/dev/null; then
      note_access proc root
    else
      note_access proc unavailable
      : > "$WORK/proc.bundle"
    fi
    python3 - "$WORK/proc.bundle" "$WORK/proc" <<"PY"
import os, sys
bundle, dest = sys.argv[1:3]
pid = None
section = None
buf = {"STATUS": [], "ADJ": []}
def flush():
    if not pid:
        return
    os.makedirs(os.path.join(dest, pid), exist_ok=True)
    open(os.path.join(dest, pid, "status"), "w").write("".join(buf["STATUS"]))
    open(os.path.join(dest, pid, "oom_score_adj"), "w").write("".join(buf["ADJ"]))
try:
    lines = open(bundle, encoding="utf-8", errors="replace").read().splitlines(True)
except OSError:
    lines = []
for line in lines:
    if line.startswith("PID:"):
        flush()
        pid = line.split(":", 1)[1].strip()
        section = None
        buf = {"STATUS": [], "ADJ": []}
    elif line.strip() == "STATUS":
        section = "STATUS"
    elif line.strip() == "ADJ":
        section = "ADJ"
    elif section:
        buf[section].append(line)
flush()
PY
    return 0
  fi
  if [[ -r "$PROC_DIR" || "$MOCK" -eq 1 ]]; then
    note_access proc non-root
    for status in "$PROC_DIR"/[0-9]*/status; do
      [[ -e "$status" ]] || continue
      pid="$(basename "$(dirname "$status")")"
      mkdir -p "$WORK/proc/$pid"
      read_file "$status" > "$WORK/proc/$pid/status" 2>/dev/null || true
      read_file "$PROC_DIR/$pid/oom_score_adj" > "$WORK/proc/$pid/oom_score_adj" 2>/dev/null || true
    done
    return 0
  fi
  note_access proc unavailable
}

sample_sockets() {
  local uid="$1" stamp="$2"
  snapshot_proc_net
  snapshot_proc_pids
  python3 - "$WORK/procnet" "$WORK/proc" "$uid" "$stamp" <<'PY'
import os, sys, glob
proc_net, proc_dir, uid, stamp = sys.argv[1:5]
ports = {21115, 21116, 21117, 21118, 21119}

def dec_v4(token):
    ip, port = token.split(":")
    raw = bytes.fromhex(ip)
    addr = ".".join(str(b) for b in raw[::-1])
    return addr, int(port, 16)

def dec_v6(token):
    ip, port = token.split(":")
    raw = bytes.fromhex(ip)
    words = [raw[i:i+4][::-1] for i in range(0, 16, 4)]
    packed = b"".join(words)
    if packed[:12] == b"\x00" * 10 + b"\xff\xff":
        addr = ".".join(str(b) for b in packed[12:])
    elif packed == b"\x00" * 15 + b"\x01":
        addr = "::1"
    elif packed == b"\x00" * 16:
        addr = "::"
    else:
        addr = ":".join(f"{int.from_bytes(packed[i:i+2], 'big'):x}" for i in range(0, 16, 2))
    return addr, int(port, 16)

rows = []
unreadable = []
readable = 0
for name, decoder, proto in (
    ("tcp", dec_v4, "tcp"),
    ("udp", dec_v4, "udp"),
    ("tcp6", dec_v6, "tcp6"),
    ("udp6", dec_v6, "udp6"),
):
    state_path = os.path.join(proc_net, name + ".state")
    state = open(state_path).read().strip() if os.path.exists(state_path) else "unreadable"
    if state != "ok":
        unreadable.append(name)
        continue
    readable += 1
    path = os.path.join(proc_net, name)
    lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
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
            adj = open(adj_path, encoding="utf-8", errors="replace").read().strip() or "unreadable"
        except OSError:
            adj = "unreadable"
        oom.append(f"{stamp} pid={pid} name={name} uid={proc_uid} oom_score_adj={adj}")

print(f"SAMPLE {stamp} app_uid={uid or 'unknown'}")
if readable == 0:
    print(f"{stamp} sockets=UNREADABLE")
elif unreadable:
    print(f"{stamp} sockets=PARTIAL_ACCESS unreadable={','.join(unreadable)}")
    if rows:
        print("\n".join(rows))
elif rows:
    print("\n".join(rows))
else:
    print(f"{stamp} sockets=none")
if oom:
    print("\n".join(oom))
else:
    print(f"{stamp} oom_score_adj=unavailable")
PY
}

mem_snapshot() {
  local label="$1"
  echo "=== MEMORY $label ==="
  if ! read_file "$MEMINFO" > "$WORK/meminfo" 2>/dev/null; then
    echo "MEMINFO=UNREADABLE"
    return 0
  fi
  awk -v label="$label" '
    $1=="MemTotal:" {mt=$2}
    $1=="MemAvailable:" {ma=$2}
    $1=="SwapTotal:" {st=$2}
    $1=="SwapFree:" {sf=$2}
    END {
      printf "MemTotal_kB=%s\nMemAvailable_kB=%s\nSwapTotal_kB=%s\nSwapFree_kB=%s\n", mt, ma, st, sf
    }
  ' "$WORK/meminfo"
}

relay_setting() {
  local value="${ALWAYS_USE_RELAY:-}"
  if [[ -n "$value" ]]; then
    note_access relay non-root
    echo "ALWAYS_USE_RELAY=$value"
    echo "RELAY_ACCESS=$(access_of relay)"
    return
  fi
  local f
  for f in \
    "/data/local/tmp/kali/rootfs/root/.config/rustdesk/RustDesk2.toml" \
    "$HOME_TERMUX/.config/rustdesk/RustDesk2.toml"; do
    if read_file "$f" >/dev/null 2>&1; then
      if read_file "$f" 2>/dev/null | grep -q 'always-use-relay\|ALWAYS_USE_RELAY'; then
        value="$(read_file "$f" 2>/dev/null | sed -n 's/.*always-use-relay[^A-Za-z0-9]*\([A-Za-z0-9]*\).*/\1/p' | head -n 1 || true)"
        if [[ -n "$value" ]]; then
          note_access relay "$(access_of last_read)"
          echo "ALWAYS_USE_RELAY=$value"
          echo "RELAY_ACCESS=$(access_of relay)"
          return
        fi
      fi
    fi
  done
  local listing environ=""
  if listing="$(run_root_cmd sh -c 'ls -1 "$1"/[0-9]*/environ 2>/dev/null' sh "$PROC_DIR" 2>/dev/null)"; then
    note_access relay "$(access_of last_cmd)"
  else
    note_access relay unavailable
    echo "ALWAYS_USE_RELAY=UNKNOWN"
    echo "RELAY_ACCESS=unavailable"
    return
  fi
  local found=0
  while IFS= read -r environ; do
    [[ -n "$environ" ]] || continue
    found=1
    value="$(read_file "$environ" 2>/dev/null | python3 -c 'import sys
data = sys.stdin.buffer.read().split(bytes([0]))
for item in data:
    if item.startswith(b"ALWAYS_USE_RELAY="):
        sys.stdout.write(item.split(b"=", 1)[1].decode("utf-8", "replace"))
        break
' || true)"
    if [[ -n "$value" ]]; then
      echo "ALWAYS_USE_RELAY=$value"
      echo "RELAY_ACCESS=$(access_of relay)"
      return
    fi
  done <<< "$listing"
  if [[ "$found" -eq 0 ]]; then
    echo "ALWAYS_USE_RELAY=UNKNOWN"
    echo "RELAY_ACCESS=$(access_of relay)"
    return
  fi
  echo "ALWAYS_USE_RELAY=UNSET"
  echo "RELAY_ACCESS=$(access_of relay)"
}

detect_root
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
  cat "$WORK/prefs.status"
  echo "=== START SETTINGS ==="
  relay_setting
  mem_snapshot START
  echo "CAPTURE_READY"
  echo "Trigger one foreground Android connect attempt now."
} | redact | tee "$WORK/report.txt"
printf 'CAPTURE_READY\n' > "$READY_MARKER"

end_epoch="$(python3 - "$START_EPOCH" "$DURATION" <<'PY'
import sys
print(float(sys.argv[1]) + float(sys.argv[2]))
PY
)"

: > "$WORK/samples.txt"
prev_ms=""
while python3 - "$end_epoch" <<'PY'
import sys, time
sys.exit(0 if time.time() < float(sys.argv[1]) else 1)
PY
do
  now_ms="$(python3 - <<'PY'
import time
print(int(time.time() * 1000))
PY
)"
  if [[ -n "$prev_ms" ]]; then
    gap_ms=$((now_ms - prev_ms))
    echo "SAMPLE_GAP_MS=$gap_ms" >> "$WORK/samples.txt"
    limit_ms="$(python3 - "$INTERVAL" <<'PY'
import sys
print(int(float(sys.argv[1]) * 2.5 * 1000))
PY
)"
    if (( gap_ms > limit_ms )); then
      echo "SAMPLE_GAP_WARNING gap_ms=$gap_ms limit_ms=$limit_ms" >> "$WORK/samples.txt"
    fi
  fi
  prev_ms="$now_ms"
  sample_sockets "$APP_UID" "$(date '+%Y-%m-%dT%H:%M:%S%z')" >> "$WORK/samples.txt" || true
  sleep "$INTERVAL"
done

{
  echo "=== SOCKET SAMPLES ==="
  echo "SOCKETS_ACCESS=$(access_of sockets)"
  echo "PROC_ACCESS=$(access_of proc)"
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
    if logcat_out="$(run_root_cmd logcat -d -T "$START_LOGCAT")"; then
      echo "LOGCAT_ACCESS=$(access_of last_cmd)"
      printf '%s\n' "$logcat_out" | grep -Ei 'flutter_hbb|rustdesk|hbb|ActivityManager|LowMemoryKiller|punch attempt|Hole Punched|is_local|peer address|request relay attempt|relay requested from peer|Failed to connect to relay server|Failed to connect via relay server|Timeout|Reset by the peer|model .* closed|licence_key|password|enc_id' || true
      echo "=== LOGCAT model closed context ==="
      printf '%s\n' "$logcat_out" | grep -E -B 5 'model .* closed' || true
    else
      echo "LOGCAT_ACCESS=unavailable"
      echo "logcat=UNAVAILABLE"
      echo "logcat=PARTIAL_ACCESS"
    fi
  else
    echo "LOGCAT_ACCESS=unavailable"
    echo "logcat=UNAVAILABLE"
  fi

  echo "=== EXIT INFO ==="
  if command -v dumpsys >/dev/null 2>&1; then
    if dump_out="$(run_root_cmd dumpsys activity exit-info "$PACKAGE")"; then
      echo "DUMPSYS_ACCESS=$(access_of last_cmd)"
      printf '%s\n' "$dump_out"
    else
      echo "DUMPSYS_ACCESS=unavailable"
      echo "exit-info=UNAVAILABLE"
      echo "exit-info=PARTIAL_ACCESS"
    fi
  else
    echo "DUMPSYS_ACCESS=unavailable"
    echo "exit-info=UNAVAILABLE"
  fi

  echo "=== END SETTINGS ==="
  relay_setting
  mem_snapshot END
  echo "CAPTURE_DONE"
} | redact >> "$WORK/report.txt"

mkdir -p "$(dirname -- "$OUT")"
cp "$WORK/report.txt" "$OUT"
if [[ "$CHILD" -eq 1 ]]; then
  printf 'CAPTURE_DONE\n' > "$DONE_MARKER"
else
  cat "$OUT"
  echo "CAPTURE_REPORT=$OUT"
fi
