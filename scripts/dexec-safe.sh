#!/data/data/com.termux/files/usr/bin/bash
set -u
RELAY="${BROCCOLI_DEXEC_BIN:-$HOME/dirtyinit-stable-v2}"
MAX_TRIES="${BROCCOLI_DEXEC_TRIES:-12}"
DELAY="${BROCCOLI_DEXEC_RETRY_DELAY:-1}"
LOG="${BROCCOLI_DEXEC_LOG:-$HOME/dexec-safe.log}"
DOMAIN=auto
usage(){ echo "Usage: dexec-safe [--domain DOMAIN] [--tries 1..12] [--delay SEC] -- BINARY [ARG...]" >&2; exit 64; }
while [ "$#" -gt 0 ]; do
 case "$1" in
  -d|--domain) [ "$#" -ge 2 ] || usage; DOMAIN="$2"; shift 2 ;;
  --domain=*) DOMAIN="${1#*=}"; shift ;;
  --tries) [ "$#" -ge 2 ] || usage; MAX_TRIES="$2"; shift 2 ;;
  --delay) [ "$#" -ge 2 ] || usage; DELAY="$2"; shift 2 ;;
  --log) [ "$#" -ge 2 ] || usage; LOG="$2"; shift 2 ;;
  --) shift; break ;;
  -*) usage ;;
  *) break ;;
 esac
done
[ "$#" -gt 0 ] || usage
[ -x "$RELAY" ] || { echo "Missing DEXEC binary: $RELAY" >&2; exit 69; }
case "$MAX_TRIES" in ''|*[!0-9]*) usage ;; esac
[ "$MAX_TRIES" -ge 1 ] && [ "$MAX_TRIES" -le 12 ] || usage
case "$DELAY" in ''|*[!0-9]*) usage ;; esac
mkdir -p "$(dirname "$LOG")"; touch "$LOG"
attempt=1
while [ "$attempt" -le "$MAX_TRIES" ]; do
 OUT="$(mktemp "$HOME/.dexec-safe.XXXXXX")" || exit 70
 printf '[%s] attempt=%s/%s domain=%s command=' "$(date -Iseconds)" "$attempt" "$MAX_TRIES" "$DOMAIN" >> "$LOG"
 printf '%q ' "$@" >> "$LOG"; printf '\n' >> "$LOG"
 if [ "$DOMAIN" = auto ]; then "$RELAY" dexec "$@" >"$OUT" 2>&1; else "$RELAY" dexec -d "$DOMAIN" "$@" >"$OUT" 2>&1; fi
 CLIENT_RC=$?
 cat "$OUT"; cat "$OUT" >> "$LOG"
 CHILD_RC="$(sed -n 's/^\[[0-9][0-9]*\] exited \([0-9][0-9]*\)$/\1/p' "$OUT" | tail -n 1)"
 if [ -n "$CHILD_RC" ]; then printf '[%s] VERIFIED child_exit=%s attempt=%s\n' "$(date -Iseconds)" "$CHILD_RC" "$attempt" | tee -a "$LOG"; rm -f "$OUT"; exit "$CHILD_RC"; fi
 SIGNAL="$(sed -n 's/^\[[0-9][0-9]*\] killed by signal \([0-9][0-9]*\)$/\1/p' "$OUT" | tail -n 1)"
 if [ -n "$SIGNAL" ]; then RC=$((128+SIGNAL)); printf '[%s] CHILD_SIGNAL=%s; no retry\n' "$(date -Iseconds)" "$SIGNAL" | tee -a "$LOG"; rm -f "$OUT"; exit "$RC"; fi
 if grep -Fq 'timed out; killed' "$OUT"; then printf '[%s] CHILD_TIMEOUT; no retry\n' "$(date -Iseconds)" | tee -a "$LOG"; rm -f "$OUT"; exit 124; fi
 if grep -Eqi 'execve: (Permission denied|No such file|Exec format error)|command not found|not executable|not a regular file|too many arguments|argv too large|path too long|FATAL: exec context mismatch' "$OUT"; then printf '[%s] PERMANENT_EXEC_ERROR; no retry\n' "$(date -Iseconds)" | tee -a "$LOG"; rm -f "$OUT"; exit 126; fi
 if grep -Eq '^\[[0-9][0-9]*\] /' "$OUT"; then printf '[%s] CHILD_STARTED_WITHOUT_STATUS; no retry\n' "$(date -Iseconds)" | tee -a "$LOG"; rm -f "$OUT"; exit 125; fi
 printf '[%s] PRE_EXEC_FAILURE attempt=%s client_rc=%s\n' "$(date -Iseconds)" "$attempt" "$CLIENT_RC" >> "$LOG"
 rm -f "$OUT"; [ "$attempt" -lt "$MAX_TRIES" ] && sleep "$DELAY"
 attempt=$((attempt+1))
done
printf '[%s] FAILED after %s attempts\n' "$(date -Iseconds)" "$MAX_TRIES" | tee -a "$LOG"
exit 125
