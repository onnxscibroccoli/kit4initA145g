# Kali / DISU regression analysis — 2026-12-29

## Status and evidence labels

- Historical hybrid-root launch: SOURCE_DOCUMENTED + VERIFIED_BY_EXECUTION in the 2026-12-20 device record.
- Source regressions identified and corrected on this branch: SOURCE_DOCUMENTED.
- New static regression tests: VERIFIED_BY_EXECUTION only when the workflow run reports success.
- Current live broker recovery and Kali/XFCE launch: NOT_PROVEN until RDC completes the device checks described below.

## Historical working implementation

Commit 644973436f9f01a8d7d0b42830d6047aab77feb6 contains the implemented PRoot + DISU bridge and its nh-disu entrypoint. The separate device probe recorded in commit 051a5f7608083b83d8bc18a0633f65ff5113ce02 documents the live UID-0 result: the existing Kali 2025.4 PRoot guest had emulated UID 0, the Android-bound DISU shim was present, and su -c id returned UID 0 in u:r:toolbox:s0. The probe also recorded allow_all_cli=false and the existing Termux UID grant; it explicitly states that no new grant was added.

Commit 644973436f9f01a8d7d0b42830d6047aab77feb6 records the working SM-A146U hybrid-root Kali implementation.

The supported path was:

    Termux
      └─ nh-disu
           └─ kit-nethunter start --mode disu-proot --execute
                └─ PRoot runs as Termux UID; guest UID 0 is emulated
                     └─ /android exposes Android filesystem
                          └─ /android/data/local/tmp/disu/bin/su
                               └─ authenticated DISU broker

The recorded device acceptance was:
- id inside Kali returned guest/emulated UID 0.
- command -v su resolved to /android/data/local/tmp/disu/bin/su.
- su -c id returned actual Android UID 0 in SELinux context u:r:toolbox:s0.

This is a PRoot hybrid-root bridge, not a true chroot and not unrestricted kernel capabilities in the PRoot process. The PRoot process stays under Termux; privileged host operations are explicitly brokered by DISU. The working PRoot invocation also unsets Termux LD_PRELOAD and uses the pinned Termux-private libtalloc.so.2 copy.

## Regression 1 — KSU service wrapper replaced the manual DirtyInit relay

The baseline-alpha service-wrapper change introduced in commit 58becca2a6d3d0b80776e641862352e2ae44eabe routed both BROCCOLI_DIRTYINIT_BIN and BROCCOLI_DEXEC_BIN through dirtyinit-ksu-wrapper and dexec-ksu-wrapper.

Those wrappers execute their command via KernelSU su -c, which changes the caller security domain. That conflicts with the established broker-start contract: scripts/disu-broker-start requires a live DirtyInit relay that reports both uid=0(root) and context=u:r:init:s0, and uses the separate stable DEXEC client to stage/start the broker in toolbox. KernelSU root verification is a separate gate; KSU context is not interchangeable with the init-domain relay.

The corrected scripts/ksu-services-init.sh therefore:
1. Retains the KernelSU su -M UID-0 / u:r:ksu:s0 check.
2. Retains the Sui/NeoZygisk disabled-marker and explicit SELinux policy gates.
3. Separately verifies the manually initialized $HOME/dirtyinit relay returns UID 0 and u:r:init:s0.
4. Passes the original DirtyInit and stable DEXEC binaries to ~/init, rather than replacing them with KSU-domain wrappers.
5. Fails closed with a specific message when the manual relay is absent or in the wrong context.

This preserves default-deny policy, SO_PEERCRED authorization, broker health checks, pinned artifact verification and duplicate-process protections. It does not start a new broker through KSU context or relax grants.

## Regression 2 — host-side rootfs bash preflight

The newer scripts/nh-disu and scripts/termux-kali-shell added a host-side test for executable $ROOTFS/bin/bash. That check can fail from the unprivileged Termux context even when the established PRoot launch path can resolve the guest rootfs. It was also unnecessarily bash-specific; the central kit-nethunter preflight already validates the rootfs and supports a shell fallback.

The corrected wrappers now check only their own entrypoint / rootfs directory, then delegate rootfs validation and default shell selection to kit-nethunter. The central preflight checks that a /bin/bash or /bin/sh entry exists; it does not require the shell's execute bit to be visible to unprivileged Termux. With no explicit command, it selects Bash when present and otherwise Sh, and PRoot performs the actual guest exec. nh-disu uses the current kit-nethunter --mode disu-proot contract (the historical implementation passed --execute to an earlier CLI revision). Kali Terminal's XFCE desktop entry opens /bin/bash --login inside the already-running Kali guest; it does not invoke Termux or nest a second PRoot.

## Broker error interpretation

A missing Unix-domain socket at /data/local/tmp/disu/su.sock means the client has no broker endpoint to connect to. An attempted connection to a non-listening local endpoint commonly surfaces as connection refused (for example, errno 111). That is consistent with the RDC observation that the socket was absent; it is not evidence that the su shim itself is missing or corrupt.

The safe recovery path is the existing idempotent scripts/disu-broker-start from ~/init, after SamsungRootKit and manual DirtyInit initialization. It leaves a healthy broker untouched. For an absent broker, it requires the init-domain relay, proves there is no broker process, safely assesses stale endpoint state, verifies pinned JAR/JNI hashes and stages the daemon launcher before calling stable DEXEC. Ambiguous socket/PID/process state remains fail-closed. Do not manually unlink the socket, kill a broker, relax allow_all_cli, or create a new UID grant as a shortcut.

## Device state observed by RDC on 2026-12-29

The Termux-side read-only probes found:
- /data/local/tmp/kali/bin/proot present and executable.
- /data/local/tmp/disu/bin/su present and executable.
- /data/local/tmp/disu/su.sock absent/unreadable from the Termux caller.
- /data/local/tmp/kali/rootfs directory present.
- Access to rootfs/bin and its bash/sh entries was denied from the unprivileged Termux caller.
- No active PRoot or XFCE process was observed in that probe.

These observations do not prove the rootfs entries are actually missing. They require a privileged read-only stat/list from the established KSU/DirtyInit context. Do not chmod/chown the rootfs or alter SELinux solely because an unprivileged Termux listing was denied.

## Acceptance sequence

After the RDC command channel is responsive:

1. Verify KSU independently: su -M -c 'id; id -Z' → UID 0 / u:r:ksu:s0.
2. Verify manual relay: ~/dirtyinit id → UID 0 / u:r:init:s0.
3. Run the canonical ~/init; inspect its broker reconciliation output. It must not substitute KSU for the init-domain relay.
4. Verify broker status: DISU_SOCKET=/data/local/tmp/disu/su.sock disu-ctl status; require the expected admin UID and allow_all_cli=false.
5. Verify the proven bridge from Kali: id, command -v su, then su -c 'id; id -Z'. Expected privileged result is real UID 0 / u:r:toolbox:s0.
6. Verify the Kali Terminal desktop entry opens a login shell in the existing guest. Verify Android Root Terminal separately through the guest-visible /android/data/local/tmp/disu path.

A static test pass is not a substitute for these live acceptance checks. Do not mark the device repair complete until the broker socket, su -c id, and in-guest terminal have been tested on the phone.
