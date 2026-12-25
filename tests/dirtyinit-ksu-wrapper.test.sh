#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/fake-su" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = "-c" ] || exit 64
exec /bin/sh -c "$2"
SH
cat > "$TMP/fake-dirtyinit" <<'SH'
#!/usr/bin/env bash
printf '<%s>\n' "$@"
SH
cat > "$TMP/fake-dexec" <<'SH'
#!/usr/bin/env bash
printf '<%s>\n' "$@"
SH
chmod 755 "$TMP/fake-su" "$TMP/fake-dirtyinit" "$TMP/fake-dexec"
out="$(KSU_SU_BIN="$TMP/fake-su" DIRTYINIT_BIN="$TMP/fake-dirtyinit" bash "$ROOT/scripts/dirtyinit-ksu-wrapper" id "two words" "single'quote")"
grep -Fxq '<id>' <<<"$out"
grep -Fxq '<two words>' <<<"$out"
grep -Fxq "<single'quote>" <<<"$out"
out="$(KSU_SU_BIN="$TMP/fake-su" DEXEC_BIN="$TMP/fake-dexec" bash "$ROOT/scripts/dexec-ksu-wrapper" dexec -d netd /system/bin/sh "two words")"
grep -Fxq '<dexec>' <<<"$out"
grep -Fxq '<netd>' <<<"$out"
grep -Fxq '<two words>' <<<"$out"
echo "DIRTYINIT_KSU_WRAPPER_TEST_PASS: exact argument boundaries preserved through KSU su"
