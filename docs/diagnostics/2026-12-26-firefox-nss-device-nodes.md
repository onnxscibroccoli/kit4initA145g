# Firefox ESR NSS / TLS transport repair — 2026-12-26

## Result

Firefox GUI HTTPS rendering: VERIFIED_BY_EXECUTION. The browser rendered
Google in the existing X11 desktop after the Kali chroot's Android device
nodes were repaired. The existing Firefox profile was preserved and backed up
before changing its two network preferences.

## Root cause

The Kali chroot had an incomplete /dev view:
- /dev/null was a regular file rather than a character device.
- /dev/zero, /dev/random, and /dev/urandom were not available as usable
  character devices.

Firefox emitted rv=804b0033 while creating HTTP socket transports. After
binding the four Android device nodes into the existing chroot, the Firefox
log contained zero occurrences of that error and requests completed with
OnStopRequest status=0. This isolates the failure to the chroot runtime
device view rather than a general cellular route, DNS lookup, CA trust, or
TLS-upstream outage.

## Implemented

- Added scripts/ensure-kali-chroot-devices.sh and the root-only
  scripts/ensure-kali-chroot-devices-root.sh.
- Hooked the helper into scripts/ksu-services-init.sh after KSU root
  verification and before DNS startup. This remains a manual-init path.
- Helper binds only /dev/null, /dev/zero, /dev/random, and /dev/urandom;
  it is idempotent and does not restart services or unmount existing mounts.
- Existing Firefox profile user.js now sets network.proxy.type=0 and
  network.trr.mode=5. This uses the Kali resolver directly and avoids an
  unverified Firefox DoH/proxy path.
- Existing profile backup remains under
  /data/local/tmp/kali/rootfs/tmp/firefox-profile-backup-20261226-0258/.
- NSPR was advanced to the current apt candidate 2:4.41-1; this was not the
  causal fix. Prior shared libraries were preserved under
  /data/local/tmp/kali-firefox-nspr-backup-20261226/.

## DNS isolation assessment

At verification time the Kali /etc/resolv.conf remained on
1.1.1.1 and 1.0.0.1. Firefox DoH is disabled and proxying is disabled.
The Broccoli DNS orchestrator did not complete: its IPv6-hosts integrity gate
rejected generated output hash
425c3e713d5bae19b031bc8639c20c6a23e311a54647ba1824cbf45969a11ff4.
Only the DoT proxy was observed on 127.0.0.1:5354; the Kali listener on
port 53 and dnsmasq on 5353 were not active. The approved hosts source and
firewall rules were not changed to bypass this integrity gate. Firefox does
not depend on this incomplete DNS stack.

## Verification classifications

| Check | Status |
|---|---|
| Four Kali /dev nodes are character devices | VERIFIED_BY_EXECUTION |
| Live helper is idempotent and passes | VERIFIED_BY_EXECUTION |
| Static helper test | VERIFIED_BY_EXECUTION |
| Firefox Google GUI page rendering | VERIFIED_BY_EXECUTION |
| Firefox socket error rv=804b0033 after repair | VERIFIED_BY_EXECUTION (zero occurrences) |
| Firefox HTTP request completion | VERIFIED_BY_EXECUTION (status=0) |
| Kali curl HTTPS to Google/Wikipedia/Cloudflare | Earlier execution evidence; repeat after this change pending |
| Broccoli DNS full stack | NOT_PROVEN; startup stopped by hosts integrity check |
| Cellular-only transport | NOT_PROVEN until default route is independently confirmed |
| Reboot persistence | NOT_PROVEN; manual init hook added, reboot test pending |
| RustDesk service continuity | No RustDesk service was intentionally stopped or restarted |

## Tests

bash ~/kit4initA145g/tests/kali-chroot-device-nodes-static.sh
KSU_SU_BIN=/system/bin/su bash ~/kit4initA145g/scripts/ensure-kali-chroot-devices.sh
