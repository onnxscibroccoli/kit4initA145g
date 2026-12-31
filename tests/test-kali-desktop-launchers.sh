#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
fail(){ echo "FAIL: $*" >&2; exit 1; }
pass(){ echo "PASS: $*"; }
sh -n "$ROOT/scripts/firefox-kali"
sh -n "$ROOT/scripts/ensure-kali-desktop-launchers.sh"
bash -n "$ROOT/scripts/nethunter-rustdesk-start.sh"
bash -n "$ROOT/scripts/krdnh"
pass "launcher and startup shell syntax"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/root/Desktop" "$T/usr/local/bin" "$T/usr/bin" "$T/etc"
: > "$T/root/.Xauthority"
: > "$T/usr/local/bin/firefox-kali"
: > "$T/usr/bin/xfce4-terminal"
cat > "$T/root/Desktop/Firefox-ESR.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Firefox ESR
Exec=/usr/local/bin/firefox-kali %u
TryExec=/usr/local/bin/firefox-kali
Terminal=false
DESKTOP
printf 'kali:x:100000:100000::/home/kali:/usr/bin/zsh\n' > "$T/etc/passwd"
mkdir -p "$T/tmp/kali-firefox-home/profile/cache2" "$T/tmp/kali-firefox-home/profile/startupCache" "$T/tmp/kali-firefox-home/profile/minidumps" "$T/tmp/kali-firefox-home/profile/crashes"
: > "$T/tmp/kali-firefox-home/profile/.startup-incomplete"
: > "$T/tmp/kali-firefox-home/profile/.startup-incomplete.stale-20261227"
: > "$T/tmp/kali-firefox-home/profile/cache2/stale.cache"
: > "$T/tmp/kali-firefox-home/profile/minidumps/stale.dmp"
KALI_LAUNCHER_ROOT="$T" KALI_LAUNCHER_TEST=1 sh "$ROOT/scripts/ensure-kali-desktop-launchers.sh" > "$T/result"
grep -Fq 'KALI_DESKTOP_LAUNCHERS=READY' "$T/result" || fail "helper did not report ready"
grep -Fq 'user_pref("network.manage-offline-status", false);' "$T/tmp/kali-firefox-home/profile/user.js" || fail "Firefox offline-state management must be disabled in PRoot"
grep -Fq 'user_pref("network.online", true);' "$T/tmp/kali-firefox-home/profile/user.js" || fail "Firefox must default online in PRoot"
grep -Fq 'user_pref("network.proxy.type", 0);' "$T/tmp/kali-firefox-home/profile/user.js" || fail "Firefox must use a direct connection in PRoot"
grep -Fq 'user_pref("network.trr.mode", 5);' "$T/tmp/kali-firefox-home/profile/user.js" || fail "Firefox must use the tested system resolver path"
grep -Fq 'user_pref("security.sandbox.content.level", 0);' "$T/tmp/kali-firefox-home/profile/user.js" || fail "Firefox content sandbox compatibility pref missing"
grep -Fq 'user_pref("security.sandbox.rdd.level", 0);' "$T/tmp/kali-firefox-home/profile/user.js" || fail "Firefox RDD sandbox compatibility pref missing"
grep -Fq 'user_pref("security.sandbox.socket.process.level", 0);' "$T/tmp/kali-firefox-home/profile/user.js" || fail "Firefox socket sandbox compatibility pref missing"
grep -Fq 'user_pref("toolkit.startup.recent_crashes", 0);' "$T/tmp/kali-firefox-home/profile/user.js" || fail "stale crash prompt suppression pref missing"
ARCHIVE=$(find "$T/tmp/kali-firefox-home" -maxdepth 1 -type d -name 'recovery-archive-*' | head -1)
[ -n "$ARCHIVE" ] || fail "stale Firefox startup state was not archived"
[ -f "$ARCHIVE/.startup-incomplete" ] || fail "startup marker was not preserved in archive"
[ -f "$ARCHIVE/cache2/stale.cache" ] || fail "stale cache was not preserved in archive"
[ -f "$ARCHIVE/minidumps/stale.dmp" ] || fail "old minidump was not preserved in archive"
for f in "$T/root/Desktop/kali-terminal.desktop" "$T/root/Desktop/android-root-terminal.desktop" "$T/root/.local/share/applications/firefox-esr.desktop"; do
  [ -s "$f" ] || fail "launcher not installed: $f"
done
grep -Fq 'Exec=xfce4-terminal --hold --command="/bin/bash --login"' "$T/root/Desktop/kali-terminal.desktop" || fail "Kali Terminal command regressed"
grep -Fq 'Exec=xfce4-terminal --hold --command=/usr/local/bin/android-root-terminal' "$T/root/Desktop/android-root-terminal.desktop" || fail "Android Root Terminal Exec is not a simple valid launcher command"
[ -x "$T/usr/local/bin/android-root-terminal" ] || fail "Android Root Terminal wrapper was not installed executable"
grep -Fq 'DISU_CTL=/android/data/local/tmp/disu/bin/disu-ctl' "$T/usr/local/bin/android-root-terminal" || fail "Android Root Terminal wrapper does not preflight DISU"
grep -Fq 'allow_all_cli=false' "$T/usr/local/bin/android-root-terminal" || fail "Android Root Terminal wrapper does not require default-deny DISU policy"
grep -Fq 'exec "$DISU_SU" -u 0 -g 0 -c /system/bin/sh' "$T/usr/local/bin/android-root-terminal" || fail "Android Root Terminal wrapper lost the DISU su handoff"
grep -Fq 'runuser -u kali -- /bin/sh -c' "$ROOT/scripts/firefox-kali" || fail "Firefox preflight still tries to exec shell builtin test"
grep -Fq '/usr/bin/nohup' "$ROOT/scripts/firefox-kali" || fail "Firefox launcher nohup path is not deterministic"
grep -Fq 'xdotool search --class firefox-esr' "$ROOT/scripts/firefox-kali" || fail "Firefox launcher cannot find minimized windows"
grep -Fq 'xdotool windowmap' "$ROOT/scripts/firefox-kali" || fail "Firefox launcher does not restore minimized windows"
grep -Fq 'FIREFOX_WINDOW=STARTED' "$ROOT/scripts/firefox-kali" || fail "Firefox launcher does not wait for a browser window"
grep -Fq 'FIREFOX_NETWORK=READY title=Example_Domain' "$ROOT/scripts/firefox-kali" || fail "Firefox launcher does not verify a rendered HTTPS page"
grep -Fq 'xprop -id "$WID" WM_NAME' "$ROOT/scripts/firefox-kali" || fail "Firefox launcher does not inspect the rendered page title"
grep -Fq 'ensure-kali-desktop-launchers.sh' "$ROOT/scripts/nethunter-rustdesk-start.sh" || fail "normal desktop start does not reconcile launchers"
grep -Fq '/usr/local/bin/firefox-kali https://example.com' "$ROOT/scripts/nethunter-rustdesk-start.sh" || fail "normal desktop start does not open Firefox"
grep -Fq 'KALI_FIREFOX_NETWORK=READY' "$ROOT/scripts/nethunter-rustdesk-start.sh" || fail "normal desktop start does not verify Firefox page load"
grep -Fq '"$START_SCRIPT" start || start_rc=$?' "$ROOT/scripts/krdnh" || fail "krdnh skips Firefox reconciliation when desktop is already ready"
grep -Fq 'if [ "$start_rc" -ne 0 ]; then' "$ROOT/scripts/krdnh" || fail "krdnh hides canonical Firefox startup failures"
grep -Fq 'KRDNH_STARTUP_FAILED' "$ROOT/scripts/krdnh" || fail "krdnh summary masks a failed Firefox launch"
grep -Fq 'mount -o remount,mode=620,ptmxmode=666,gid=5' "$ROOT/scripts/krdnh" || fail "krdnh does not repair inherited devpts options"
grep -Fq 'ptmxmode=666' "$ROOT/scripts/krdnh" || fail "krdnh does not verify ptmx mode"
pass "fixture launchers, Firefox preflight, startup integration and devpts repair"
echo ALL_TESTS_PASSED
