# kit4initA145g baseline alpha — manual integrated init

**Status labels:** current-boot services are `VERIFIED_BY_EXECUTION` from the
2026-12-28 SM-A146U session; the new default dispatch in this commit is
`VERIFIED_BY_TEST` until the updated `~/init` is run on-device. No reboot or
automatic boot restoration is claimed.

## Operator contract

The operator performs the prerequisites manually:

1. Enable Shizuku as required by the SamsungRootKit workflow.
2. Run SamsungRootKit and complete its supported initialization.
3. Launch DirtyInit from Termux and verify its relay is live.
4. In Termux, run `~/init`.

There is **no KSU/DirtyInit auto-reattach hook**, boot receiver, or scheduled
KSU initialization task. The previously installed `~/.termux/boot/20-dirtyinit-watchdog`
launcher was uninstalled; no watcher process remains, and the script's
`--install` mode is disabled (returns 64 without creating a launcher). The
separate `20-overlay-image-backup` and `core-automation` launchers remain
installed, but they do not initialize KernelSU, hosts/DNS, DISU, or Kali. `~/init` is the one
manual post-prerequisite entrypoint.

## Default profile: `integrated`

`init` defaults to `BROCCOLI_INIT_PROFILE=integrated` and performs these stages:

1. Locate and verify a real KernelSU `su -M` provider (UID 0,
   `u:r:ksu:s0`). A Termux `su` shim alone is not accepted as proof.
2. If KSU `su` is not available, verify the already-running DirtyInit relay
   (`uid=0`, `u:r:init:s0`) and invoke the firmware-matched
   `scripts/kernelsu-preflight.sh --ensure` path. The script must then expose a
   working KSU `su -M` provider; otherwise initialization stops before service
   startup.
3. Run `scripts/ksu-services-init.sh`. It verifies KSU root, checks the Sui
   and NeoZygisk disable markers, validates SELinux mode, and invokes the full
   services path through KSU-aware DirtyInit/DEXEC wrappers.
4. Restore/reconcile the existing OverlayFS targets, approved hosts bind,
   Broccoli DNS, DISU broker, and `nh-disu` Kali launcher. Existing healthy
   services are checked rather than needlessly restarted.
5. Keep the LKG safety rule: never copy or fsck the scratch image while it is
   mounted or loop-attached. A live mount defers backup and preserves the
   previous LKG.

The service wrapper re-enters `init` with the internal `full` profile only
after its KSU/root/SELinux gates pass. The user-facing default is not `full`.

## Device profile: approved hosts and ad-block DNS

For the current SM-A146U baseline, the approved hosts candidate is:

`/dev/.overlay/system_bind/etc/hosts`

SHA-256:

`127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`

The file is verified before file-level binding to `/system/etc/hosts`. There is
no silent stock-hosts fallback in the integrated profile. The DNS chain is:

- dnsmasq: `127.0.0.1:5353` (hosts filtering)
- DNS-over-HTTPS proxy: `127.0.0.1:5354` (Google and Cloudflare DoH in parallel over HTTPS/443; certificate verification enabled)
- resolver daemons: Termux UID `10347`
- Kali port-53 listener: DISU-controlled UID `9999`
- PRoot resolver order: `127.0.0.1` first, then `1.1.1.1` and `1.0.0.1` as failover; the approved hosts file remains first in NSS order
- IPv4 redirect: applied in the netd domain

Previously executed tests returned `0.0.0.0` for blocked A records, `::` for
blocked AAAA records, and resolved `example.com` through the encrypted upstream.
IPv6 loopback resolver functionality is verified; transparent interception of
arbitrary external IPv6 DNS is **NOT_PROVEN** and must not be advertised.

For another device, do not copy the SM-A146U hosts hash, overlay image path,
resolver ports, or SELinux assumptions blindly. Review `agent.md`, this runbook,
and the device-specific DNS notes; stage and verify that device's own approved
hosts file and resolver policy first. `BROCCOLI_INIT_PROFILE=ksu-only ~/init`
performs KSU verification only and does not start or rewrite filtering state.
It is not a stock-hosts restore/unmount command.

## SELinux and module safety

The current hosts bind has been verified on this firmware in Permissive mode.
If SELinux is Enforcing, the services wrapper fails closed. An operator who
intentionally accepts the security tradeoff may explicitly run:

```bash
BROCCOLI_SETENFORCE_PERMISSIVE=1 ~/init
```

No silent SELinux mode change is made. Sui and NeoZygisk stay disabled in this
rollback baseline because their runtime caused instability. The integrated
entrypoint does not enable those modules, run Sui probes, or claim Sui/rish is
working. Shizuku is a prerequisite/independent service and is not replaced by
KernelSU.

## Validation

Host-side/unit tests cover integrated default dispatch, KSU check-only fast
path, explicit KSU-only diagnostic mode, Sui-probe suppression, and the absence
of boot-hook logic. Device acceptance after this change is to run `~/init` once
from the already-prepared current boot and verify the KSU root, OverlayFS,
hosts SHA, DNS queries, DISU broker, and Kali attach. No reboot test is part of
this alpha acceptance.
