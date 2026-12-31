#!/data/data/com.termux/files/usr/bin/sh
set -eu
ROOT="$(CDPATH= cd "$(dirname "$0")/.." && pwd)"
sh -n "$ROOT/scripts/nethunter-rustdesk-local.sh"
sh -n "$ROOT/scripts/nethunter-rustdesk-install-server.sh"
sh -n "$ROOT/scripts/nethunter-rustdesk-install-client.sh"
sh -n "$ROOT/scripts/nethunter-rustdesk-prepare-proot.sh"
sh -n "$ROOT/scripts/start-kali-dns-listener.sh"
python3 "$ROOT/tests/nethunter-rustdesk-proot-permissions.test.py"
grep -F 'BROCCOLI_RD_LOCAL' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'id_ed25519.pub' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'sv up "$HBBS_SERVICE"' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'sv down "$HBBR_SERVICE"' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'runit supervise sockets did not appear' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
if grep -F 'setsid' "$ROOT/scripts/nethunter-rustdesk-local.sh"; then echo 'Detached-process launcher must not be used' >&2; exit 1; fi
grep -F -- '-k "$PUB"' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'RUSTDESK_SERVER_START=BLOCKED_LOW_MEMORY' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
# Idempotent start must check a healthy running service before applying cold-start resource gates.
status_line="$(grep -nF 'if status >/dev/null 2>&1; then status; return 0; fi' "$ROOT/scripts/nethunter-rustdesk-local.sh" | cut -d: -f1)"
guard_line="$(grep -nF 'resource_guard || exit $?' "$ROOT/scripts/nethunter-rustdesk-local.sh" | cut -d: -f1)"
[ -n "$status_line" ] && [ -n "$guard_line" ] && [ "$status_line" -lt "$guard_line" ] || {
  echo 'START_IDEMPOTENCE_ORDER=FAIL' >&2
  exit 1
}
echo 'START_IDEMPOTENCE_ORDER=PASS'
grep -F '524288' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'RUSTDESK_SERVER_MIN_MEM_AVAILABLE_KB:-262144' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'RUSTDESK_CLIENT_MIN_MEM_AVAILABLE_KB:-262144' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'KSU_SU' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'BROCCOLI_KALI_DNSMASQ_BIN' "$ROOT/scripts/start-kali-dns-listener.sh" >/dev/null
grep -F '2.51' "$ROOT/scripts/start-kali-dns-listener.sh" >/dev/null
grep -F '3d9e5f106b7844a306f6b7041075c47510693b62b3aff3b37d69edb99e5d2520' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'RUSTDESK_CLIENT_INSTALL=BLOCKED_LOW_MEMORY' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'RUSTDESK_CLIENT_INSTALL=BLOCKED_APT_BUSY' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'PROOT_ISCHROOT_MISSING=TEMPORARY_SHIM_CREATED' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'PROOT_ISCHROOT_TEMP_SHIM_REMOVED=PASS' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'KIT_NH_DNS_SERVER=' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F -- '--with-desktop-deps' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'libgdk-pixbuf2.0-bin' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'EXTRA_PACKAGES="xdg-user-dirs"' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'command -v xdg-user-dir' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'test -e' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'pgrep -x "$name"' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'rm -f' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F '/var/lib/dpkg/lock-frontend' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F '/var/lib/dpkg/triggers/Lock' "$ROOT/scripts/nethunter-rustdesk-install-client.sh" >/dev/null
grep -F 'KALI_PROOT_DIRECTORY_GROUP_ACCESS=APPLIED' "$ROOT/scripts/nethunter-rustdesk-prepare-proot.py" >/dev/null
grep -F 'KIT_NH_KSU_SU' "$ROOT/scripts/nethunter-rustdesk-prepare-proot.sh" >/dev/null
grep -F 'KALI_PROOT_ROOTFS_WRITABLE=PASS (KSU/DISU root context)' "$ROOT/scripts/nethunter-rustdesk-prepare-proot.py" >/dev/null
if grep -E 'chown -R|chmod -R' "$ROOT/scripts/nethunter-rustdesk-prepare-proot."*; then
  echo 'Recursive file ownership/mode changes are forbidden' >&2
  exit 1
fi
grep -F '127.0.0.1:21117' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F '6a4ae3c5ca257a4278ded72fd17eb2ca4eeb0356a5425e63a3e7fcb0ec6c155c' "$ROOT/scripts/nethunter-rustdesk-install-server.sh" >/dev/null
# Config filenames may be referenced for protected rootless staging, but
# credentials themselves must never be embedded in scripts. The staged
# identity is shell-owned, mode 0600, beneath a mode-0700 home directory.
if grep -E 'vnc-password|OAuth|token=|BEGIN (OPENSSH )?PRIVATE KEY|key_pair[[:space:]]*=' "$ROOT/scripts/"nethunter-rustdesk-*.sh; then
  echo "Potential literal secret embedded in scripts" >&2
  exit 1
fi
grep -F 'RustDesk.toml' "$ROOT/scripts/nethunter-rustdesk-start.sh" >/dev/null
grep -F 'RustDesk2.toml' "$ROOT/scripts/nethunter-rustdesk-start.sh" >/dev/null
grep -F "chmod 600" "$ROOT/scripts/nethunter-rustdesk-start.sh" >/dev/null
grep -F 'chmod 700' "$ROOT/scripts/nethunter-rustdesk-start.sh" >/dev/null
echo "ROOTLESS_IDENTITY_STAGING=SECURE_MODE_0600_HOME_0700"
echo "NETHUNTER_RUSTDESK_STATIC_TESTS=PASS"

grep -F 'RUSTDESK_ROOTLESS_HANDOFF=TO_ROOTFUL' "$ROOT/scripts/nethunter-rustdesk-start.sh" >/dev/null
grep -F 'ROOTLESS_SESSION=READY' "$ROOT/scripts/nethunter-rustdesk-start.sh" >/dev/null
