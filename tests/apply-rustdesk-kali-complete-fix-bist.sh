#!/usr/bin/env bash
# Comprehensive off-device BIST for scripts/apply-rustdesk-kali-complete-fix.sh
set -Eeuo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/apply-rustdesk-kali-complete-fix.sh"
SUPERVISOR="$ROOT/scripts/nethunter-rustdesk-chroot-supervisor.sh"
REMEDIATE="$ROOT/scripts/kali-chroot-healthcheck-remediate.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 1. Syntax & static hygiene guards
bash -n "$SCRIPT"
bash -n "$SUPERVISOR"
bash -n "$REMEDIATE"
bash -n "$ROOT/scripts/nethunter-rustdesk-local.sh"
bash -n "$ROOT/scripts/stop-nethunter-xfce-session.sh"
bash -n "$ROOT/scripts/install-rustdesk-no-sysv-library.sh"
bash -n "$ROOT/scripts/rollback-rustdesk-stock-library.sh"
sh -n "$ROOT/scripts/nethunter-rustdesk-xstartup.sh"

if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -S warning "$SCRIPT"
  echo "PASS shellcheck"
fi

# Verify read-only RDC detector contains zero kill/pkill/killall
rdc_body="$(awk '/^rdc_duplicate_detect_readonly\(\)/,/^\)$/' "$SCRIPT")"
if printf '%s\n' "$rdc_body" | grep -Eq '(^|[[:space:];|&])(kill|pkill|killall)([[:space:]]|$)'; then
  echo "FAIL: kill/pkill/killall found inside read-only RDC detector" >&2
  exit 1
fi

# Secret / RustDesk ID leak scan on script & BIST
if grep -Eq '([1-9][0-9]{8,9})' "$SCRIPT"; then
  echo "FAIL: potential 9-10 digit RustDesk ID literal found in $SCRIPT" >&2
  exit 1
fi
echo "PASS static_syntax_and_leak_guards"

# --- Setup mock device fixture ---
FIX="$TMP/fix"
ROOTFS="$FIX/rootfs"
THOME="$FIX/termux-home"
SVDIR="$FIX/svdir"
MOCKBIN="$FIX/bin"
SNAPROOT="$FIX/snapshots"
PROC="$FIX/proc"
MOUNTS="$FIX/mounts"
MEMINFO="$FIX/meminfo"

mkdir -p \
  "$ROOTFS/root/.config/rustdesk" \
  "$ROOTFS/tmp/.X11-unix" \
  "$ROOTFS/tmp/RustDesk-0" \
  "$ROOTFS/run/dbus" \
  "$THOME/.local/share/broccoli-local-remote/server" \
  "$THOME/.local/share/broccoli-local-remote/state" \
  "$SVDIR/rustdesk-hbbs" \
  "$MOCKBIN" \
  "$PROC/1" "$PROC/500" "$PROC/600" "$PROC/700" "$PROC/800"

# Create real UNIX sockets so -S checks pass and inode preservation is verifiable
python3 - "$ROOTFS/tmp/.X11-unix/X1" "$ROOTFS/tmp/RustDesk-0/ipc" "$ROOTFS/run/dbus/system_bus_socket" <<'PY'
import socket, sys
for p in sys.argv[1:]:
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.bind(p)
    s.close()
PY

# Mock pub key (44-char base64 dummy, synthetic)
FAKE_PUB="QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVowMTIzNDU="
printf '%s\n' "$FAKE_PUB" > "$THOME/.local/share/broccoli-local-remote/server/id_ed25519.pub"
EXPECTED_FP16="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest()[:16])' "$FAKE_PUB")"

# Pre-run RustDesk.toml (non-empty password) and RustDesk2.toml (pre-existing custom keys to preserve)
cat > "$ROOTFS/root/.config/rustdesk/RustDesk.toml" <<'EOF'
password = 'SyntheticTestPasswordOnly123!'
enc_id = 'SyntheticEncId'
EOF

cat > "$ROOTFS/root/.config/rustdesk/RustDesk2.toml" <<'EOF'
[options]
custom-keep-me = 'preserved'
approve-mode = 'click'
direct-server = 'N'
EOF
cp "$ROOTFS/root/.config/rustdesk/RustDesk2.toml" "$TMP/rd2.before"

cat > "$THOME/.local/share/broccoli-local-remote/state/hbbs.env" <<'EOF'
export ALWAYS_USE_RELAY=N
EOF
cp "$THOME/.local/share/broccoli-local-remote/state/hbbs.env" "$TMP/hbbs.env.before"

cat > "$MOUNTS" <<EOF
proc $ROOTFS/proc proc rw,relatime 0 0
sysfs $ROOTFS/sys sysfs rw,relatime 0 0
EOF

cat > "$MEMINFO" <<'EOF'
MemTotal:        3800000 kB
MemAvailable:    1200000 kB
SwapTotal:       2000000 kB
SwapFree:        1500000 kB
EOF

# Mock /proc with an active-like tree and a duplicate Desktop Commander candidate
printf 'PPid:\t0\n' > "$PROC/1/status"; printf 'init\n' > "$PROC/1/comm"; printf 'init\0' > "$PROC/1/cmdline"
printf 'PPid:\t1\n' > "$PROC/500/status"; printf 'runsv\n' > "$PROC/500/comm"; printf 'runsv\0commander\0' > "$PROC/500/cmdline"
printf 'PPid:\t500\n' > "$PROC/600/status"; printf 'node\n' > "$PROC/600/comm"; printf 'node\0/usr/bin/desktop-commander\0' > "$PROC/600/cmdline"
printf 'PPid:\t1\n' > "$PROC/700/status"; printf 'npm\n' > "$PROC/700/comm"; printf 'npm\0exec\0desktop-commander\0' > "$PROC/700/cmdline"
printf 'PPid:\t700\n' > "$PROC/800/status"; printf 'node\n' > "$PROC/800/comm"; printf 'node\0desktop-commander\0' > "$PROC/800/cmdline"

# Mock dumpsys (stateful deviceidle whitelist) and termux-wake-lock / unlock
WL_STATE="$FIX/deviceidle.state"
printf 'user,com.termux,10347\n' > "$WL_STATE"
WL_LOG="$FIX/wakelock.log"
: > "$WL_LOG"

cat > "$MOCKBIN/dumpsys" <<'MOCK_DS'
#!/usr/bin/env bash
WL_STATE="${MOCK_WL_STATE}"
if [[ "${1:-}" == "deviceidle" && "${2:-}" == "whitelist" ]]; then
  if [[ -z "${3:-}" ]]; then
    cat "$WL_STATE"
    exit 0
  fi
  arg="$3"
  if [[ "$arg" == +* ]]; then
    pkg="${arg#+}"
    grep -Fq "$pkg" "$WL_STATE" || printf 'user,%s,10999\n' "$pkg" >> "$WL_STATE"
    echo "Added: $pkg"
    exit 0
  elif [[ "$arg" == -* ]]; then
    pkg="${arg#-}"
    grep -Fv "$pkg" "$WL_STATE" > "$WL_STATE.tmp" || true
    mv "$WL_STATE.tmp" "$WL_STATE"
    echo "Removed: $pkg"
    exit 0
  fi
fi
exit 0
MOCK_DS
cat > "$MOCKBIN/termux-wake-lock" <<EOF
#!/usr/bin/env bash
echo "LOCK" >> "$WL_LOG"
EOF
cat > "$MOCKBIN/termux-wake-unlock" <<EOF
#!/usr/bin/env bash
echo "UNLOCK" >> "$WL_LOG"
EOF
cat > "$MOCKBIN/device_config" <<'EOF'
#!/usr/bin/env bash
echo "true"
EOF
chmod +x "$MOCKBIN/dumpsys" "$MOCKBIN/termux-wake-lock" "$MOCKBIN/termux-wake-unlock" "$MOCKBIN/device_config"

run_fix() {
  MOCK_WL_STATE="$WL_STATE" PATH="$MOCKBIN:$PATH" bash "$SCRIPT" \
    --rootfs "$ROOTFS" \
    --termux-home "$THOME" \
    --svdir "$SVDIR" \
    --mounts "$MOUNTS" \
    --proc-dir "$PROC" \
    --meminfo "$MEMINFO" \
    --data-dir "$FIX" \
    --snapshot-root "$SNAPROOT" \
    --mock-mode \
    "$@"
}

# 2. Port 21118 collision guard MUST fail safely
set +e
out_21118="$(run_fix --dry-run --direct-port 21118 2>&1)"
rc_21118=$?
set -e
if [[ "$rc_21118" -eq 0 ]] || ! grep -Fq 'DIRECT_PORT_GUARD=REFUSED port=21118' <<<"$out_21118"; then
  echo "FAIL: port 21118 was not rejected (rc=$rc_21118)" >&2
  echo "$out_21118" >&2
  exit 1
fi
echo "PASS port_21118_collision_guard"

# 3. --dry-run makes zero mutations
dry_out="$(run_fix --dry-run)"
grep -Fq 'DRY_RUN_COMPLETE=PASS mutations=0' <<<"$dry_out"
grep -Fq 'RDC_DETECT_MODE=READ_ONLY signals_sent=0' <<<"$dry_out"
diff -u "$TMP/rd2.before" "$ROOTFS/root/.config/rustdesk/RustDesk2.toml"
diff -u "$TMP/hbbs.env.before" "$THOME/.local/share/broccoli-local-remote/state/hbbs.env"
[[ ! -e "$ROOTFS/root/.config/kali-desktop-profile" ]]
! grep -Fq 'com.carriez.flutter_hbb' "$WL_STATE"
echo "PASS dry_run_zero_mutations"

# 4. --apply + mount/socket inode preservation + key fp16 match + leak guard
x11_ino_before="$(stat -c '%i' "$ROOTFS/tmp/.X11-unix/X1")"
ipc_ino_before="$(stat -c '%i' "$ROOTFS/tmp/RustDesk-0/ipc")"

apply1_out="$(run_fix --apply)"
grep -Fq 'COMPLETE_FIX_APPLY=PASS' <<<"$apply1_out"
grep -Fq 'VERIFY_DIRECT_SERVER=PASS got=Y' <<<"$apply1_out"
grep -Fq 'VERIFY_DIRECT_PORT=PASS got=21128' <<<"$apply1_out"
grep -Fq 'VERIFY_RENDEZVOUS=PASS got=[::1]:21116' <<<"$apply1_out"
grep -Fq 'VERIFY_RELAY_SERVER=PASS got=127.0.0.1:21117' <<<"$apply1_out"
grep -Fq "VERIFY_KEY_FP16=PASS fp16=$EXPECTED_FP16 MATCH_SERVER=YES" <<<"$apply1_out"
grep -Fq 'VERIFY_PERMANENT_PASSWORD=PASS' <<<"$apply1_out"
grep -Fq 'VERIFY_DESKTOP_PROFILE=PASS profile=lean' <<<"$apply1_out"
grep -Fq 'VERIFY_HEADLESS_POLICY=PASS spawn_gui=0' <<<"$apply1_out"
grep -Fq 'VERIFY_NO_TMP_TMPFS_OVERLAY=PASS' <<<"$apply1_out"
grep -Fq 'VERIFY_NO_WHOLE_DEV_BIND=PASS' <<<"$apply1_out"
grep -Fq 'RDC_DETECT_MODE=READ_ONLY signals_sent=0' <<<"$apply1_out"
grep -Fq 'VERIFY_HBBS_ALWAYS_USE_RELAY=Y' <<<"$apply1_out"
grep -Fq "custom-keep-me = 'preserved'" "$ROOTFS/root/.config/rustdesk/RustDesk2.toml"
grep -Fq 'com.carriez.flutter_hbb' "$WL_STATE"

# Ensure raw pub key and password never leaked to output
if grep -Fq "$FAKE_PUB" <<<"$apply1_out" || grep -Fq 'SyntheticTestPasswordOnly123!' <<<"$apply1_out"; then
  echo "FAIL: secret/key leaked into stdout!" >&2
  exit 1
fi

# Verify live socket inodes untouched
[[ "$x11_ino_before" == "$(stat -c '%i' "$ROOTFS/tmp/.X11-unix/X1")" ]]
[[ "$ipc_ino_before" == "$(stat -c '%i' "$ROOTFS/tmp/RustDesk-0/ipc")" ]]
echo "PASS apply_config_sockets_and_leak_guard"

# 5. Idempotency: second --apply produces zero config diff & passes --verify-only
cp "$ROOTFS/root/.config/rustdesk/RustDesk2.toml" "$TMP/rd2.after1"
cp "$THOME/.local/share/broccoli-local-remote/state/hbbs.env" "$TMP/hbbs.env.after1"
apply2_out="$(run_fix --apply)"
grep -Fq 'COMPLETE_FIX_APPLY=PASS' <<<"$apply2_out"
diff -u "$TMP/rd2.after1" "$ROOTFS/root/.config/rustdesk/RustDesk2.toml"
diff -u "$TMP/hbbs.env.after1" "$THOME/.local/share/broccoli-local-remote/state/hbbs.env"

verify_out="$(run_fix --verify-only)"
grep -Fq 'COMPLETE_FIX_VERIFY=PASS' <<<"$verify_out"
echo "PASS idempotency_and_verify_only"

# 6. Manual rollback restores pre-run files & removes ONLY newly added deviceidle pkg (keeps com.termux)
first_snap="$(sed -n 's/^SNAPSHOT_CREATED=//p' <<<"$apply1_out" | head -n 1)"
rb_out="$(run_fix --rollback "$first_snap")"
grep -Fq 'ROLLBACK=PASS' <<<"$rb_out"
diff -u "$TMP/rd2.before" "$ROOTFS/root/.config/rustdesk/RustDesk2.toml"
diff -u "$TMP/hbbs.env.before" "$THOME/.local/share/broccoli-local-remote/state/hbbs.env"
[[ ! -e "$ROOTFS/root/.config/kali-desktop-profile" ]]
[[ ! -e "$ROOTFS/root/.config/rustdesk-spawn-gui" ]]
grep -Fq 'com.termux' "$WL_STATE"
! grep -Fq 'com.carriez.flutter_hbb' "$WL_STATE"
grep -Fq 'UNLOCK' "$WL_LOG"
echo "PASS manual_rollback_exact_restore_and_whitelist_delta"

# 7. Auto-rollback on injected verification failure restores exact pre-run state
set +e
fail_out="$(run_fix --apply --inject-verify-fail 2>&1)"
fail_rc=$?
set -e
if [[ "$fail_rc" -eq 0 ]] || ! grep -Fq 'AUTO_ROLLBACK=TRIGGERED' <<<"$fail_out" || ! grep -Fq 'COMPLETE_FIX_APPLY=FAIL_ROLLED_BACK' <<<"$fail_out"; then
  echo "FAIL: auto-rollback did not trigger cleanly (rc=$fail_rc)" >&2
  echo "$fail_out" >&2
  exit 1
fi
diff -u "$TMP/rd2.before" "$ROOTFS/root/.config/rustdesk/RustDesk2.toml"
diff -u "$TMP/hbbs.env.before" "$THOME/.local/share/broccoli-local-remote/state/hbbs.env"
[[ ! -e "$ROOTFS/root/.config/kali-desktop-profile" ]]
grep -Fq 'com.termux' "$WL_STATE"
! grep -Fq 'com.carriez.flutter_hbb' "$WL_STATE"
echo "PASS auto_rollback_on_verification_failure"


# 8. Fake-su on PATH without --mock-mode verifies real su -M -c POSIX quoting
SU_LOG="$FIX/su-calls.log"
: > "$SU_LOG"
cat > "$MOCKBIN/su" <<'MOCK_SU'
#!/usr/bin/env bash
if [[ "${1:-}" == "-M" && "${2:-}" == "-c" ]]; then
  shift 2
  printf '%s\n' "$1" >> "${MOCK_SU_LOG}"
  if [[ "$1" == "id -u" ]]; then echo 0; exit 0; fi
  exec /bin/sh -c "$1"
fi
exit 1
MOCK_SU
chmod +x "$MOCKBIN/su"
fake_su_out="$(MOCK_SU_LOG="$SU_LOG" MOCK_WL_STATE="$WL_STATE" PATH="$MOCKBIN:$PATH" bash "$SCRIPT" \
  --rootfs "$ROOTFS" --termux-home "$THOME" --svdir "$SVDIR" \
  --mounts "$MOUNTS" --proc-dir "$PROC" --meminfo "$MEMINFO" \
  --data-dir "$FIX" --snapshot-root "$SNAPROOT" --dry-run)"
grep -Fq 'ROOT_ACCESS=YES' <<<"$fake_su_out"
grep -Fq 'DRY_RUN_COMPLETE=PASS mutations=0' <<<"$fake_su_out"
grep -Fq 'id -u' "$SU_LOG"
grep -Fq "'device_config' 'get' 'activity_manager_native_boot' 'use_freezer'" "$SU_LOG"
echo "PASS fake_su_without_mock_mode"

echo "APPLY_RUSTDESK_KALI_COMPLETE_FIX_BIST=PASS"
