#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
RELAY="$HOME/dirtyinit-stable-v2"
REMOTE=/data/local/tmp/rollback-v4-production.sh
STATUS=/data/local/tmp/broccoli-dns/state/v4-rollback.status
"$RELAY" mkdir -p /data/local/tmp/broccoli-dns/firewall /data/local/tmp/broccoli-dns/state
"$RELAY" touch /data/local/tmp/broccoli-dns/firewall/rollback-v4.sh "$REMOTE" "$STATUS"
"$RELAY" cp "$HOME/broccoli-dns/firewall/rollback-v4.sh" /data/local/tmp/broccoli-dns/firewall/rollback-v4.sh
"$RELAY" cp "$HOME/rollback-v4-production.sh" "$REMOTE"
"$RELAY" chmod 755 /data/local/tmp/rollback-v4-production.sh
"$HOME/dexec-safe.sh" --domain netd /system/bin/sh "$REMOTE"
"$RELAY" cat "$STATUS" | tee "$HOME/broccoli-dns/logs/v4-rollback-status.txt"
"$RELAY" grep -F BRCL_DNS4_ROLLED_BACK "$STATUS" >/dev/null
bash "$HOME/broccoli-dns/stop-dnsmasq.sh"
bash "$HOME/broccoli-dns/stop-dnsproxy.sh"
echo "BROCCOLI_DNS_STOP_VERIFIED"
