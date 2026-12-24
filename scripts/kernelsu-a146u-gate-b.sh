#!/system/bin/sh
# Runs as UID 0 in the toolbox domain via the initialized DirtyInit DEXEC relay.
set -eu
KALLSYMS_OUT="${1:?missing kallsyms output path}"
GATE_RC="${2:?missing gate rc path}"
RESTORE_RC="${3:?missing restore rc path}"
ORIG="$(/system/bin/cat /proc/sys/kernel/kptr_restrict)"
restore_kptr() {
  echo "$ORIG" > /proc/sys/kernel/kptr_restrict
  echo "$?" > "$RESTORE_RC"
}
trap restore_kptr EXIT HUP INT TERM
echo 1 > /proc/sys/kernel/kptr_restrict
/system/bin/cat /proc/kallsyms > "$KALLSYMS_OUT"
echo 0 > "$GATE_RC"
