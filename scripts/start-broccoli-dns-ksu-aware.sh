#!/data/data/com.termux/files/usr/bin/bash
# Start resolver daemons as Termux UID; use KSU->DirtyInit only for privileged work.
set -euo pipefail
SERVICE_UID="$(id -u)"
[ "$SERVICE_UID" = "10347" ] || {
  echo "BROCCOLI_DNS_WRONG_SERVICE_UID: resolver startup requires Termux app UID 10347; actual=$SERVICE_UID" >&2
  exit 77
}
export BROCCOLI_DNS_SERVICE_UID="$SERVICE_UID"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HOME/broccoli-dns"
RELAY="${BROCCOLI_DIRTYINIT_BIN:-$SCRIPT_DIR/dirtyinit-ksu-wrapper}"
DEXEC="${BROCCOLI_DEXEC_BIN:-$SCRIPT_DIR/dexec-ksu-wrapper}"
SU_BIN="${KSU_SU_BIN:-$(command -v su)}"
BASH_BIN="${PREFIX:-/data/data/com.termux/files/usr}/bin/bash"
KALI_SCRIPT="$SCRIPT_DIR/start-kali-dns-listener.sh"
STATUS=/data/local/tmp/broccoli-dns/state/v4-production.status
REMOTE=/data/local/tmp/apply-v4-production.sh
[ -x "$RELAY" ] && [ -x "$DEXEC" ] && [ -x "$SU_BIN" ] || {
  echo "KSU-aware DNS relay wrappers are missing" >&2; exit 69;
}
[ -x "$SCRIPT_DIR/start-dnsproxy.sh" ] && [ -x "$SCRIPT_DIR/start-dnsmasq.sh" ] || {
  echo "Broccoli DNS resolver scripts are missing" >&2; exit 69;
}
# start-dnsmasq.sh is the sole resolver orchestrator. It chooses one runit-
# supervised path when available, or starts/verifies DNSProxy then dnsmasq in
# manual mode. Do not pre-start DNSProxy here: that races first-run runit
# installation and could leave an unsupervised duplicate on port 5354.
bash "$SCRIPT_DIR/start-dnsmasq.sh"
# The Kali port-53 listener uses the authorized DISU su shim and DirtyInit.
"$SU_BIN" -c "export HOME=$HOME PREFIX=${PREFIX:-/data/data/com.termux/files/usr} PATH=${PREFIX:-/data/data/com.termux/files/usr}/bin:/system/bin:/system/xbin DISU_ADMIN_UID=10347 DISU_CTL=/data/local/tmp/disu/bin/disu-ctl; exec $BASH_BIN $KALI_SCRIPT"
# Stage and execute the dedicated netd firewall helper through the correct
# privilege domains; no global resolver or firewall flush is performed.
"$RELAY" mkdir -p /data/local/tmp/broccoli-dns/firewall /data/local/tmp/broccoli-dns/state /data/local/tmp/broccoli-dns/logs
"$RELAY" touch /data/local/tmp/broccoli-dns/firewall/apply-v4.sh "$REMOTE" "$STATUS"
"$RELAY" cp "$ROOT/firewall/apply-v4.sh" /data/local/tmp/broccoli-dns/firewall/apply-v4.sh
"$RELAY" cp "$HOME/apply-v4-production.sh" "$REMOTE"
"$RELAY" chmod 755 /data/local/tmp/broccoli-dns/firewall/apply-v4.sh "$REMOTE"
BROCCOLI_DEXEC_BIN="$DEXEC" bash "$HOME/dexec-safe.sh" --domain netd /system/bin/sh "$REMOTE"
"$RELAY" cat "$STATUS" | tee "$ROOT/logs/v4-production-status.txt"
"$RELAY" grep -F BRCL_DNS4_ACTIVE "$STATUS" >/dev/null || {
  echo "IPv4 activation marker missing" >&2; exit 1;
}
echo "BROCCOLI_DNS_START_VERIFIED"
