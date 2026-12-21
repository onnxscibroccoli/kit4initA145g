#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
ROOT="$HOME/broccoli-dns"
RELAY="$HOME/dirtyinit-stable-v2"
STATUS=/data/local/tmp/broccoli-dns/state/v4-production.status
REMOTE=/data/local/tmp/apply-v4-production.sh
bash "$ROOT/start-dnsproxy.sh"
bash "$ROOT/start-dnsmasq.sh"
bash "$HOME/kit4initA145g/scripts/start-kali-dns-listener.sh"
"$RELAY" mkdir -p /data/local/tmp/broccoli-dns/firewall /data/local/tmp/broccoli-dns/state /data/local/tmp/broccoli-dns/logs
"$RELAY" touch /data/local/tmp/broccoli-dns/firewall/apply-v4.sh "$REMOTE" "$STATUS"
"$RELAY" cp "$ROOT/firewall/apply-v4.sh" /data/local/tmp/broccoli-dns/firewall/apply-v4.sh
"$RELAY" cp "$HOME/apply-v4-production.sh" "$REMOTE"
"$RELAY" chmod 755 /data/local/tmp/broccoli-dns/firewall/apply-v4.sh "$REMOTE"
"$HOME/dexec-safe.sh" --domain netd /system/bin/sh "$REMOTE"
"$RELAY" cat "$STATUS" | tee "$ROOT/logs/v4-production-status.txt"
"$RELAY" grep -F BRCL_DNS4_ACTIVE "$STATUS" >/dev/null || { echo "IPv4 activation marker missing" >&2; exit 1; }
echo "BROCCOLI_DNS_START_VERIFIED"
