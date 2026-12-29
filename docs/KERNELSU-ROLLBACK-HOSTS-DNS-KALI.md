# KernelSU rollback: approved hosts, ad-block DNS and Kali attach

**Date:** 2026-12-28 (DNS transport hardening update)
**Device:** Samsung Galaxy A14 5G, SM-A146U, Android 15
**Kernel:** 6.6.127-android15-8-abA146USQUKEZJ3-4k
**Status:** current-boot service restoration **VERIFIED_BY_EXECUTION**; post-reboot automatic restoration **NOT_PROVEN**.

## Current verified state

| Component | Result | Evidence |
|---|---|---|
| KernelSU LKM | **VERIFIED_BY_EXECUTION** | kernelsu, ksud samsung-v2.2, KMI android15-6.6; su -M returned UID 0 / u:r:ksu:s0; KSU mount namespace matched PID 1 |
| Sui / NeoZygisk | **DISABLED** | /data/adb/modules/zygisk-sui/disable and /data/adb/modules/zygisksu/disable present; ksud module list reports both enabled=false |
| Overlay scratch | **VERIFIED_BY_EXECUTION** | Read-only e2fsck -fn passed before attach; /dev/.overlay mounted on /dev/block/loop101; /vendor, /system_ext, /product RW |
| Approved hosts bind | **VERIFIED_BY_EXECUTION** | /system/etc/hosts bind-mounted from /dev/.overlay/system_bind/etc/hosts; SHA-256 127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954 |
| IPv6 hosts companion | **VERIFIED_BY_EXECUTION** | 217,912 entries; SHA-256 cfc209c73fc2cba7d93c6f0128334c3fca8062e0cd9922b283d10c139a7f6797 |
| DNS-over-HTTPS proxy | **VERIFIED_BY_EXECUTION** | dnsproxy UID 10347, 127.0.0.1:5354, Google + Cloudflare DoH in parallel over HTTPS/443; TLS certificate verification enabled |
| Local filtering resolver | **VERIFIED_BY_EXECUTION** | dnsmasq UID 10347, 127.0.0.1:5353; config SHA-256 e0895534b348132d17db6a88680f03de5af61fb9ddf3a75f253b24850e5a4445 |
| Kali DNS listener | **VERIFIED_BY_EXECUTION** | dnsmasq UID 9999, port 53; config SHA-256 cd745e8830fafe8a714acdc35e0d26b65189561cc8670eda7916df5c4d36c676 |
| IPv4 netd redirect | **VERIFIED_BY_EXECUTION** | DEXEC ran in u:r:netd:s0; APPLY_EXIT=0; BRCL_DNS4_ACTIVE |
| DNS functional checks | **VERIFIED_BY_EXECUTION** | blocked A=0.0.0.0, blocked AAAA=::, normal example.com lookup succeeded |
| DISU broker | **VERIFIED_BY_EXECUTION** | health gate passed; allow_all_cli=false, 2 grants, admin UID 10347, Manager UID 10416; broker left running |
| Kali PRoot | **VERIFIED_BY_EXECUTION** | Kali GNU/Linux Rolling 2025.4 entered through nh-disu; DNS block and normal lookup passed |
| DISU host-root bridge | **VERIFIED_BY_EXECUTION** | Kali su shim returned UID 0, u:r:toolbox:s0 |

### Security and scope notes

- SELinux is currently **Permissive**. This was explicitly requested for the current repair and was required for the approved file-level hosts bind on this firmware. It is a runtime setting and may revert after reboot. ksu-services-init.sh does **not** change Enforcing to Permissive unless BROCCOLI_SETENFORCE_PERMISSIVE=1 is explicitly supplied.
- The KSU-only ~/init path now uses --check-only when KSU root already exists. It does not call ksud late-load or run a module lifecycle. The services profile also uses a read-only KSU preflight.
- No Sui or NeoZygisk module payload, disable marker, or enablement state was changed.
- The scratch image is mounted. The backup path detects /dev/.overlay before checking/copying the image and defers the LKG snapshot. No live image was copied or fscked; the previous LKG remains preserved.
- /sdcard/overlay_scratch.img is exposed to the init domain through the physical path /data/media/0/overlay_scratch.img. The /sdcard FUSE alias was not traversable from the DirtyInit init domain; using the physical path fixed loop attachment.
- The DNS resolver daemons must run as Termux UID 10347. Starting the entire DNS stack as KSU UID 0 caused the firewall helper's resolver-UID gate to fail. start-broccoli-dns-ksu-aware.sh keeps dnsproxy/dnsmasq at UID 10347, starts the Kali port-53 listener through DISU, and applies the redirect in the netd domain.
- Kali is PRoot, not a direct chroot. Guest UID 0 is emulated; host-root operations are delegated to the authorized DISU su shim. A non-fatal linkerconfig warning was printed during the shim test, but the command succeeded and returned UID 0.
- The IPv4 netd redirect was verified. End-to-end traffic from every third-party Android app UID and system-wide IPv6 interception remain **NOT_PROVEN**. Kali A/AAAA filtering and the configured IPv6 hosts companion were verified.

## Recovery and service attach commands

The repository init is synchronized to ~/init by the services wrapper, preserving the previous copy as ~/init.pre-ksu-hosts-dns-kali-<timestamp>.

### 1. KSU-only health check

~~~bash
bash "$HOME/init"
~~~

This is the safe default after rollback. It verifies the already-active KSU root/LKM and intentionally does not start OverlayFS, hosts, DISU, DNS, Sui or module lifecycle actions.

### 2. Reattach approved services

~~~bash
bash "$HOME/kit4initA145g/scripts/ksu-services-init.sh"
~~~

The wrapper:

1. Verifies KernelSU UID 0 and u:r:ksu:s0.
2. Refuses to proceed if either Sui or NeoZygisk lacks its disable marker.
3. Requires SELinux Permissive. If the operator explicitly authorizes the runtime change, use:

~~~bash
BROCCOLI_SETENFORCE_PERMISSIVE=1 bash "$HOME/kit4initA145g/scripts/ksu-services-init.sh"
~~~

4. Uses the physical scratch-image path /data/media/0/overlay_scratch.img.
5. Runs DirtyInit and DEXEC through KSU-context wrappers while keeping resolver daemons under UID 10347.
6. Runs KSU verification in check-only mode; it does not late-load modules.
7. Verifies hosts, DNS, IPv4 netd redirect and defers LKG backup while the overlay is mounted.

### 3. Enter Kali

~~~bash
install -d -m 700 "$HOME/bin"
install -m 700 "$HOME/kit4initA145g/scripts/nh-disu" "$HOME/bin/nh-disu"
nh-disu
~~~

Run a one-shot check:

~~~bash
nh-disu /bin/bash --noprofile --norc -c 'id; getent ahostsv4 adservice.google.com; getent ahostsv4 example.com; /android/data/local/tmp/disu/bin/su -c "id"'
~~~

The expected blocked IPv4 answer for adservice.google.com is 0.0.0.0; a normal lookup such as example.com must resolve; the DISU shim must return host UID 0.

## Implementation files

- scripts/dirtyinit-ksu-wrapper — invokes the DirtyInit client through the verified KSU su context.
- scripts/dexec-ksu-wrapper — invokes stable-v2 DEXEC through the verified KSU su context.
- scripts/kernelsu-preflight-check-only.sh — adapts the full bootstrap to a read-only KSU verification.
- scripts/start-broccoli-dns-ksu-aware.sh — preserves the resolver UID boundary and runs netd firewall work in its required domain.
- scripts/ksu-services-init.sh — validates rollback state, synchronizes ~/init and ~/bin/nh-disu with backups, then runs the service attach.
- scripts/nh-disu — supported PRoot + DISU Kali entrypoint.

## Reboot acceptance still required

After the next planned reboot, verify the KSU root/LKM first, then run the KSU-only check and services attach commands above. Do not treat the current-boot success as proof that the DirtyInit relay, mounts, hosts bind, DNS listeners, firewall chain or DISU broker survive reboot. These are runtime states and are expected to be re-established.
