#!/usr/bin/env bash
# Static + mock BIST for the Kali launchers:
#   scripts/kali-shell, desktop/*, scripts/install-kali-desktop-launchers
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS=0
ok() { PASS=$((PASS + 1)); printf 'ok %s - %s\n' "$PASS" "$1"; }
bad() { printf 'not ok - %s\n' "$1" >&2; exit 1; }

KS="$ROOT/scripts/kali-shell"
INST="$ROOT/scripts/install-kali-desktop-launchers"
KT="$ROOT/desktop/kali-terminal"
RT="$ROOT/desktop/android-root-terminal"

for f in "$KS" "$INST" "$KT" "$RT"; do bash -n "$f" || bad "syntax $f"; done
sh -n "$KT" && sh -n "$RT" && sh -n "$INST" || bad "POSIX sh syntax"
ok "syntax"

if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -S warning "$KS" "$INST" "$KT" "$RT" "$ROOT/tests/kali-launchers-static.sh" || bad "shellcheck"
  ok "shellcheck -S warning"
else
  echo "skip - shellcheck not installed"
fi

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "$ROOT/desktop/kali-terminal.desktop" "$ROOT/desktop/android-root-terminal.desktop" || bad "desktop-file-validate"
  ok "desktop-file-validate"
fi

grep -Fq 'bash "$NH_DISU" "$@"' "$KS" || bad "kali-shell does not invoke nh-disu"
grep -Fq 'check --mode proot' "$KS" || bad "kali-shell does not run the proot preflight"
grep -Fq 'stty "$SAVED_STTY"' "$KS" || bad "kali-shell does not restore stty"
grep -Fq 'trap restore_tty EXIT' "$KS" || bad "kali-shell has no EXIT tty restore"
ok "kali-shell uses nh-disu, preflight, and restores stty"

grep -Fq 'Exec=/usr/bin/xfce4-terminal --disable-server --title=Kali Terminal -x /root/.local/bin/kali-terminal' "$ROOT/desktop/kali-terminal.desktop" || bad "kali desktop exec"
grep -Fq 'Exec=/usr/bin/xfce4-terminal --disable-server --title=Android Root Terminal -x /root/.local/bin/android-root-terminal' "$ROOT/desktop/android-root-terminal.desktop" || bad "root desktop exec"
grep -Fq 'Terminal=false' "$ROOT/desktop/kali-terminal.desktop" || bad "Terminal flag"
grep -Fq 'Icon=utilities-terminal' "$ROOT/desktop/kali-terminal.desktop" || bad "kali icon"
grep -Fq 'Icon=security-high' "$ROOT/desktop/android-root-terminal.desktop" || bad "root icon"
ok "desktop entries target xfce4-terminal and are visually distinct"

grep -Fq 'SU=/android/data/local/tmp/disu/bin/su' "$RT" || bad "root terminal shim path"
grep -Fq 'DISU_FORCE_PTY=1' "$RT" || bad "root terminal PTY request"
grep -Fq '"$SU" -u 0 -g 0' "$RT" || bad "root terminal su invocation"
grep -Fq 'exec /bin/bash --login' "$KT" || bad "kali terminal login shell"
ok "root terminal broker path and Kali login shell"

H="$TMP/home"
R="$TMP/rootfs"
mkdir -p "$H/kit4initA145g/scripts" "$R/bin"
cp "$ROOT/scripts/nh-disu" "$H/kit4initA145g/scripts/nh-disu"
cat > "$H/kit4initA145g/scripts/kit-nethunter" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = check ]; then echo "mock check $*"; exit "${MOCK_CHECK_RC:-0}"; fi
printf '%s\n' "$@" > "$KIT_TEST_CAPTURE"
SH
printf '#!/bin/sh\nexit 0\n' > "$R/bin/bash"
chmod 755 "$H/kit4initA145g/scripts/"* "$R/bin/bash"

HOME="$H" KALI_SHELL_NH_DISU="$H/kit4initA145g/scripts/nh-disu" KIT_NH_ROOTFS="$R" KIT_TEST_CAPTURE="$TMP/args" bash "$KS" /bin/bash -c 'echo hi' 2>"$TMP/err" || { cat "$TMP/err"; bad "kali-shell command mode rc"; }
grep -Fxq 'start' "$TMP/args" || bad "nh-disu did not receive start"
grep -Fxq 'proot' "$TMP/args" || bad "nh-disu did not select proot"
grep -Fxq -- '-c' "$TMP/args" || bad "command args not forwarded"
grep -Fq '[4/4] PRoot preflight' "$TMP/err" || bad "progress steps missing"
ok "kali-shell forwards a command through nh-disu --mode proot with progress"

if HOME="$H" KALI_SHELL_NH_DISU="$H/kit4initA145g/scripts/nh-disu" KIT_NH_ROOTFS="$R" MOCK_CHECK_RC=77 bash "$KS" --check >/dev/null 2>"$TMP/err"; then
  bad "failed preflight was not fail-closed"
fi
grep -Fq 'PRoot preflight failed' "$TMP/err" || bad "preflight failure message"
ok "kali-shell stops when the PRoot preflight fails"

if HOME="$H" KALI_SHELL_NH_DISU="$H/kit4initA145g/scripts/nh-disu" KIT_NH_ROOTFS="$TMP/missing" bash "$KS" --check >/dev/null 2>"$TMP/err"; then
  bad "missing rootfs was not fail-closed"
fi
grep -Fq 'rootfs shell unavailable' "$TMP/err" || bad "missing rootfs message"
ok "kali-shell stops when the Kali rootfs is missing"

if HOME="$H" KALI_SHELL_NH_DISU="$H/kit4initA145g/scripts/nh-disu" KIT_NH_ROOTFS="$R" bash "$KS" </dev/null >/dev/null 2>"$TMP/err"; then
  bad "interactive start without a TTY was accepted"
fi
grep -Fq 'needs a terminal' "$TMP/err" || bad "no-tty message"
ok "kali-shell refuses an interactive shell without a TTY"

if TERMUX_VERSION=1 sh "$KT" </dev/null >/dev/null 2>"$TMP/err"; then bad "kali-terminal ran in Termux"; fi
grep -Fq 'use ~/kali-shell' "$TMP/err" || bad "kali-terminal Termux message"
ok "kali-terminal refuses to run in Termux"

mkdir -p "$TMP/disu/bin"
if ANDROID_ROOT_SU="$TMP/disu/bin/su" DISU_SOCKET="$TMP/disu/su.sock" sh "$RT" </dev/null >/dev/null 2>"$TMP/err"; then
  bad "root terminal ran without the DISU shim"
fi
grep -Fq 'DISU su shim missing' "$TMP/err" || bad "missing shim message"
grep -Fq 'fail-closed' "$TMP/err" || bad "fail-closed message"
printf '#!/bin/sh\necho SHOULD_NOT_RUN\n' > "$TMP/disu/bin/su"; chmod 755 "$TMP/disu/bin/su"
if ANDROID_ROOT_SU="$TMP/disu/bin/su" DISU_SOCKET="$TMP/disu/su.sock" sh "$RT" </dev/null >"$TMP/out" 2>"$TMP/err"; then
  bad "root terminal ran without the DISU socket"
fi
grep -Fq 'DISU broker socket missing' "$TMP/err" || bad "missing socket message"
if grep -Fq SHOULD_NOT_RUN "$TMP/out"; then bad "su was invoked without a socket"; fi
ok "android-root-terminal fails closed without the DISU shim or socket"

RF="$TMP/rf"
mkdir -p "$RF/root" "$RF/usr/bin"
printf '#!/bin/sh\n' > "$RF/usr/bin/xfce4-terminal"; chmod 755 "$RF/usr/bin/xfce4-terminal"
sh "$INST" --rootfs "$RF" >"$TMP/inst1" || bad "installer first run"
for f in .local/bin/kali-terminal .local/bin/android-root-terminal \
         .local/share/applications/kali-terminal.desktop .local/share/applications/android-root-terminal.desktop \
         Desktop/kali-terminal.desktop Desktop/android-root-terminal.desktop \
         .config/xfce4/panel/launcher-1/kali-terminal.desktop; do
  [ -e "$RF/root/$f" ] || bad "installer did not create $f"
done
grep -qx 'TerminalEmulator=xfce4-terminal' "$RF/root/.config/xfce4/helpers.rc" || bad "preferred terminal"
python3 - "$RF/root/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml" <<'PY' || exit 1
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
plugins = list(root.find("property[@name='plugins']"))
launchers = [p for p in plugins if p.get("value") == "launcher"]
assert launchers, "no launcher plugin"
items = [v.get("value") for v in launchers[0].find("property[@name='items']")]
assert items[:2] == ["kali-terminal.desktop", "android-root-terminal.desktop"], items
PY
ok "installer places launchers, desktop icons, preferred terminal, and panel items"

before="$(cd "$RF" && find . -type f ! -path './root/.local/state/*' -exec sha256sum {} + | sort)"
sh "$INST" --rootfs "$RF" >"$TMP/inst2" || bad "installer second run"
after="$(cd "$RF" && find . -type f ! -path './root/.local/state/*' -exec sha256sum {} + | sort)"
[ "$before" = "$after" ] || bad "installer is not idempotent"
grep -Fq 'unchanged' "$TMP/inst2" || bad "second run did not report unchanged"
ok "installer is idempotent"

RF2="$TMP/rf2"
mkdir -p "$RF2/root/.config/xfce4/xfconf/xfce-perchannel-xml" "$RF2/root/.config/xfce4/panel/launcher-13" "$RF2/usr/bin"
cp "$RF/usr/bin/xfce4-terminal" "$RF2/usr/bin/xfce4-terminal"
cat > "$RF2/root/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-panel" version="1.0">
  <property name="panels" type="array">
    <value type="int" value="1"/>
    <value type="int" value="2"/>
    <property name="panel-1" type="empty">
      <property name="plugin-ids" type="array">
        <value type="int" value="1"/>
      </property>
    </property>
    <property name="panel-2" type="empty">
      <property name="plugin-ids" type="array">
        <value type="int" value="11"/>
        <value type="int" value="13"/>
      </property>
    </property>
  </property>
  <property name="plugins" type="empty">
    <property name="plugin-1" type="string" value="applicationsmenu"/>
    <property name="plugin-11" type="string" value="showdesktop"/>
    <property name="plugin-13" type="string" value="launcher">
      <property name="items" type="array">
        <value type="string" value="xfce4-terminal-emulator.desktop"/>
      </property>
    </property>
  </property>
</channel>
XML
printf '[Desktop Entry]\nType=Application\nName=Terminal\nExec=xfce4-terminal\n' > "$RF2/root/.config/xfce4/panel/launcher-13/xfce4-terminal-emulator.desktop"
sh "$INST" --rootfs "$RF2" >/dev/null || bad "installer existing panel"
python3 - "$RF2/root/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml" <<'PY' || exit 1
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
panels = root.find("property[@name='panels']")
p2 = panels.find("property[@name='panel-2']").find("property[@name='plugin-ids']")
assert [v.get("value") for v in p2] == ["13", "11"], [v.get("value") for v in p2]
pl = root.find("property[@name='plugins']").find("property[@name='plugin-13']")
items = [v.get("value") for v in pl.find("property[@name='items']")]
assert items == ["kali-terminal.desktop", "android-root-terminal.desktop", "xfce4-terminal-emulator.desktop"], items
PY
[ -f "$RF2/root/.config/xfce4/panel/launcher-13/xfce4-terminal-emulator.desktop" ] || bad "existing launcher item removed"
grep -q . < <(find "$RF2/root/.local/state/kali-launchers" -name xfce4-panel.xml) || bad "panel xml not backed up"
ok "installer keeps existing panel items, pins Kali Terminal first, and backs up the panel config"

printf 'KALI_LAUNCHERS_STATIC=PASS checks=%s\n' "$PASS"
