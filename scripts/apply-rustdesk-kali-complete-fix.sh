#!/usr/bin/env bash
# Unified, idempotent, rollback-safe, self-verifying RustDesk + Kali one-shot fix & acceptance script.
# Synthesizes:
#   - Android 15 runtime hardening (termux-wake-lock, reversible deviceidle whitelist, read-only freezer & RDC check)
#   - Lean Kali X11 profile (xfwm4 --compositor=off) & headless rustdesk --server (no GUI/tray overhead)
#   - Dual coexistent local connection paths:
#       Path 1 (Primary):   Direct IP 127.0.0.1:21128 (never 21118, which hbbs WebSocket binds)
#       Path 2 (Secondary): Dual-stack local hbbs/hbbr loopback (Kali [::1]:21116 -> Android 127.0.0.1:21116/21117)
#   - Pre-mutation timestamped snapshots with SHA-256 manifest, end-to-end self-verification, redaction, and auto-rollback.
set -Eeuo pipefail

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"

MODE="apply"
LOW_MEMORY_MODE="enable"
CONNECTION_MODE="both"
DIRECT_PORT="21128"
RELAY_POLICY="auto"
ROLLBACK_TARGET=""
MOCK_MODE=0
INJECT_VERIFY_FAIL=0

ROOTFS="${KIT_NH_ROOTFS:-/data/local/tmp/kali/rootfs}"
TERMUX_HOME="${HOME:-/data/data/com.termux/files/home}"
SVDIR="${PREFIX:-/data/data/com.termux/files/usr}/var/service"
MOUNTS_FILE="/proc/mounts"
PROC_DIR="/proc"
MEMINFO_FILE="/proc/meminfo"
DATA_DIR="/data"
SNAPSHOT_ROOT=""

usage() {
  cat <<'EOF'
usage: apply-rustdesk-kali-complete-fix.sh [options]

Modes:
  --apply                           Apply all fixes idempotently with snapshot, verify, and auto-rollback (default)
  --dry-run                         Print planned actions and run read-only preflight/health checks; zero mutations
  --verify-only | --check           Run end-to-end self-verification only (read-only)
  --rollback <snapshot-dir|latest>  Restore pre-run files, hbbs env, desktop toggles, and deviceidle whitelist delta

Options:
  --low-memory-mode enable|disable|keep   Lean Kali desktop + headless rustdesk --server (default: enable)
  --connection-mode both|direct|relay     Local connection path(s) to configure (default: both)
  --direct-port <port>                    Direct IP port for Kali RustDesk (default: 21128; 21118 forbidden)
  --relay-policy auto|N|Y                 hbbs ALWAYS_USE_RELAY policy (default: auto -> Y for dual-stack loopback)

Injectable paths (for off-device BIST / CI):
  --rootfs <dir>
  --termux-home <dir>
  --svdir <dir>
  --mounts <file>
  --proc-dir <dir>
  --meminfo <file>
  --data-dir <dir>
  --snapshot-root <dir>
  --mock-mode
  --inject-verify-fail
  -h | --help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --apply) MODE="apply"; shift ;;
    --dry-run) MODE="dry-run"; shift ;;
    --verify-only|--check) MODE="verify-only"; shift ;;
    --rollback) MODE="rollback"; ROLLBACK_TARGET="${2:-latest}"; shift 2 ;;
    --low-memory-mode) LOW_MEMORY_MODE="${2:-}"; shift 2 ;;
    --connection-mode) CONNECTION_MODE="${2:-}"; shift 2 ;;
    --direct-port) DIRECT_PORT="${2:-}"; shift 2 ;;
    --relay-policy) RELAY_POLICY="${2:-}"; shift 2 ;;
    --rootfs) ROOTFS="${2:-}"; shift 2 ;;
    --termux-home) TERMUX_HOME="${2:-}"; shift 2 ;;
    --svdir) SVDIR="${2:-}"; shift 2 ;;
    --mounts) MOUNTS_FILE="${2:-}"; shift 2 ;;
    --proc-dir) PROC_DIR="${2:-}"; shift 2 ;;
    --meminfo) MEMINFO_FILE="${2:-}"; shift 2 ;;
    --data-dir) DATA_DIR="${2:-}"; shift 2 ;;
    --snapshot-root) SNAPSHOT_ROOT="${2:-}"; shift 2 ;;
    --mock-mode) MOCK_MODE=1; shift ;;
    --inject-verify-fail) INJECT_VERIFY_FAIL=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unexpected argument: $1" >&2; usage >&2; exit 64 ;;
  esac
done

case "$LOW_MEMORY_MODE" in
  enable|disable|keep) ;;
  *) echo "ERROR: invalid --low-memory-mode: $LOW_MEMORY_MODE" >&2; exit 64 ;;
esac
case "$CONNECTION_MODE" in
  both|direct|relay) ;;
  *) echo "ERROR: invalid --connection-mode: $CONNECTION_MODE" >&2; exit 64 ;;
esac
case "$RELAY_POLICY" in
  auto|N|Y) ;;
  *) echo "ERROR: invalid --relay-policy: $RELAY_POLICY" >&2; exit 64 ;;
esac
if ! [[ "$DIRECT_PORT" =~ ^[0-9]+$ ]] || (( DIRECT_PORT < 1024 || DIRECT_PORT > 65535 )); then
  echo "ERROR: invalid --direct-port: $DIRECT_PORT (must be 1024..65535)" >&2
  exit 64
fi
if [[ "$DIRECT_PORT" == "21118" ]]; then
  echo "DIRECT_PORT_GUARD=REFUSED port=21118 reason=hbbs_websocket_collision use_default=21128" >&2
  exit 65
fi

if [[ -z "$SNAPSHOT_ROOT" ]]; then
  SNAPSHOT_ROOT="$TERMUX_HOME/.local/state/rustdesk-complete-fix/snapshots"
fi

SERVER_BASE="$TERMUX_HOME/.local/share/broccoli-local-remote"
SERVER_DIR="$SERVER_BASE/server"
STATE_DIR="$SERVER_BASE/state"
HBBS_ENV_FILE="$STATE_DIR/hbbs.env"
HBBS_RUN_FILE="$SVDIR/rustdesk-hbbs/run"
PUB_KEY_FILE="$SERVER_DIR/id_ed25519.pub"

KALI_RD_DIR="$ROOTFS/root/.config/rustdesk"
KALI_RD_TOML="$KALI_RD_DIR/RustDesk.toml"
KALI_RD2_TOML="$KALI_RD_DIR/RustDesk2.toml"
KALI_PROFILE_FILE="$ROOTFS/root/.config/kali-desktop-profile"
KALI_LOW_MEM_MARKER="$ROOTFS/root/.config/rustdesk-low-mem"
KALI_GUI_POLICY_FILE="$ROOTFS/root/.config/rustdesk-spawn-gui"

SUPERVISOR_SCRIPT="$REPO_ROOT/scripts/nethunter-rustdesk-chroot-supervisor.sh"
LOCAL_SERVER_SCRIPT="$REPO_ROOT/scripts/nethunter-rustdesk-local.sh"
HEALTHCHECK_SCRIPT="$REPO_ROOT/scripts/kali-chroot-healthcheck-remediate.sh"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# --- Redaction / leak guard ---
redact_file() {
  python3 - "$1" <<'PY'
import re, sys
text = open(sys.argv[1], "r", encoding="utf-8", errors="replace").read()
uuid_re = re.compile(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")
held = []
def hold(m):
    held.append(m.group(0))
    return "@@UUID%d@@" % (len(held) - 1)
text = uuid_re.sub(hold, text)
text = re.sub(r"""(?i)(\b(?:password|key|enc_id|salt)\s*[=:]\s*['"]?)([^\s'",;]{6,})(['"]?)""", r"\1[REDACTED]\3", text)
text = re.sub(r"\b[A-Za-z0-9+/]{38,}={0,2}\b", "[REDACTED_KEY]", text)
text = re.sub(r"(?<![0-9a-fA-F])\b[1-9][0-9]{8,9}\b(?![0-9a-fA-F])", "[REDACTED_ID]", text)
for i, val in enumerate(held):
    text = text.replace("@@UUID%d@@" % i, val)
sys.stdout.write(text)
PY
}

sha256_file() {
  local f="$1"
  if [[ -f "$f" ]]; then
    sha256sum "$f" | awk '{print $1}'
  else
    printf 'ABSENT'
  fi
}

key_fingerprint16() {
  local raw="$1"
  python3 - "$raw" <<'PY'
import hashlib, sys
val = sys.argv[1].strip()
if not val:
    print("EMPTY")
else:
    print(hashlib.sha256(val.encode("utf-8")).hexdigest()[:16])
PY
}

# --- Root helper ---
ROOT_OK=0
detect_root() {
  ROOT_OK=0
  if [[ "$MOCK_MODE" -eq 1 ]]; then
    ROOT_OK=1
    return 0
  fi
  command -v su >/dev/null 2>&1 || return 0
  if [[ "$(su -M -c 'id -u' 2>/dev/null | tail -n 1)" == "0" ]]; then
    ROOT_OK=1
  fi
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

run_root() {
  if [[ "$MOCK_MODE" -eq 1 ]]; then
    "$@"
    return $?
  fi
  if [[ "$ROOT_OK" -eq 1 ]]; then
    local quoted="" arg
    for arg in "$@"; do
      quoted+="$(posix_quote "$arg") "
    done
    su -M -c "$quoted"
    return $?
  fi
  return 1
}

# --- Read-only Desktop Commander duplicate detector (zero signals, zero kill/pkill/killall) ---
rdc_duplicate_detect_readonly() (
  set -u
  local P="$PROC_DIR"
  local self="$$" pid ppid hops=0 i d c k
  local -a chain=()
  local -A in_chain=() seed=() member=() parent=() kids=()

  ppid_of() {
    local f="$P/$1/status"
    [[ -r "$f" ]] || { printf ''; return 0; }
    awk '/^PPid:/ { print $2; exit }' "$f" 2>/dev/null || printf ''
  }
  comm_of() {
    local f="$P/$1/comm"
    if [[ -r "$f" ]]; then tr -d '\n' < "$f" 2>/dev/null || printf '?'; else printf '?'; fi
  }
  args_of() {
    local f="$P/$1/cmdline" a=""
    if [[ -r "$f" ]]; then a="$(tr '\0' ' ' < "$f" 2>/dev/null || true)"; fi
    a="${a%"${a##*[![:space:]]}"}"
    [[ -n "$a" ]] || a="[$(comm_of "$1")]"
    printf '%s' "$a"
  }
  lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
  is_boundary() {
    local bc ba
    [[ "$1" == "1" ]] && return 0
    bc="$(comm_of "$1")"; ba="$(args_of "$1")"
    case "$bc" in runsvdir|init|systemd|zygote|zygote64|main) return 0 ;; esac
    case "$ba" in *runsvdir*|com.termux|zygote*|*/init) return 0 ;; esac
    return 1
  }
  is_seed() {
    local sc sa
    sc="$(lower "$(comm_of "$1")")"; sa="$(lower "$(args_of "$1")")"
    case "$sc $sa" in *desktop-commander*|*desktop_commander*|*desktopcommander*) return 0 ;; esac
    if [[ "$sc" == "runsv" ]]; then
      case "$sa" in *commander*) return 0 ;; esac
    fi
    return 1
  }
  is_launcher() {
    local lc la
    lc="$(lower "$(comm_of "$1")")"; la="$(lower "$(args_of "$1")")"
    case "$lc" in npm|npm\ *|npm-*) return 0 ;; esac
    case "$la" in "npm "*|"npm"|*/npm\ *|*/npm-cli.js*|"node "*/npm\ *|*/node\ */npm\ *) return 0 ;; esac
    return 1
  }

  for d in "$P"/[0-9]*; do
    pid="${d##*/}"
    [[ "$pid" =~ ^[0-9]+$ && -d "$d" ]] || continue
    ppid="$(ppid_of "$pid")"
    [[ "$ppid" =~ ^[0-9]+$ ]] || ppid=""
    parent["$pid"]="$ppid"
    [[ -n "$ppid" ]] && kids["$ppid"]="${kids[$ppid]:-} $pid"
    is_seed "$pid" && seed["$pid"]=1
  done

  pid="$self"
  while [[ "$pid" =~ ^[0-9]+$ ]] && (( hops < 256 )); do
    chain+=( "$pid" )
    in_chain["$pid"]=1
    (( pid == 1 )) && break
    ppid="${parent[$pid]:-}"
    [[ "$ppid" =~ ^[0-9]+$ && "$ppid" != "$pid" ]] || break
    pid="$ppid"
    hops=$(( hops + 1 ))
  done

  local -a queue=()
  for k in "${!seed[@]}"; do member["$k"]=1; done
  for k in "${!seed[@]}"; do
    pid="${parent[$k]:-}"; hops=0
    while [[ "$pid" =~ ^[0-9]+$ ]] && (( pid > 1 )) && (( hops < 16 )); do
      is_boundary "$pid" && break
      [[ -n "${member[$pid]:-}" ]] && break
      is_launcher "$pid" || break
      member["$pid"]=1
      pid="${parent[$pid]:-}"
      hops=$(( hops + 1 ))
    done
    queue=( "$k" )
    while (( ${#queue[@]} > 0 )); do
      pid="${queue[0]}"; queue=( "${queue[@]:1}" )
      for c in ${kids[$pid]:-}; do
        [[ -n "${member[$c]:-}" ]] && continue
        is_boundary "$c" && continue
        if [[ -n "${seed[$c]:-}" ]] || is_launcher "$c"; then
          member["$c"]=1
          queue+=( "$c" )
        fi
      done
    done
  done

  local -A active_root=()
  for (( i = 0; i < ${#chain[@]}; i++ )); do
    pid="${chain[$i]}"
    is_boundary "$pid" && break
    if [[ -n "${member[$pid]:-}" ]]; then
      ppid="${parent[$pid]:-}"
      if [[ -z "$ppid" || -z "${member[$ppid]:-}" ]]; then
        active_root["$pid"]=1
      fi
    fi
  done

  in_active_tree() {
    local w="$1" h=0
    while [[ "$w" =~ ^[0-9]+$ ]] && (( h < 256 )); do
      [[ -n "${active_root[$w]:-}" ]] && return 0
      (( w <= 1 )) && break
      w="${parent[$w]:-}"
      h=$(( h + 1 ))
    done
    return 1
  }

  local total=0 active=0 dup=0 label
  for pid in $(printf '%s\n' "${!member[@]}" | sort -n); do
    [[ -n "$pid" && -d "$P/$pid" ]] || continue
    total=$(( total + 1 ))
    if [[ -n "${in_chain[$pid]:-}" ]]; then label="ACTIVE_ANCESTOR"
    elif in_active_tree "$pid"; then label="ACTIVE_TREE_DESCENDANT"
    else label="DUPLICATE_CANDIDATE"; fi
    case "$label" in ACTIVE_*) active=$(( active + 1 )) ;; *) dup=$(( dup + 1 )) ;; esac
  done

  echo "RDC_DETECT_MODE=READ_ONLY signals_sent=0"
  echo "RDC_PROCESS_REPORT=total:$total,active:$active,duplicate_candidates:$dup"
)

# --- Phase 1: Preflight & Snapshot ---
phase1_preflight() {
  echo "=== PHASE 1 PREFLIGHT & SNAPSHOT ==="
  echo "REPO_ROOT=$REPO_ROOT"
  echo "MODE=$MODE LOW_MEMORY_MODE=$LOW_MEMORY_MODE CONNECTION_MODE=$CONNECTION_MODE DIRECT_PORT=$DIRECT_PORT RELAY_POLICY=$RELAY_POLICY"
  detect_root
  echo "ROOT_ACCESS=$([[ "$ROOT_OK" -eq 1 ]] && echo YES || echo NO)"

  if [[ -r "$MEMINFO_FILE" ]]; then
    awk '
      $1=="MemTotal:" {print "MemTotal_kB="$2}
      $1=="MemAvailable:" {print "MemAvailable_kB="$2}
      $1=="SwapTotal:" {print "SwapTotal_kB="$2}
      $1=="SwapFree:" {print "SwapFree_kB="$2}
    ' "$MEMINFO_FILE"
  else
    echo "MEMINFO=UNAVAILABLE"
  fi

  if df -Pk "$DATA_DIR" >/dev/null 2>&1; then
    df -Pk "$DATA_DIR" | awk 'NR==2 {print "DATA_AVAIL_KB="$4}'
  else
    echo "DATA_AVAIL_KB=UNAVAILABLE"
  fi
}

SNAPSHOT_DIR=""
create_snapshot() {
  local ts
  ts="$(date +%Y%m%d-%H%M%S)-$$"
  SNAPSHOT_DIR="$SNAPSHOT_ROOT/$ts"
  mkdir -p "$SNAPSHOT_DIR/files"
  chmod 700 "$SNAPSHOT_ROOT" "$SNAPSHOT_DIR" "$SNAPSHOT_DIR/files"

  local -a tracked=(
    "rustdesk2_toml:$KALI_RD2_TOML"
    "hbbs_env:$HBBS_ENV_FILE"
    "hbbs_run:$HBBS_RUN_FILE"
    "kali_profile:$KALI_PROFILE_FILE"
    "kali_low_mem:$KALI_LOW_MEM_MARKER"
    "kali_gui_policy:$KALI_GUI_POLICY_FILE"
  )

  python3 - "$SNAPSHOT_DIR" "${tracked[@]}" <<'PY'
import hashlib, json, os, shutil, sys
snap_dir = sys.argv[1]
items = sys.argv[2:]
manifest = {"files": {}, "deviceidle_added": [], "wakelock_acquired": False}
for item in items:
    key, path = item.split(":", 1)
    if os.path.isfile(path):
        dst = os.path.join(snap_dir, "files", key)
        shutil.copy2(path, dst)
        h = hashlib.sha256(open(dst, "rb").read()).hexdigest()
        manifest["files"][key] = {"path": path, "existed": True, "sha256": h}
    else:
        manifest["files"][key] = {"path": path, "existed": False, "sha256": "ABSENT"}
with open(os.path.join(snap_dir, "manifest.json"), "w", encoding="utf-8") as fh:
    json.dump(manifest, fh, indent=2)
PY

  # Snapshot pre-existing deviceidle whitelist
  if command -v dumpsys >/dev/null 2>&1; then
    run_root dumpsys deviceidle whitelist 2>/dev/null > "$SNAPSHOT_DIR/deviceidle.before" || : > "$SNAPSHOT_DIR/deviceidle.before"
  else
    : > "$SNAPSHOT_DIR/deviceidle.before"
  fi
  ln -sfn "$SNAPSHOT_DIR" "$SNAPSHOT_ROOT/latest"
  echo "SNAPSHOT_CREATED=$SNAPSHOT_DIR"
}

record_snapshot_meta() {
  local key="$1" val="$2"
  [[ -n "$SNAPSHOT_DIR" && -f "$SNAPSHOT_DIR/manifest.json" ]] || return 0
  python3 - "$SNAPSHOT_DIR/manifest.json" "$key" "$val" <<'PY'
import json, sys
path, key, val = sys.argv[1:4]
m = json.load(open(path, "r", encoding="utf-8"))
if key == "deviceidle_added":
    if val not in m["deviceidle_added"]:
        m["deviceidle_added"].append(val)
elif key == "wakelock_acquired":
    m["wakelock_acquired"] = (val == "true")
with open(path, "w", encoding="utf-8") as fh:
    json.dump(m, fh, indent=2)
PY
}

# --- Rollback ---
perform_rollback() {
  local target="$1"
  echo "=== ROLLBACK target=$target ==="
  local snap=""
  if [[ "$target" == "latest" ]]; then
    if [[ -L "$SNAPSHOT_ROOT/latest" || -d "$SNAPSHOT_ROOT/latest" ]]; then
      snap="$(readlink -f "$SNAPSHOT_ROOT/latest" 2>/dev/null || printf '%s' "$SNAPSHOT_ROOT/latest")"
    fi
  else
    snap="$target"
  fi
  if [[ -z "$snap" || ! -f "$snap/manifest.json" ]]; then
    echo "ROLLBACK=FAIL reason=snapshot_not_found target=$target" >&2
    return 1
  fi

  python3 - "$snap" <<'PY'
import json, os, shutil, sys
snap = sys.argv[1]
m = json.load(open(os.path.join(snap, "manifest.json"), "r", encoding="utf-8"))
for key, info in m.get("files", {}).items():
    dst = info["path"]
    if info.get("existed"):
        src = os.path.join(snap, "files", key)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst)
        print(f"ROLLBACK_FILE=RESTORED key={key}")
    else:
        if os.path.exists(dst):
            os.remove(dst)
            print(f"ROLLBACK_FILE=REMOVED key={key}")
        else:
            print(f"ROLLBACK_FILE=ALREADY_ABSENT key={key}")
PY

  # Revert only newly added deviceidle whitelist packages
  local added_pkgs pkg
  added_pkgs="$(python3 - "$snap/manifest.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1], "r", encoding="utf-8"))
for p in m.get("deviceidle_added", []):
    print(p)
PY
)"
  if [[ -n "$added_pkgs" ]] && command -v dumpsys >/dev/null 2>&1; then
    while IFS= read -r pkg; do
      [[ -n "$pkg" ]] || continue
      if run_root dumpsys deviceidle whitelist "-$pkg" >/dev/null 2>&1; then
        echo "ROLLBACK_DEVICEIDLE=REMOVED pkg=$pkg"
      else
        echo "ROLLBACK_DEVICEIDLE=SKIPPED pkg=$pkg"
      fi
    done <<< "$added_pkgs"
  fi

  local wl_flag
  wl_flag="$(python3 - "$snap/manifest.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1], "r", encoding="utf-8"))
print("true" if m.get("wakelock_acquired") else "false")
PY
)"
  if [[ "$wl_flag" == "true" ]] && command -v termux-wake-unlock >/dev/null 2>&1; then
    termux-wake-unlock >/dev/null 2>&1 || true
    echo "ROLLBACK_WAKELOCK=UNLOCKED"
  fi

  echo "ROLLBACK=PASS snapshot=$snap"
}

# --- Phase 2: Android 15 Runtime Hardening & Read-Only RDC Guard ---
phase2_android_runtime() {
  echo "=== PHASE 2 ANDROID RUNTIME & READ-ONLY RDC GUARD ==="

  # 2a. Termux wake-lock
  if command -v termux-wake-lock >/dev/null 2>&1; then
    if [[ "$MODE" == "apply" ]]; then
      if termux-wake-lock >/dev/null 2>&1; then
        record_snapshot_meta "wakelock_acquired" "true"
        echo "TERMUX_WAKELOCK=ACQUIRED"
      else
        echo "TERMUX_WAKELOCK=WARN_FAILED"
      fi
    else
      echo "TERMUX_WAKELOCK=AVAILABLE_DRY_RUN"
    fi
  else
    echo "TERMUX_WAKELOCK=UNAVAILABLE"
  fi

  # 2b. Reversible deviceidle whitelist (+com.termux, +com.carriez.flutter_hbb)
  if command -v dumpsys >/dev/null 2>&1; then
    local wl_now pkg
    wl_now="$(run_root dumpsys deviceidle whitelist 2>/dev/null || true)"
    for pkg in com.termux com.carriez.flutter_hbb; do
      if printf '%s\n' "$wl_now" | grep -Fq "$pkg"; then
        echo "DEVICEIDLE_WHITELIST pkg=$pkg state=ALREADY_PRESENT"
      elif [[ "$MODE" == "apply" ]]; then
        if run_root dumpsys deviceidle whitelist "+$pkg" >/dev/null 2>&1; then
          record_snapshot_meta "deviceidle_added" "$pkg"
          echo "DEVICEIDLE_WHITELIST pkg=$pkg state=ADDED"
        else
          echo "DEVICEIDLE_WHITELIST pkg=$pkg state=UNAVAILABLE"
        fi
      else
        echo "DEVICEIDLE_WHITELIST pkg=$pkg state=WOULD_ADD"
      fi
    done
  else
    echo "DEVICEIDLE_WHITELIST=UNAVAILABLE"
  fi

  # 2c. Strictly read-only cached-apps freezer inspection (never mutates global freezer)
  if command -v device_config >/dev/null 2>&1; then
    local freezer_val
    freezer_val="$(run_root device_config get activity_manager_native_boot use_freezer 2>/dev/null | tail -n 1 || true)"
    echo "FREEZER_CONFIG_READONLY=${freezer_val:-unknown}"
  else
    echo "FREEZER_CONFIG_READONLY=unavailable"
  fi

  # 2d. Strictly read-only Desktop Commander duplicate detector
  rdc_duplicate_detect_readonly
}

# --- Phase 3: Lean Kali X11 & Headless rustdesk --server ---
phase3_kali_low_mem() {
  echo "=== PHASE 3 KALI X11 & HEADLESS RUSTDESK ==="
  local want_profile="" want_gui=""
  case "$LOW_MEMORY_MODE" in
    enable) want_profile="lean"; want_gui="0" ;;
    disable) want_profile="full"; want_gui="1" ;;
    keep) want_profile="keep"; want_gui="keep" ;;
  esac

  if [[ "$want_profile" != "keep" ]]; then
    if [[ "$MODE" == "apply" ]]; then
      mkdir -p "$ROOTFS/root/.config"
      printf '%s\n' "$want_profile" > "$KALI_PROFILE_FILE"
      printf '%s\n' "$want_gui" > "$KALI_GUI_POLICY_FILE"
      if [[ "$want_profile" == "lean" ]]; then
        : > "$KALI_LOW_MEM_MARKER"
      else
        rm -f "$KALI_LOW_MEM_MARKER"
      fi
      echo "KALI_DESKTOP_PROFILE_SET=$want_profile"
      echo "RUSTDESK_SPAWN_GUI_SET=$want_gui"
    else
      echo "KALI_DESKTOP_PROFILE_PLAN=$want_profile"
      echo "RUSTDESK_SPAWN_GUI_PLAN=$want_gui"
    fi
  else
    echo "KALI_DESKTOP_PROFILE_SET=KEEP"
    echo "RUSTDESK_SPAWN_GUI_SET=KEEP"
  fi

  # Verify mount invariants: never mount over Android /dev, never mount tmpfs over live /tmp or /run
  if [[ -r "$MOUNTS_FILE" ]]; then
    if awk -v t="$ROOTFS/dev" '$2 == t {found=1} END {exit found ? 0 : 1}' "$MOUNTS_FILE"; then
      echo "MOUNT_INVARIANT_DEV=WARN_ROOTFS_DEV_BOUND"
    else
      echo "MOUNT_INVARIANT_DEV=SAFE_NO_WHOLE_DEV_BIND"
    fi
    if awk -v t="$ROOTFS/tmp" '$2 == t && $3 == "tmpfs" {found=1} END {exit found ? 0 : 1}' "$MOUNTS_FILE"; then
      echo "MOUNT_INVARIANT_TMP=WARN_TMPFS_OVERLAY"
    else
      echo "MOUNT_INVARIANT_TMP=SAFE_NO_TMPFS_OVERLAY"
    fi
    if awk -v t="$ROOTFS/run" '$2 == t && $3 == "tmpfs" {found=1} END {exit found ? 0 : 1}' "$MOUNTS_FILE"; then
      echo "MOUNT_INVARIANT_RUN=WARN_TMPFS_OVERLAY"
    else
      echo "MOUNT_INVARIANT_RUN=SAFE_NO_TMPFS_OVERLAY"
    fi
  else
    echo "MOUNT_INVARIANTS=MOUNTS_UNAVAILABLE"
  fi
}

# --- Phase 4: Dual Coexistent Local Connection Paths ---
phase4_connection_paths() {
  echo "=== PHASE 4 LOCAL CONNECTION PATHS ==="
  local resolved_relay="$RELAY_POLICY"
  if [[ "$resolved_relay" == "auto" ]]; then
    # With Kali on [::1]:21116 and Android on 127.0.0.1:21116, same_intranet=false -> ALWAYS_USE_RELAY=Y
    resolved_relay="Y"
  fi

  local server_pub="" server_fp="ABSENT"
  if [[ -s "$PUB_KEY_FILE" ]]; then
    server_pub="$(tr -d '\r\n' < "$PUB_KEY_FILE")"
    server_fp="$(key_fingerprint16 "$server_pub")"
  fi
  echo "SERVER_PUB_KEY_FP16=$server_fp"

  if [[ "$MODE" == "apply" ]]; then
    mkdir -p "$KALI_RD_DIR" "$STATE_DIR"
    python3 - "$KALI_RD2_TOML" "$CONNECTION_MODE" "$DIRECT_PORT" "$server_pub" <<'PY'
import os, re, sys

path, conn_mode, direct_port, server_pub = sys.argv[1:5]
lines = []
if os.path.isfile(path):
    lines = open(path, "r", encoding="utf-8", errors="replace").read().splitlines()

updates = {
    "approve-mode": "'password'",
    "verification-method": "'use-permanent-password'",
    "enable-hwcodec": "'N'",
    "av1-test": "'N'",
}
if conn_mode in ("both", "direct"):
    updates["direct-server"] = "'Y'"
    updates["direct-access-port"] = f"'{direct_port}'"
if conn_mode in ("both", "relay"):
    updates["custom-rendezvous-server"] = "'[::1]:21116'"
    updates["relay-server"] = "'127.0.0.1:21117'"
    if server_pub:
        updates["key"] = f"'{server_pub}'"

opt_start = None
opt_end = len(lines)
for idx, line in enumerate(lines):
    s = line.strip()
    if s == "[options]":
        opt_start = idx
        continue
    if opt_start is not None and idx > opt_start and s.startswith("[") and s.endswith("]"):
        opt_end = idx
        break

if opt_start is None:
    if lines and lines[-1].strip() != "":
        lines.append("")
    lines.append("[options]")
    for k, v in updates.items():
        lines.append(f"{k} = {v}")
else:
    section = lines[opt_start + 1 : opt_end]
    seen = set()
    new_section = []
    key_re = re.compile(r"^\s*([A-Za-z0-9_-]+)\s*=")
    for line in section:
        m = key_re.match(line)
        if m and m.group(1) in updates:
            k = m.group(1)
            new_section.append(f"{k} = {updates[k]}")
            seen.add(k)
        else:
            new_section.append(line)
    for k, v in updates.items():
        if k not in seen:
            new_section.append(f"{k} = {v}")
    lines = lines[: opt_start + 1] + new_section + lines[opt_end:]

tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines) + "\n")
os.replace(tmp, path)
PY
    echo "KALI_RUSTDESK2_CONFIG=UPDATED direct_port=$DIRECT_PORT connection_mode=$CONNECTION_MODE"

    printf 'export ALWAYS_USE_RELAY=%s\n' "$resolved_relay" > "$HBBS_ENV_FILE"
    chmod 600 "$HBBS_ENV_FILE"
    echo "HBBS_ENV_UPDATED=ALWAYS_USE_RELAY=$resolved_relay"

    if [[ "$MOCK_MODE" -eq 0 && -x "$LOCAL_SERVER_SCRIPT" && "$ROOT_OK" -eq 1 ]]; then
      run_root sh "$LOCAL_SERVER_SCRIPT" firewall apply || echo "FIREWALL_APPLY=WARN"
    fi
  else
    echo "KALI_RUSTDESK2_CONFIG_PLAN=direct_port=$DIRECT_PORT connection_mode=$CONNECTION_MODE relay_policy=$resolved_relay"
  fi
}

# --- Phase 5: End-to-End Self-Verification ---
phase5_verify() {
  echo "=== PHASE 5 END-TO-END SELF-VERIFICATION ==="
  local rc=0

  if [[ "$INJECT_VERIFY_FAIL" -eq 1 ]]; then
    echo "VERIFY_INJECTED_FAILURE=TRIGGERED"
    return 1
  fi

  local server_pub=""
  [[ -s "$PUB_KEY_FILE" ]] && server_pub="$(tr -d '\r\n' < "$PUB_KEY_FILE")"

  if [[ -f "$KALI_RD2_TOML" ]]; then
    if ! python3 - "$KALI_RD2_TOML" "$CONNECTION_MODE" "$DIRECT_PORT" "$server_pub" <<'PY'
import hashlib, pathlib, sys, tomllib
path, conn_mode, direct_port, server_pub = sys.argv[1:5]
data = tomllib.loads(pathlib.Path(path).read_text(encoding="utf-8"))
opts = data.get("options", {})
rc = 0
def chk(name, got, want):
    global rc
    ok = (str(got) == str(want))
    print(f"VERIFY_{name}={'PASS' if ok else 'FAIL'} got={got}")
    if not ok:
        rc = 1

chk("APPROVE_MODE", opts.get("approve-mode", ""), "password")
chk("VERIFICATION_METHOD", opts.get("verification-method", ""), "use-permanent-password")
chk("HWCODEC", opts.get("enable-hwcodec", ""), "N")
chk("AV1_TEST", opts.get("av1-test", ""), "N")

if conn_mode in ("both", "direct"):
    chk("DIRECT_SERVER", opts.get("direct-server", ""), "Y")
    chk("DIRECT_PORT", opts.get("direct-access-port", ""), direct_port)
if conn_mode in ("both", "relay"):
    chk("RENDEZVOUS", opts.get("custom-rendezvous-server", ""), "[::1]:21116")
    chk("RELAY_SERVER", opts.get("relay-server", ""), "127.0.0.1:21117")
    if server_pub:
        cfg_key = str(opts.get("key", "")).strip()
        fp_srv = hashlib.sha256(server_pub.encode("utf-8")).hexdigest()[:16]
        fp_cfg = hashlib.sha256(cfg_key.encode("utf-8")).hexdigest()[:16] if cfg_key else "EMPTY"
        match = (fp_srv == fp_cfg)
        print(f"VERIFY_KEY_FP16={'PASS' if match else 'FAIL'} fp16={fp_cfg} MATCH_SERVER={'YES' if match else 'NO'}")
        if not match:
            rc = 1
sys.exit(rc)
PY
    then
      rc=1
    fi
  else
    echo "VERIFY_KALI_RD2_TOML=FAIL missing=$KALI_RD2_TOML"
    rc=1
  fi

  if [[ -f "$KALI_RD_TOML" ]]; then
    if python3 - "$KALI_RD_TOML" <<'PY'
import pathlib, sys, tomllib
data = tomllib.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
sys.exit(0 if data.get("password") else 1)
PY
    then
      echo "VERIFY_PERMANENT_PASSWORD=PASS"
    else
      echo "VERIFY_PERMANENT_PASSWORD=FAIL empty"
      rc=1
    fi
  else
    echo "VERIFY_PERMANENT_PASSWORD=WARN_NO_RUSTDESK_TOML"
  fi

  if [[ "$LOW_MEMORY_MODE" == "enable" ]]; then
    if [[ -f "$KALI_PROFILE_FILE" && "$(tr -dc 'a-z' < "$KALI_PROFILE_FILE")" == "lean" ]]; then
      echo "VERIFY_DESKTOP_PROFILE=PASS profile=lean"
    else
      echo "VERIFY_DESKTOP_PROFILE=FAIL expected=lean"
      rc=1
    fi
    if [[ -f "$KALI_GUI_POLICY_FILE" && "$(tr -dc '01' < "$KALI_GUI_POLICY_FILE")" == "0" ]]; then
      echo "VERIFY_HEADLESS_POLICY=PASS spawn_gui=0"
    else
      echo "VERIFY_HEADLESS_POLICY=FAIL expected=0"
      rc=1
    fi
  elif [[ "$LOW_MEMORY_MODE" == "disable" ]]; then
    if [[ -f "$KALI_PROFILE_FILE" && "$(tr -dc 'a-z' < "$KALI_PROFILE_FILE")" == "full" ]]; then
      echo "VERIFY_DESKTOP_PROFILE=PASS profile=full"
    else
      echo "VERIFY_DESKTOP_PROFILE=FAIL expected=full"
      rc=1
    fi
  fi

  if [[ -S "$ROOTFS/tmp/.X11-unix/X1" ]]; then
    echo "VERIFY_X11_SOCKET=PASS"
  else
    echo "VERIFY_X11_SOCKET=MISSING"
    [[ "$MOCK_MODE" -eq 1 ]] && rc=1
  fi
  if [[ -S "$ROOTFS/tmp/RustDesk-0/ipc" ]]; then
    echo "VERIFY_RUSTDESK_IPC=PASS"
  else
    echo "VERIFY_RUSTDESK_IPC=MISSING"
    [[ "$MOCK_MODE" -eq 1 ]] && rc=1
  fi
  if [[ -r "$MOUNTS_FILE" ]]; then
    if awk -v t="$ROOTFS/tmp" '$2 == t && $3 == "tmpfs" {found=1} END {exit found ? 0 : 1}' "$MOUNTS_FILE"; then
      echo "VERIFY_NO_TMP_TMPFS_OVERLAY=FAIL"
      rc=1
    else
      echo "VERIFY_NO_TMP_TMPFS_OVERLAY=PASS"
    fi
    if awk -v t="$ROOTFS/dev" '$2 == t {found=1} END {exit found ? 0 : 1}' "$MOUNTS_FILE"; then
      echo "VERIFY_NO_WHOLE_DEV_BIND=FAIL"
      rc=1
    else
      echo "VERIFY_NO_WHOLE_DEV_BIND=PASS"
    fi
  fi

  if [[ -f "$HBBS_ENV_FILE" ]]; then
    local relay_val
    relay_val="$(sed -n 's/^export ALWAYS_USE_RELAY=//p' "$HBBS_ENV_FILE" | tail -n 1)"
    echo "VERIFY_HBBS_ALWAYS_USE_RELAY=${relay_val:-UNSET}"
  fi

  if [[ "$MOCK_MODE" -eq 0 ]]; then
    local p
    for p in 21116 21117 21118 "$DIRECT_PORT"; do
      if python3 - "$p" <<'PY'
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.settimeout(0.5)
try:
    s.connect(("127.0.0.1", int(sys.argv[1])))
except OSError:
    sys.exit(1)
finally:
    s.close()
PY
      then
        echo "VERIFY_TCP_$p=PASS"
      else
        echo "VERIFY_TCP_$p=NOT_LISTENING"
      fi
    done
  fi

  if [[ "$rc" -eq 0 ]]; then
    echo "COMPLETE_FIX_VERIFY=PASS"
  else
    echo "COMPLETE_FIX_VERIFY=FAIL"
  fi
  return "$rc"
}

run_main() {
  case "$MODE" in
    rollback)
      phase1_preflight
      perform_rollback "$ROLLBACK_TARGET"
      ;;
    dry-run)
      phase1_preflight
      phase2_android_runtime
      phase3_kali_low_mem
      phase4_connection_paths
      echo "DRY_RUN_COMPLETE=PASS mutations=0"
      ;;
    verify-only)
      phase1_preflight
      rdc_duplicate_detect_readonly
      phase5_verify
      ;;
    apply)
      phase1_preflight
      create_snapshot
      phase2_android_runtime
      phase3_kali_low_mem
      phase4_connection_paths
      if ! phase5_verify; then
        echo "AUTO_ROLLBACK=TRIGGERED reason=verification_failed"
        perform_rollback "$SNAPSHOT_DIR" || true
        echo "COMPLETE_FIX_APPLY=FAIL_ROLLED_BACK"
        return 1
      fi
      echo "COMPLETE_FIX_APPLY=PASS snapshot=$SNAPSHOT_DIR"
      ;;
  esac
}

set +e
run_main > "$WORK_DIR/out.log" 2>&1
MAIN_RC=$?
set -e

redact_file "$WORK_DIR/out.log"
exit "$MAIN_RC"
