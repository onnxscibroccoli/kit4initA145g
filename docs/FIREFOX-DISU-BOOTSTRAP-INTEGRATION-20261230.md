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


## Integrated GitHub Actions and artifact verification

Validated on 2026-12-30 for PR #23 head `301b927029d0945eab4c56c5f6fd3a1414c54c24`.

| Workflow | Run | Result |
|---|---:|---|
| DISU native AArch64 + Manager build | `52665315621` (run 301) | SUCCESS — all 18 steps |
| Standalone Manager build/checksum | `52665315634` (run 156) | SUCCESS |
| Kali launcher regression | `52665315562` (run 120) | SUCCESS |
| NetHunter/RustDesk static validation | `52665315580` (run 10) | SUCCESS |
| Android OOM guard tests | `52665315614` (run 77) | SUCCESS |

All five runs were GitHub `pull_request` events on the same integrated branch head `301b927029d0945eab4c56c5f6fd3a1414c54c24`.

The native workflow artifact is `disu-aarch64-manager-9eec4c8b471d2ed4b0352826b1489d54f02dd64c` (artifact ID `18204997958`, artifact archive digest `sha256:8fbda768cc6b389e78abcb0bbf29669359ec1fc70161d714ef2a64188e60d9d1`). It was downloaded and fully checked with `sha256sum -c SHA256SUMS`.

- `BUILD_COMMIT`: `9eec4c8b471d2ed4b0352826b1489d54f02dd64c`.
- The build commit is GitHub's synthetic merge commit for the exact PR #23 head; its parents are PR #22 `d96ee87c4adfca8e3c46b816c6146c0c3007466a` and PR #23 head `301b927029d0945eab4c56c5f6fd3a1414c54c24`.
- Deterministic broker JAR: `aeae9ad1f2424103744605f377e7a6ea2918c0272db614f763c3b71c1bbdbb24`.
- JNI PTY library: `f2bb0e539d65af52e38672151d8a9545745be77df5f6a64fcb1b5259490d5869`.
- `su` shim and `disu_shim`: `c90507b5b53db27415a1fa6e39378defdbe0c4401866fab83e5b50e162e4839b`.
- `disu-ctl`: `cb022f29084f98104a470975e0e36c61e773bead248ec726ff891df8674ab35a`.
- Manager APK: `50cd9d674b3c002fe7ff511d214abbefa32a57a80f2a237d12ac860ce55ba162`.

These are CI/build and artifact-integrity results. They do not constitute a live device broker test. At the last responsive RDC inspection the KSU root command worked, but the DISU broker socket/listener was absent under SELinux Enforcing. Production runtime files, policy grants, SELinux mode, Firefox profile, RustDesk state, and Kali rootfs were not modified by this integration session. The following remain `NOT_PROVEN`: current live broker health, Kali-originated host UID/GID 0 + `u:r:toolbox:s0`, second-run `~/init` idempotency after broker activation, Firefox/RustDesk operation after broker activation, and physical reboot persistence.
