#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
HOME_TEST="$TMP/home"
ROOTFS="$TMP/rootfs"
mkdir -p "$HOME_TEST/kit4initA145g/scripts" "$ROOTFS/bin"
cat > "$HOME_TEST/kit4initA145g/scripts/kit-nethunter" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$KIT_TEST_CAPTURE"
SH
printf '#!/bin/sh\nexit 0\n' > "$ROOTFS/bin/bash"
chmod 755 "$HOME_TEST/kit4initA145g/scripts/kit-nethunter" "$ROOTFS/bin/bash"
export HOME="$HOME_TEST" KIT_NH_ROOTFS="$ROOTFS" KIT_TEST_CAPTURE="$TMP/args"
bash "$ROOT/scripts/nh-disu" /bin/bash --noprofile --norc -c 'echo test'
grep -Fxq 'start' "$KIT_TEST_CAPTURE"
grep -Fxq -- '--mode' "$KIT_TEST_CAPTURE"
grep -Fxq 'proot' "$KIT_TEST_CAPTURE"
grep -Fxq -- '--' "$KIT_TEST_CAPTURE"
grep -Fxq '/bin/bash' "$KIT_TEST_CAPTURE"
if grep -Fxq -- '--execute' "$KIT_TEST_CAPTURE"; then
  echo "obsolete unsupported --execute flag was passed" >&2
  exit 1
fi
# No-argument invocation must open a login shell rather than passing an empty
# command to the PRoot wrapper.
bash "$ROOT/scripts/nh-disu"
grep -Fxq 'start' "$KIT_TEST_CAPTURE"
grep -Fxq '/bin/bash' "$KIT_TEST_CAPTURE"
grep -Fxq -- '--login' "$KIT_TEST_CAPTURE"
echo "NH_DISU_WRAPPER_TEST_PASS: supported PRoot entrypoint, rootfs override, and default login shell"
