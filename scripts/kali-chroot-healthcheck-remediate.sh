#!/usr/bin/env bash
# Read-only Kali chroot health check, with opt-in safe remediation and reversible low-memory mode.
# Never kills Android system processes, never changes Android memory-killer settings, and never changes Kali packages.
set -Eeuo pipefail

PHASE="before"
REMEDIATE=0
WITH_DIAG=0
LOW_MODE=""
ROOTFS="${KIT_NH_ROOTFS:-/data/local/tmp/kali/rootfs}"
PROC_DIR="/proc"
MOUNTS="/proc/mounts"
MEMINFO="/proc/meminfo"
STATE_FILE=""
PACKAGE="com.carriez.flutter_hbb"
PS_FILE=""
DATA_DIR="/data"
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

usage() {
  cat <<'EOF'
usage: kali-chroot-healthcheck-remediate.sh [--phase before|after] [--remediate] [--with-foreground-diag] [--low-memory-mode enable|disable|status] [--rootfs <dir>] [--proc-dir <dir>] [--mounts <file>] [--meminfo <file>] [--state-file <file>] [--ps-file <file>] [--data-dir <dir>]
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --phase) PHASE="${2:-}"; shift 2 ;;
    --remediate) REMEDIATE=1; shift ;;
    --with-foreground-diag) WITH_DIAG=1; shift ;;
    --low-memory-mode) LOW_MODE="${2:-}"; shift 2 ;;
    --rootfs) ROOTFS="${2:-}"; shift 2 ;;
    --proc-dir) PROC_DIR="${2:-}"; shift 2 ;;
    --mounts) MOUNTS="${2:-}"; shift 2 ;;
    --meminfo) MEMINFO="${2:-}"; shift 2 ;;
    --state-file) STATE_FILE="${2:-}"; shift 2 ;;
    --ps-file) PS_FILE="${2:-}"; shift 2 ;;
    --data-dir) DATA_DIR="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unexpected argument: $1" >&2; usage >&2; exit 64 ;;
  esac
done

[[ "$PHASE" == before || "$PHASE" == after ]] || { echo "invalid --phase" >&2; exit 64; }
if [[ -n "$LOW_MODE" && "$LOW_MODE" != enable && "$LOW_MODE" != disable && "$LOW_MODE" != status ]]; then
  echo "invalid --low-memory-mode" >&2
  exit 64
fi
[[ -n "$STATE_FILE" ]] || STATE_FILE="${TMPDIR:-/tmp}/kali-chroot-low-memory.state"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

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
  command -v su >/dev/null 2>&1 || return 0
  if [[ "$(su -M -c 'id -u' 2>/dev/null | tail -n 1)" == 0 ]]; then
    ROOT_OK=1
  fi
}
detect_root

root_exec() {
  local quoted="" arg
  for arg in "$@"; do
    quoted+="$(posix_quote "$arg") "
  done
  su -M -c "$quoted"
}

read_maybe_root() {
  local path="$1"
  if [[ "$ROOT_OK" -eq 1 ]] && root_exec cat -- "$path" 2>/dev/null; then
    printf 'root\n' > "$WORK/last_access"
    return 0
  fi
  if [[ -r "$path" ]]; then
    cat -- "$path"
    printf 'non-root\n' > "$WORK/last_access"
    return 0
  fi
  printf 'unavailable\n' > "$WORK/last_access"
  return 1
}

run_maybe_root() {
  if [[ "$ROOT_OK" -eq 1 ]] && root_exec "$@" 2>/dev/null; then
    printf 'root\n' > "$WORK/last_access"
    return 0
  fi
  if "$@" 2>/dev/null; then
    printf 'non-root\n' > "$WORK/last_access"
    return 0
  fi
  printf 'unavailable\n' > "$WORK/last_access"
  return 1
}

access_last() {
  if [[ -f "$WORK/last_access" ]]; then cat "$WORK/last_access"; else printf 'unavailable\n'; fi
}

redact() {
  python3 -c '
import re, sys
text = sys.stdin.read()
uuid_re = re.compile(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")
held = []
def hold(m):
    held.append(m.group(0))
    return "@@UUID%d@@" % (len(held) - 1)
text = uuid_re.sub(hold, text)
text = re.sub(r"(?i)\b(licence_key|license_key|enc_id|password|passwd|secret)\b\s*[=:]\s*\S+", r"\1=[REDACTED_KEY]", text)
text = re.sub(r"(?i)\bkey\b\s*[=:]\s*\S+", "key=[REDACTED_KEY]", text)
text = re.sub(r"(?i)\b(peer[ _-]?id|remote_id|local_id|my_id)\b\s*[=: ]+\s*[0-9]{8,12}\b", r"\1=[REDACTED_ID]", text)
text = re.sub(r"(?i)\bid\b\s*[=:]\s*[0-9]{8,12}\b", "id=[REDACTED_ID]", text)
def standalone(m):
    value = m.group(0)
    prefix = text[max(0, m.start()-16):m.start()]
    if re.search(r"(port|bytes|pid|uid|adj|pss|rss|kb)[=: ]*$", prefix, re.I):
        return value
    if re.search(r"(timestamp|epoch|time)[=: ]*$", prefix, re.I):
        return value
    return "[REDACTED_ID]"
text = re.sub(r"(?<![0-9A-Fa-f:.])\b[0-9]{9,10}\b(?![0-9A-Fa-f:.])", standalone, text)
for i, value in enumerate(held):
    text = text.replace("@@UUID%d@@" % i, value)
sys.stdout.write(text)
'
}

process_table() {
  if [[ -n "$PS_FILE" ]]; then
    cat -- "$PS_FILE"
    printf 'non-root\n' > "$WORK/last_access"
    return 0
  fi
  run_maybe_root ps -A -o pid=,rss=,comm=,args=
}

ALLOW_RE='^(xfdesktop|xfce4-panel|Thunar|xfsettingsd|xfce4-screensaver|xfce4-power-manager|tumblerd|gvfsd.*|xiccd|pulseaudio|pipewire|xfce4-notifyd)$'

is_protected() {
  local comm="$1" args="$2"
  case "$comm" in
    Xvnc|Xtigervnc|hbbs|hbbr|node|npm|sshd|termux|runsv) return 0 ;;
  esac
  if [[ "$comm" == rustdesk && "$args" == *--server* ]]; then
    return 0
  fi
  if [[ "$args" == *Xvnc* || "$args" == *hbbs* || "$args" == *hbbr* ]]; then
    return 0
  fi
  local blob="$comm $args"
  case "$blob" in
    *desktop-commander*|*commander*|*node*|*npm*|*mcp*|*sshd*|*termux*|*com.termux*|*runsv*) return 0 ;;
  esac
  return 1
}

process_present() {
  local want="$1"
  ps -A -o comm=,args= 2>/dev/null | awk -v want="$want" '
    $1 == want { found=1 }
    {
      for (i = 1; i <= NF; i++) {
        n = $i
        sub(".*/", "", n)
        if (n == want) found=1
      }
    }
    END { exit found ? 0 : 1 }
  '
}

restore_desktop_component() {
  local comm="$1" args="$2"
  if [[ -n "${RUSTDESK_LOW_MEM_RESTORE_CMD:-}" ]]; then
    "${RUSTDESK_LOW_MEM_RESTORE_CMD}" "$comm" "$args" </dev/null >/dev/null 2>&1 || true
    return 0
  fi
  # Restore through the Kali PRoot desktop launcher so DISPLAY, XAUTHORITY,
  # XDG runtime and the session D-Bus address match the running desktop.
  local display="${DISPLAY:-:1}"
  local xauth="${XAUTHORITY:-/root/.Xauthority}"
  local runtime="${XDG_RUNTIME_DIR:-/tmp/runtime-root-rustdesk}"
  local dbus="${DBUS_SESSION_BUS_ADDRESS:-}"
  local kit="$SCRIPT_DIR/kit-nethunter"
  local proot_bin="${KIT_NH_PROOT:-/data/local/tmp/kali/bin/proot}"
  local -a guest_env=(/usr/bin/env "DISPLAY=$display" "XAUTHORITY=$xauth" "XDG_RUNTIME_DIR=$runtime" HOME=/root)
  if [[ -n "$dbus" ]]; then
    guest_env+=("DBUS_SESSION_BUS_ADDRESS=$dbus")
  elif [[ -S "$ROOTFS/tmp/runtime-root-rustdesk/bus" ]]; then
    guest_env+=("DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/runtime-root-rustdesk/bus")
  fi
  if [[ -x "$kit" && -x "$proot_bin" ]]; then
    nohup bash "$kit" start --mode proot -- "${guest_env[@]}" "$comm" </dev/null >/dev/null 2>&1 &
  elif command -v proot >/dev/null 2>&1; then
    nohup proot -0 -r "$ROOTFS" -b /dev -b /proc -b /sys -w /root "${guest_env[@]}" "$comm" </dev/null >/dev/null 2>&1 &
  elif [[ -x "$ROOTFS/usr/bin/$comm" ]] && [[ "$(id -u)" -eq 0 ]]; then
    nohup chroot "$ROOTFS" "${guest_env[@]}" "/usr/bin/$comm" </dev/null >/dev/null 2>&1 &
  else
    # Off-device / BIST fallback: keep the desktop environment and use PATH.
    local -a host_env=(env "DISPLAY=$display" "XAUTHORITY=${XAUTHORITY:-$ROOTFS/root/.Xauthority}" "XDG_RUNTIME_DIR=$runtime")
    if [[ -n "$dbus" ]]; then
      host_env+=("DBUS_SESSION_BUS_ADDRESS=$dbus")
    fi
    nohup "${host_env[@]}" "$comm" </dev/null >/dev/null 2>&1 &
  fi
}

low_memory_mode() {
  local mode="$1"
  echo "=== SECTION 3 LOW MEMORY MODE $mode ==="
  process_table > "$WORK/ps.txt" || true
  echo "PROCESS_ACCESS=$(access_last)"
  case "$mode" in
    status)
      if [[ -f "$STATE_FILE" ]]; then
        echo "LOW_MEMORY_MODE=ENABLED"
        echo "STATE_FILE=$STATE_FILE"
        sed 's/^/STOPPED /' "$STATE_FILE" || true
      else
        echo "LOW_MEMORY_MODE=DISABLED"
      fi
      ;;
    enable)
      : > "$WORK/stopped.txt"
      while read -r pid rss comm args; do
        [[ "$pid" =~ ^[0-9]+$ ]] || continue
        if is_protected "$comm" "$args"; then
          echo "PROTECTED pid=$pid comm=$comm"
          continue
        fi
        if [[ "$comm" =~ $ALLOW_RE ]]; then
          live_comm=""
          if [[ -r "/proc/$pid/comm" ]]; then
            live_comm="$(tr -d '\n' < "/proc/$pid/comm" 2>/dev/null || true)"
          fi
          live_args=""
          if [[ -r "/proc/$pid/cmdline" ]]; then
            live_args="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
          fi
          if [[ -z "$live_comm" ]]; then
            echo "STOP_FAILED pid=$pid comm=$comm reason=not_running"
            continue
          fi
          if [[ "$live_comm" != "$comm" && "$live_args" != *"$comm"* && "$args" != *"$comm"* ]]; then
            echo "STOP_FAILED pid=$pid comm=$comm reason=pid_comm_mismatch"
            continue
          fi
          if [[ "$live_comm" != "$comm" && "$live_args" != *"$comm"* ]]; then
            echo "STOP_FAILED pid=$pid comm=$comm reason=pid_comm_mismatch"
            continue
          fi
          if kill -TERM "$pid" 2>/dev/null; then
            sleep 0.2
            if kill -0 "$pid" 2>/dev/null; then
              echo "STOP_FAILED pid=$pid comm=$comm reason=still_running"
            else
              printf '%s\t%s\t%s\n' "$pid" "$comm" "$args" >> "$WORK/stopped.txt"
              echo "STOPPED pid=$pid comm=$comm"
            fi
          else
            echo "STOP_FAILED pid=$pid comm=$comm reason=kill_failed"
          fi
        fi
      done < "$WORK/ps.txt"
      cp "$WORK/stopped.txt" "$STATE_FILE"
      mkdir -p "$ROOTFS/root/.config"
      : > "$ROOTFS/root/.config/rustdesk-low-mem"
      echo "LOW_MEMORY_MODE=ENABLED"
      ;;
    disable)
      if [[ ! -f "$STATE_FILE" ]]; then
        echo "LOW_MEMORY_MODE=DISABLED"
        echo "RESTORE=NONE"
        return 0
      fi
      while IFS=$'\t' read -r pid comm args; do
        [[ -n "$comm" ]] || continue
        if [[ "$comm" =~ $ALLOW_RE ]]; then
          restore_desktop_component "$comm" "$args"
          sleep 0.4
          if process_present "$comm"; then
            echo "RESTORED comm=$comm"
          else
            echo "RESTORE_FAILED comm=$comm"
          fi
        fi
      done < "$STATE_FILE"
      rm -f "$STATE_FILE" "$ROOTFS/root/.config/rustdesk-low-mem"
      echo "LOW_MEMORY_MODE=DISABLED"
      ;;
  esac
}


disk_pressure() {
  echo "--- DATA DISK PRESSURE ---"
  local line used avail
  line="$(df -Pk "$DATA_DIR" 2>/dev/null | awk 'NR==2 {print $4, $5}')" || line=""
  if [[ -z "$line" ]]; then
    echo "DATA_DISK=UNAVAILABLE"
    return 0
  fi
  avail="${line%% *}"
  used="${line##* }"
  used="${used%\%}"
  echo "DATA_AVAIL_KB=$avail"
  echo "DATA_USED_PCT=$used"
  if [[ "$used" =~ ^[0-9]+$ && "$avail" =~ ^[0-9]+$ ]] && { [[ "$used" -ge 90 ]] || [[ "$avail" -lt 2097152 ]]; }; then
    echo "DATA_DISK_PRESSURE=WARNING used_pct=$used avail_kb=$avail"
  else
    echo "DATA_DISK_PRESSURE=OK"
  fi
}

report_runtime() {
  echo "--- PROOT VS KERNEL CHROOT ---"
  echo "RUNTIME_SPLIT=DELIBERATE proot=Xvnc+XFCE kernel_chroot=rustdesk-server"
  local pid rss comm args cmd parent rootlink kind pcmd
  while read -r pid rss comm args; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    case "$comm $args" in
      *rustdesk*|*Xvnc*|*xfce*|*proot*|*kali*) ;;
      *) continue ;;
    esac
    cmd=""
    [[ ! -r "$PROC_DIR/$pid/cmdline" ]] || cmd="$(tr '\0' ' ' < "$PROC_DIR/$pid/cmdline")"
    parent="$(awk '/^PPid:/ {print $2}' "$PROC_DIR/$pid/status" 2>/dev/null || true)"
    rootlink="$(readlink "$PROC_DIR/$pid/root" 2>/dev/null || true)"
    kind="UNKNOWN"
    if [[ "$cmd $args $comm" == *proot* ]]; then
      kind="PROOT"
    elif [[ -n "$parent" ]]; then
      pcmd=""
      [[ ! -r "$PROC_DIR/$parent/cmdline" ]] || pcmd="$(tr '\0' ' ' < "$PROC_DIR/$parent/cmdline")"
      if [[ "$pcmd" == *proot* ]]; then
        kind="PROOT"
      fi
    fi
    if [[ "$kind" == UNKNOWN && -n "$rootlink" && "$rootlink" == "$ROOTFS" ]]; then
      kind="KERNEL_CHROOT"
    elif [[ "$kind" == UNKNOWN && "$args" == *chroot* ]]; then
      kind="KERNEL_CHROOT"
    fi
    echo "RUNTIME pid=$pid comm=$comm kind=$kind"
  done < "$WORK/ps.txt"
}


proc_status_path() {
  local pid="$1"
  if [[ -r "$PROC_DIR/$pid/status" ]]; then
    printf '%s\n' "$PROC_DIR/$pid/status"
  else
    printf '%s\n' "/proc/$pid/status"
  fi
}

proc_cmdline_path() {
  local pid="$1"
  if [[ -r "$PROC_DIR/$pid/cmdline" ]]; then
    printf '%s\n' "$PROC_DIR/$pid/cmdline"
  else
    printf '%s\n' "/proc/$pid/cmdline"
  fi
}

report_desktop_commander() {
  echo "--- DESKTOP COMMANDER / NODE (report only) ---"
  local pid parent cmd ancestors="" found=0
  local -a ancestor_pids=()
  pid="$$"
  while [[ -n "$pid" && "$pid" =~ ^[0-9]+$ && "$pid" -gt 1 ]]; do
    cmd="$(tr '\0' ' ' < "$(proc_cmdline_path "$pid")" 2>/dev/null || true)"
    ancestor_pids+=("$pid")
    echo "ACTIVE_TRANSPORT_ANCESTORS pid=$pid comm=${cmd%% *}"
    parent="$(awk '/^PPid:/ {print $2}' "$(proc_status_path "$pid")" 2>/dev/null || true)"
    [[ -z "$parent" || "$parent" == "$pid" ]] && break
    pid="$parent"
  done

  local rss comm args label tree walk hops
  while read -r pid rss comm args; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    case "$comm $args" in
      *node*|*npm*|*commander*|*desktop-commander*|*runsv*)
        label="NON_ANCESTOR_CANDIDATE"
        walk="$pid"
        hops=0
        while [[ -n "$walk" && "$walk" =~ ^[0-9]+$ && "$hops" -lt 32 ]]; do
          for tree in "${ancestor_pids[@]+"${ancestor_pids[@]}"}"; do
            if [[ "$tree" == "$walk" ]]; then
              label="ACTIVE_TRANSPORT"
              break 2
            fi
          done
          walk="$(awk '/^PPid:/ {print $2}' "$(proc_status_path "$walk")" 2>/dev/null || true)"
          hops=$((hops+1))
        done
        echo "DESKTOP_COMMANDER_REPORT pid=$pid rss_kb=$rss comm=$comm label=$label action=NEVER_KILL"
        found=1
        ;;
    esac
  done < "$WORK/ps.txt"
  [[ "$found" -eq 1 ]] || echo "DESKTOP_COMMANDER_REPORT=NONE"
  if command -v sv >/dev/null 2>&1; then
    sv status "${PREFIX:-/data/data/com.termux/files/usr}/var/service/commander" 2>/dev/null | sed 's/^/COMMANDER_SV /' || echo "COMMANDER_SV=UNAVAILABLE"
  else
    echo "COMMANDER_SV=UNAVAILABLE"
  fi
}

section_memory() {
  echo "=== SECTION 1 MEMORY PRESSURE phase=$PHASE ==="
  if read_maybe_root "$MEMINFO" > "$WORK/meminfo" 2>/dev/null; then
    echo "MEMINFO_ACCESS=$(access_last)"
    awk '
      $1=="MemTotal:" {print "MemTotal_kB="$2}
      $1=="MemAvailable:" {print "MemAvailable_kB="$2}
      $1=="SwapTotal:" {print "SwapTotal_kB="$2}
      $1=="SwapFree:" {print "SwapFree_kB="$2}
    ' "$WORK/meminfo"
  else
    echo "MEMINFO_ACCESS=unavailable"
  fi

  echo "--- TOP PSS/RSS ---"
  process_table > "$WORK/ps.txt" || true
  echo "PROCESS_ACCESS=$(access_last)"
  python3 - "$PROC_DIR" "$WORK/ps.txt" "$ROOT_OK" <<'PY'
import os, sys, subprocess
proc_dir, ps_path, root_ok = sys.argv[1:4]
rows = []
try:
    lines = open(ps_path, encoding="utf-8", errors="replace").read().splitlines()
except OSError:
    lines = []

def read_pss(pid):
    path = os.path.join(proc_dir, pid, "smaps_rollup")
    try:
        body = open(path, encoding="utf-8", errors="replace").read()
        access = "non-root"
    except OSError:
        body = ""
        access = "unavailable"
        if root_ok == "1":
            try:
                body = subprocess.check_output(["su", "-M", "-c", "cat -- '" + path.replace("'", "'\\''") + "'"], stderr=subprocess.DEVNULL, text=True)
                access = "root"
            except Exception:
                body = ""
    pss = ""
    for line in body.splitlines():
        if line.startswith("Pss:"):
            pss = line.split()[1]
            break
    return pss, access

accesses = set()
for line in lines:
    parts = line.split(None, 3)
    if len(parts) < 3 or not parts[0].isdigit():
        continue
    pid, rss, comm = parts[0], parts[1], parts[2]
    pss, access = read_pss(pid)
    accesses.add(access)
    rows.append((int(pss or (rss if rss.isdigit() else 0) or 0), pid, rss, pss or "unavailable", comm))
rows.sort(reverse=True)
if "root" in accesses:
    print("PSS_ACCESS=root")
elif "non-root" in accesses:
    print("PSS_ACCESS=non-root")
else:
    print("PSS_ACCESS=unavailable")
for _, pid, rss, pss, comm in rows[:8]:
    print(f"pid={pid} rss_kb={rss} pss_kb={pss} comm={comm}")
PY

  disk_pressure
  report_runtime
  report_desktop_commander

  echo "--- DUPLICATE PROCESSES ---"
  awk '
    NF >= 3 {
      comm=$3
      count[comm]++
    }
    END {
      found=0
      for (comm in count) if (count[comm] > 1) {
        print "DUPLICATE comm=" comm " count=" count[comm]
        found=1
      }
      if (!found) print "DUPLICATE=NONE"
    }
  ' "$WORK/ps.txt"

  echo "--- EXIT INFO ---"
  if command -v dumpsys >/dev/null 2>&1; then
    if dump="$(run_maybe_root dumpsys activity exit-info "$PACKAGE")"; then
      echo "DUMPSYS_ACCESS=$(access_last)"
      printf '%s\n' "$dump"
      if printf '%s\n' "$dump" | grep -Eq 'LOW_MEMORY|reason=3|reason: 3'; then
        echo "EXIT_INFO_LOW_MEMORY=YES"
      else
        echo "EXIT_INFO_LOW_MEMORY=NO"
      fi
    else
      echo "DUMPSYS_ACCESS=unavailable"
      echo "exit-info=UNAVAILABLE"
    fi
  else
    echo "DUMPSYS_ACCESS=unavailable"
    echo "exit-info=UNAVAILABLE"
  fi
}

mounted_at() {
  local target="$1"
  awk -v t="$target" '$2 == t {found=1} END {exit found ? 0 : 1}' "$MOUNTS"
}

inside_proot() {
  local pid="$$" cmd
  if [[ -n "${PROOT_TMP_DIR:-}${PROOT_LOADER:-}" ]]; then
    return 0
  fi
  while [[ -n "$pid" && "$pid" =~ ^[0-9]+$ && "$pid" -gt 1 ]]; do
    cmd="$(tr '\0' ' ' < "$(proc_cmdline_path "$pid")" 2>/dev/null || true)"
    [[ "$cmd" == *proot* ]] && return 0
    pid="$(awk '/^PPid:/ {print $2}' "$(proc_status_path "$pid")" 2>/dev/null || true)"
  done
  return 1
}

safe_mount_target() {
  local target="$1" canon root_canon
  canon="$(readlink -f "$target" 2>/dev/null || printf '%s' "$target")"
  if [[ -e "$canon" && ( "$canon" -ef /dev || "$canon" -ef /dev/pts || ( -e /dev/shm && "$canon" -ef /dev/shm ) ) ]]; then
    echo "MOUNT_GUARD=REFUSED_ANDROID_DEV target=$canon"
    return 1
  fi
  case "$canon" in
    /dev|/dev/pts|/dev/shm|/dev/*)
      root_canon="$(readlink -f "$ROOTFS" 2>/dev/null || printf '%s' "$ROOTFS")"
      if [[ -z "$root_canon" || "$root_canon" == / || "$canon" != "$root_canon"/* ]]; then
        echo "MOUNT_GUARD=REFUSED_ANDROID_DEV target=$canon"
        return 1
      fi
      ;;
  esac
  if [[ -d "$ROOTFS/dev" && "$ROOTFS/dev" -ef /dev ]]; then
    case "$canon" in
      "$ROOTFS"/dev|"$ROOTFS"/dev/*)
        echo "MOUNT_GUARD=REFUSED_ANDROID_DEV target=$canon"
        return 1
        ;;
    esac
  fi
  if inside_proot; then
    echo "MOUNT_GUARD=REFUSED_PROOT target=$canon"
    return 1
  fi
  return 0
}

check_plain_dir() {
  local label="$1" target="$2"
  if [[ -d "$target" ]]; then
    echo "DIR $label=OK target=$target"
    return 0
  fi
  echo "DIR $label=MISSING target=$target"
  if [[ "$REMEDIATE" -eq 1 ]]; then
    mkdir -p "$target"
    if [[ -d "$target" ]]; then
      echo "DIR $label=OK target=$target"
    fi
  fi
}

check_mount() {
  local label="$1" target="$2"
  shift 2
  if [[ "$label" == shm ]]; then
    if mounted_at "$target"; then
      echo "MOUNT shm=OK target=$target"
    else
      echo "MOUNT shm=INFORMATIONAL_MISSING target=$target xcb_fallback_avoids_sysv_shm"
    fi
    return 0
  fi
  if mounted_at "$target"; then
    echo "MOUNT $label=OK target=$target"
    return 0
  fi
  echo "MOUNT $label=MISSING target=$target"
  if [[ "$REMEDIATE" -eq 1 ]]; then
    if ! safe_mount_target "$target"; then
      echo "MOUNT $label=REMEDIATE_REFUSED target=$target"
      return 0
    fi
    mkdir -p "$target"
    if ! mounted_at "$target"; then
      "$@" || true
    fi
    if mounted_at "$target"; then
      echo "MOUNT $label=REMEDIATED target=$target"
    else
      echo "MOUNT $label=REMEDIATE_FAILED target=$target"
    fi
  fi
}

section_health() {
  echo "=== SECTION 2 CHROOT SYSTEM HEALTH remediate=$REMEDIATE ==="
  if [[ ! -r "$MOUNTS" ]]; then
    if read_maybe_root "$MOUNTS" > "$WORK/mounts" 2>/dev/null; then
      MOUNTS="$WORK/mounts"
      echo "MOUNTS_ACCESS=$(access_last)"
    else
      echo "MOUNTS_ACCESS=unavailable"
      : > "$WORK/mounts"
      MOUNTS="$WORK/mounts"
    fi
  else
    echo "MOUNTS_ACCESS=non-root"
  fi

  check_mount proc "$ROOTFS/proc" mount --bind /proc "$ROOTFS/proc"
  check_mount sys "$ROOTFS/sys" mount --bind /sys "$ROOTFS/sys"
  if mounted_at "$ROOTFS/dev"; then
    echo "MOUNT dev=OK target=$ROOTFS/dev"
  else
    echo "MOUNT dev=SKIPPED_NO_BIND target=$ROOTFS/dev"
  fi
  check_mount devpts "$ROOTFS/dev/pts" mount -t devpts devpts "$ROOTFS/dev/pts"
  check_mount shm "$ROOTFS/dev/shm" mount -t tmpfs -o size=64m,mode=1777 tmpfs "$ROOTFS/dev/shm"
  check_plain_dir run "$ROOTFS/run"
  check_plain_dir tmp "$ROOTFS/tmp"

  if [[ -S "$ROOTFS/run/dbus/system_bus_socket" || -S "$ROOTFS/var/run/dbus/system_bus_socket" ]]; then
    echo "DBUS=OK"
  else
    echo "DBUS=MISSING"
  fi
  if [[ -S "$ROOTFS/tmp/.X11-unix/X1" ]]; then
    echo "X11_SOCKET=OK"
  else
    echo "X11_SOCKET=MISSING"
  fi
  if [[ -d "$ROOTFS/tmp/runtime-root-rustdesk" ]]; then
    echo "XDG_RUNTIME_DIR=OK"
  else
    echo "XDG_RUNTIME_DIR=MISSING"
    if [[ "$REMEDIATE" -eq 1 ]]; then
      mkdir -p "$ROOTFS/tmp/runtime-root-rustdesk"
      chmod 700 "$ROOTFS/tmp/runtime-root-rustdesk" || true
      echo "XDG_RUNTIME_DIR=REMEDIATED"
    fi
  fi

  if python3 - <<'PY'
import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
s.close()
PY
  then
    echo "LOOPBACK_BIND=OK"
  else
    echo "LOOPBACK_BIND=FAIL"
  fi

  if command -v iptables >/dev/null 2>&1; then
    if ipt_out="$(run_maybe_root iptables -S INPUT)"; then
      echo "IPTABLES_ACCESS=$(access_last)"
      if printf '%s\n' "$ipt_out" | grep -Eq 'lo|127.0.0.1'; then
        echo "IPTABLES_LOOPBACK=PRESENT"
      else
        echo "IPTABLES_LOOPBACK=NOT_LISTED"
      fi
    else
      echo "IPTABLES_ACCESS=unavailable"
    fi
  else
    echo "IPTABLES_ACCESS=unavailable"
  fi

  echo "--- STALE PID/LOCK ---"
  local stale=0 f pid
  for f in "$ROOTFS/tmp/.X1-lock" "$ROOTFS/run/rustdesk.pid" "$ROOTFS/tmp/rustdesk.pid"; do
    [[ -e "$f" ]] || continue
    pid="$(tr -dc '0-9' < "$f" 2>/dev/null || true)"
    if [[ -n "$pid" && ! -d "$PROC_DIR/$pid" ]]; then
      echo "STALE file=$f pid=$pid"
      stale=1
      if [[ "$REMEDIATE" -eq 1 ]]; then
        rm -f "$f"
        echo "STALE_REMOVED file=$f"
      fi
    fi
  done
  [[ "$stale" -eq 1 ]] || echo "STALE=NONE"

  echo "--- DATA FREE SPACE ---"
  df -Pk "$DATA_DIR" 2>/dev/null | awk 'NR==2 {print "DATA_AVAIL_KB="$4}' || echo "DATA_AVAIL=UNAVAILABLE"

  if [[ "$WITH_DIAG" -eq 1 ]]; then
    echo "=== FOREGROUND DIAG ==="
    bash "$SCRIPT_DIR/capture-rustdesk-foreground-relay-diag.sh" --duration 1 --interval 0.5 || echo "FOREGROUND_DIAG=UNAVAILABLE"
  fi
}

{
  section_memory
  echo "PRIMARY_REMEDIATION=OPT_IN_LOW_MEMORY_MODE"
  if [[ -n "$LOW_MODE" ]]; then
    low_memory_mode "$LOW_MODE"
  fi
  section_health
} | redact
