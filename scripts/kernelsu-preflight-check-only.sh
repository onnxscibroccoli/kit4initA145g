#!/data/data/com.termux/files/usr/bin/bash
# Adapter for full services bootstrap: verify KSU without running module stages.
set -Eeuo pipefail
case "${1:---check-only}" in
  --ensure|--check-only) ;;
  *) echo "Usage: $0 [--ensure|--check-only]" >&2; exit 64 ;;
esac
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export KSU_SKIP_SUI_CHECK=1
exec bash "$SCRIPT_DIR/kernelsu-preflight.sh" --check-only
