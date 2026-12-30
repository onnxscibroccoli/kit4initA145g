# Firefox + RustDesk + DISU bootstrap integration — 2026-12-30

## Purpose

This branch integrates the existing Firefox/RustDesk desktop stack (PR #22) with the existing DISU host-root bridge and NetHunter/boot recovery changes (PR #21). The DISU bridge is not a new implementation: historical on-device records prove that Kali's `su -c 'id; id -Z'` returned real Android UID/GID 0 in `u:r:toolbox:s0`. PRoot UID 0 by itself is not accepted as proof.

## Source and merge provenance

- Firefox/RustDesk parent: PR #22, commit `d96ee87c4adfca8e3c46b816c6146c0c3007466a`.
- DISU/NetHunter parent: PR #21, commit `419f35394e14158571b2bbfbe5cd0df891f4ab60`.
- Common merge base: `759f84d85cb74111bb8ad377d2ea6fd6cf595a22`.
- The integration commit retains both source histories as parents.
- 50 paths changed on the DISU branch and 74 on the Firefox/RustDesk branch from the common base; four overlapping paths were reconciled explicitly: README, runit installer, NetHunter wrapper and dnsmasq launcher.
- README sections from both lines of work are retained. The NetHunter wrapper uses a clean three-way merge. The runit installer uses the certificate-verified Google/Cloudflare DoH implementation.
- The dnsmasq launcher preserves PR #21's process-owner, executable, argv, boot-ID and stale-PID checks while retaining PR #22's runit authorization on manual init. The KSU-aware wrapper now calls only `start-dnsmasq.sh`; that script owns the runit/manual choice and starts DNSProxy itself only on the manual path, preventing a duplicate proxy race. Runit services remain gated by the current kernel boot ID; no Android boot receiver or Termux:Boot hook is added.

## Preserved Firefox/RustDesk invariants

The Firefox PR's canonical sequence remains `~/init` then `~/krdnh` (or the explicit `~/initrdknh` operator entrypoint). The Firefox profile, Xauthority, X11 session, RustDesk keys, rendezvous/relay, Kali rootfs and PRoot desktop are not rewritten by the DISU helper. Firefox's live Google/Example Domain rendering and existing RustDesk desktop/peer state remain the acceptance baseline. A post-DISU-start `~/krdnh` retest is required.

## DISU/security invariants

- Reuse the installed DISU bridge and current broker/control protocol; do not build a second root transport.
- Preserve `allow_all_cli=false`, manager identity and all existing grants.
- Keep SELinux Enforcing by default; no silent setenforce or bypass.
- Do not reset or replace Kali rootfs, Firefox profile, RustDesk library, approved hosts source or KSU modules.
- Reclaim a stale broker socket/PID only when listener/process evidence proves it stale. Unknown/live process identity fails closed.

## Verification matrix

| Check | Current state |
|---|---|
| Historical real host UID/GID 0 in toolbox context | VERIFIED_BY_EXECUTION (historical device records) |
| Current KernelSU `su -M` host UID/GID 0 | VERIFIED_BY_EXECUTION |
| PR #21 native DISU/DNS regressions at source head | earlier source-head run passed all 18 steps; current source-head runs queued |
| PR #21 launcher regression | VERIFIED_BY_EXECUTION |
| PR #22 Firefox/RustDesk static checks | VERIFIED_BY_EXECUTION |
| Current live DISU socket/broker | NOT_PROVEN; last inspection found no listener |
| Kali-originated live `su -c 'id; id -Z'` after recovery | NOT_PROVEN |
| Second `~/init` idempotency after broker start | NOT_PROVEN |
| Firefox/RustDesk after live broker recovery | NOT_PROVEN |
| Physical reboot persistence of integrated stack | NOT_PROVEN |

No production runtime files were replaced during branch integration. Deployment remains gated on green CI for this exact commit, a manifest-verified Actions artifact, responsive RDC, live host UID/GID/context acceptance, and Firefox/RustDesk coexistence retest.
