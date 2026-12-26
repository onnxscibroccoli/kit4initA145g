#!/usr/bin/env bash
# Mock-filesystem BIST for the guarded librustdesk.so installer.
set -Eeuo pipefail
ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
INSTALL="$ROOT/scripts/install-rustdesk-no-sysv-library.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

STOCK_SHA256="53c70c2e9f470ac4411cf340097e861f145504d7d1f6fe2024579b7bb623dc5c"
PRIOR_SHA256="7a42bad48ebea0e89f8a25c644a8b4ecfe0483b222e9c4af6b4d3c1477b9f3a2"
CANDIDATE_SHA256="31f4374c64328afd6eafe984304701020bb26b92b6e064fe14726dd82e3753a4"
UNKNOWN_SHA256="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
REAL_SHA256SUM="$(command -v sha256sum)"

bash -n "$INSTALL"
grep -Fq "$PRIOR_SHA256" "$INSTALL"
grep -Fq '52001936055' "$INSTALL"
grep -Fq '6e645470c20ab2ec0703b535ac61be78d94b7e82' "$INSTALL"
grep -Fq 'rustdesk-1.5.5-aarch64-no-sysv-shm-fast' "$INSTALL"
grep -Fq 'BLOCKED: installed library differs from both the stock baseline and candidate.' "$INSTALL"

MOCKBIN="$TMP/mockbin"
mkdir -p "$MOCKBIN"

cat > "$MOCKBIN/sha256sum" <<EOF
#!/usr/bin/env bash
set -euo pipefail
real="$REAL_SHA256SUM"
if [[ "\${1:-}" == "-c" ]]; then exec "\$real" "\$@"; fi
for f in "\$@"; do
  [[ -f "\$f" ]] || { echo "sha256sum: \$f: missing" >&2; exit 1; }
  if grep -Fq 'LABEL=STOCK' "\$f"; then h="$STOCK_SHA256"
  elif grep -Fq 'LABEL=PRIOR' "\$f"; then h="$PRIOR_SHA256"
  elif grep -Fq 'LABEL=CANDIDATE' "\$f"; then h="$CANDIDATE_SHA256"
  elif grep -Fq 'LABEL=UNKNOWN' "\$f"; then h="$UNKNOWN_SHA256"
  elif grep -Fq 'LABEL=OTHER' "\$f"; then h="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  else h="\$("\$real" "\$f" | awk '{print \$1}')"
  fi
  printf '%s  %s\n' "\$h" "\$f"
done
EOF

cat > "$MOCKBIN/su" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
while [[ $# -gt 0 ]]; do
  case "$1" in
    -M) shift ;;
    -c) shift; exec bash -c "$1" ;;
    *) shift ;;
  esac
done
exit 64
EOF

cat > "$MOCKBIN/chroot" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
root="$1"; shift
args=()
for a in "$@"; do
  if [[ "$a" == /* && "$a" != /usr/bin/env ]]; then
    args+=("$root$a")
  else
    args+=("$a")
  fi
done
exec "${args[@]}"
EOF

cat > "$MOCKBIN/chown" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

cat > "$MOCKBIN/grep" <<'EOF'
#!/usr/bin/env bash
real=/usr/bin/grep
for a in "$@"; do
  if [[ "$a" =~ ^/proc/[0-9]+/maps$ ]]; then
    echo "/usr/share/rustdesk/lib/librustdesk.so"
    exit 0
  fi
done
exec "$real" "$@"
EOF
chmod 755 "$MOCKBIN"/*

setup() {
  local name="$1" live_label="$2"
  local d="$TMP/$name"
  rm -rf "$d"
  mkdir -p "$d/home/.local/share/rustdesk-backups" \
    "$d/home/kit4initA145g-rustdesk/scripts" \
    "$d/rootfs/usr/share/rustdesk/lib" \
    "$d/rootfs/root" \
    "$d/rootfs/usr/bin" \
    "$d/artifacts"
  printf 'LABEL=%s\nmock library\n' "$live_label" > "$d/rootfs/usr/share/rustdesk/lib/librustdesk.so"
  printf 'LABEL=STOCK\nstock backup\n' > "$d/home/.local/share/rustdesk-backups/librustdesk.so.stock-1.5.5-20261226"
  printf 'LABEL=CANDIDATE\ncandidate library\n' > "$d/artifacts/librustdesk.so"
  cat > "$d/rootfs/usr/bin/readelf" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-h" ]]; then
  echo "  Machine:                           AArch64"
  exit 0
fi
if [[ "${1:-}" == "-Ws" ]]; then
  printf '%s\n' \
    '    1: 00000000     0 FUNC    GLOBAL DEFAULT  UND xcb_get_image' \
    '    2: 00000000     0 FUNC    GLOBAL DEFAULT  UND xcb_get_image_reply' \
    '    3: 00000000     0 FUNC    GLOBAL DEFAULT  UND xcb_get_image_data' \
    '    4: 00000000     0 FUNC    GLOBAL DEFAULT  UND xcb_get_image_data_length'
  exit 0
fi
exit 0
EOF
  cat > "$d/rootfs/usr/bin/ldd" <<'EOF'
#!/usr/bin/env bash
echo "	libxcb.so.1 => /usr/lib/aarch64-linux-gnu/libxcb.so.1"
EOF
  chmod 755 "$d/rootfs/usr/bin/readelf" "$d/rootfs/usr/bin/ldd"
  cat > "$d/home/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-chroot-supervisor.sh" <<EOF
#!/usr/bin/env bash
pidfile="$d/supervisor.pid"
cmd="\${1:-status}"
case "\$cmd" in
  stop) exit 0 ;;
  start)
    pid="\$(cat "\$pidfile" 2>/dev/null || echo 100)"
    echo \$((pid + 1)) > "\$pidfile"
    exit 0
    ;;
  status)
    pid="\$(cat "\$pidfile" 2>/dev/null || echo 100)"
    echo "RUSTDESK_SERVER=RUNNING pid=\$pid"
    echo "RUSTDESK_MAIN_IPC=READY"
    echo "RUSTDESK_GUI=RUNNING"
    echo "RUSTDESK_DISPLAY=READY"
    echo "RUSTDESK_APPINDICATOR=READY"
    exit 0
    ;;
esac
EOF
  chmod 755 "$d/home/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-chroot-supervisor.sh"
  echo 100 > "$d/supervisor.pid"
  printf '%s\n' "$d"
}

run_install() {
  local d="$1"
  PATH="$MOCKBIN:$PATH" \
  HOME_TERMUX="$d/home" \
  RUSTDESK_ROOTFS="$d/rootfs" \
  ALLOW_RUSTDESK_LIBRARY_REPLACE=YES \
    bash "$INSTALL" "$d/artifacts/librustdesk.so" "$CANDIDATE_SHA256"
}

d="$(setup stock STOCK)"
stock_before="$("$REAL_SHA256SUM" "$d/home/.local/share/rustdesk-backups/librustdesk.so.stock-1.5.5-20261226")"
set +e
run_install "$d" > "$TMP/stock.out" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'RUSTDESK_LIBRARY_INSTALL=PASS' "$TMP/stock.out"; then
  echo "FAIL stock rc=$rc" >&2; cat "$TMP/stock.out" >&2; exit 1
fi
grep -Fq 'LABEL=CANDIDATE' "$d/rootfs/usr/share/rustdesk/lib/librustdesk.so"
stock_after="$("$REAL_SHA256SUM" "$d/home/.local/share/rustdesk-backups/librustdesk.so.stock-1.5.5-20261226")"
[[ "$stock_before" == "$stock_after" ]]
echo "PASS stock_swap"

d="$(setup prior PRIOR)"
stock_before="$("$REAL_SHA256SUM" "$d/home/.local/share/rustdesk-backups/librustdesk.so.stock-1.5.5-20261226")"
set +e
run_install "$d" > "$TMP/prior.out" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'RUSTDESK_LIBRARY_INSTALL=PASS' "$TMP/prior.out"; then
  echo "FAIL prior rc=$rc" >&2; cat "$TMP/prior.out" >&2; exit 1
fi
grep -Fq "RECOGNIZED_PRIOR_PATCHED_SHA256=$PRIOR_SHA256" "$TMP/prior.out"
prior_copy="$d/home/.local/share/rustdesk-backups/librustdesk.so.bak.$PRIOR_SHA256"
grep -Fq "PRIOR_PATCHED_ROLLBACK_COPY=$prior_copy" "$TMP/prior.out"
grep -Fq 'LABEL=PRIOR' "$prior_copy"
grep -Fq 'LABEL=CANDIDATE' "$d/rootfs/usr/share/rustdesk/lib/librustdesk.so"
stock_after="$("$REAL_SHA256SUM" "$d/home/.local/share/rustdesk-backups/librustdesk.so.stock-1.5.5-20261226")"
[[ "$stock_before" == "$stock_after" ]]
grep -Fq 'LABEL=STOCK' "$d/home/.local/share/rustdesk-backups/librustdesk.so.stock-1.5.5-20261226"
echo "PASS prior_patched_upgrade"

d="$(setup prior_keep PRIOR)"
prior_copy="$d/home/.local/share/rustdesk-backups/librustdesk.so.bak.$PRIOR_SHA256"
printf 'LABEL=PRIOR\nexisting rollback\n' > "$prior_copy"
keep_before="$("$REAL_SHA256SUM" "$prior_copy")"
set +e
run_install "$d" > "$TMP/prior_keep.out" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'PRIOR_PATCHED_ROLLBACK_COPY=KEPT' "$TMP/prior_keep.out"; then
  echo "FAIL prior_keep rc=$rc" >&2; cat "$TMP/prior_keep.out" >&2; exit 1
fi
[[ "$keep_before" == "$("$REAL_SHA256SUM" "$prior_copy")" ]]
echo "PASS prior_rollback_kept"

d="$(setup prior_conflict PRIOR)"
prior_copy="$d/home/.local/share/rustdesk-backups/librustdesk.so.bak.$PRIOR_SHA256"
printf 'LABEL=OTHER\nconflicting rollback\n' > "$prior_copy"
set +e
run_install "$d" > "$TMP/prior_conflict.out" 2>&1
rc=$?
set -e
if [[ "$rc" -eq 0 ]]; then
  echo "FAIL prior_conflict succeeded" >&2; cat "$TMP/prior_conflict.out" >&2; exit 1
fi
grep -Fq 'LABEL=PRIOR' "$d/rootfs/usr/share/rustdesk/lib/librustdesk.so"
grep -Fq 'LABEL=OTHER' "$prior_copy"
echo "PASS prior_rollback_conflict rc=$rc"

d="$(setup unknown UNKNOWN)"
set +e
run_install "$d" > "$TMP/unknown.out" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 24 ]]; then
  echo "FAIL unknown rc=$rc" >&2; cat "$TMP/unknown.out" >&2; exit 1
fi
grep -Fq 'LABEL=UNKNOWN' "$d/rootfs/usr/share/rustdesk/lib/librustdesk.so"
echo "PASS unknown_fail_closed rc=$rc"

d="$(setup already CANDIDATE)"
set +e
run_install "$d" > "$TMP/already.out" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'RUSTDESK_LIBRARY_ALREADY_INSTALLED=YES' "$TMP/already.out"; then
  echo "FAIL already rc=$rc" >&2; cat "$TMP/already.out" >&2; exit 1
fi
grep -Fq 'LABEL=CANDIDATE' "$d/rootfs/usr/share/rustdesk/lib/librustdesk.so"
echo "PASS already_installed"

echo "RUSTDESK_LIBRARY_INSTALL_GUARD_MOCK=PASS"
