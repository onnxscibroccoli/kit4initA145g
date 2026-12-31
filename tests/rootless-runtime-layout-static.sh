#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
START=scripts/nethunter-rustdesk-start.sh
HELPER=scripts/nethunter-rustdesk-rootless-supervisor.sh
HBBS=scripts/termux-services/rustdesk-hbbs/run
HBBR=scripts/termux-services/rustdesk-hbbr/run
grep -Fq 'ROOTLESS_BASE="/data/local/tmp/kali/krdnh-rootless-runtime"' "$START"
grep -Fq 'BASE="${KRDNH_ROOTLESS_BASE:-/data/local/tmp/kali/krdnh-rootless-runtime}"' "$HELPER"
grep -Fq 'ROOTLESS_HELPER_SHARED="$ROOTLESS_BASE/supervisor.sh"' "$START"
grep -Fq 'ROOTLESS_GUEST_SHARED="$ROOTLESS_HOME/rootless-guest-run.sh"' "$START"
grep -Fq 'HOME_DIR/rootless-guest-run.sh' "$HELPER"
grep -Fq 'KRDNH_ROOTLESS_SESSION_ID=\$\$' "$HELPER"
grep -Fq 'session_pids()' scripts/nethunter-rustdesk-rootless-guest.sh
grep -Fq 'KRDNH_ROOTLESS_SESSION_ID=$SESSION_ID' scripts/nethunter-rustdesk-rootless-guest.sh
grep -Fq 'SESSION_PGID=' scripts/nethunter-rustdesk-rootless-guest.sh
grep -Fq 'Kill all processes carrying this session token' scripts/nethunter-rustdesk-rootless-guest.sh
grep -Fq 'ROOTLESS_GUEST=STOP_REQUEST_RECEIVED' scripts/nethunter-rustdesk-rootless-guest.sh
grep -Fq 'display_process_running()' scripts/nethunter-rustdesk-rootless-guest.sh
grep -Fq 'same_display_running()' scripts/nethunter-rustdesk-xstartup.sh
grep -Fq 'pgrep -f' scripts/nethunter-rustdesk-xstartup.sh
grep -Fq 'DISPLAY=$DISPLAY' scripts/nethunter-rustdesk-xstartup.sh
grep -Fq 'ROOTLESS_STOP=REQUESTED graceful=yes' "$HELPER"
! grep -Fq 'root_available' "$HBBS"
! grep -Fq 'root_available' "$HBBR"
! grep -Fq 'timeout 2 "$SU_BIN" -M -c' "$HBBS"
! grep -Fq 'timeout 2 "$SU_BIN" -M -c' "$HBBR"
bash -n "$START" "$HELPER"
sh -n "$HBBS" "$HBBR"
echo ROOTLESS_RUNTIME_LAYOUT_STATIC=PASS
