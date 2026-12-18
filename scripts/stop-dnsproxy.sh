#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
ROOT="$HOME/broccoli-dns"
PIDFILE="$ROOT/run/dnsproxy.pid"
listener_pid() {
  netstat -anp 2>/dev/null | awk '$4=="127.0.0.1:5354" && $6=="LISTEN" && $7 ~ /dnsproxy/ {split($7,a,"/"); pid=a[1]} END {if (pid != "") print pid}'
}
PID="$(listener_pid)"
if [ -z "$PID" ]; then rm -f "$PIDFILE"; echo "dnsproxy listener absent"; exit 0; fi
kill -TERM "$PID"
for i in $(seq 1 20); do
  if [ -z "$(listener_pid)" ]; then rm -f "$PIDFILE"; echo "dnsproxy stopped pid=$PID"; exit 0; fi
  sleep 0.25
done
echo "dnsproxy did not stop within 5 seconds pid=$PID" >&2
exit 1
