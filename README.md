# kit4initA145g

Device-specific tooling, notes, and experiments for **DirtyInit** (u:r:init:s0 temporary root) on Samsung Galaxy A14 series, focused on **SM-A146U** (Galaxy A14 5G Verizon) and related **A145G** variants.

## Current integration status — 2026-12-30

The current integration branch is still under review; PR #23 is a draft.
The cleanup head `c4f5adb2da5cadb0f659b04fcf515296a810a525` has fresh successful
push and pull-request GitHub Actions checks for the Android OOM guard, DISU
native build, DISU Manager checksum, and Termux/Kali launcher regression.
Detailed source and device-acceptance boundaries remain in
[the integration evidence report](docs/FIREFOX-DISU-BOOTSTRAP-INTEGRATION-20261230.md).

**Important `~/krdnh` distinction:** this integration branch currently carries
the PR #22 version of `scripts/krdnh`. The separate [PR #17 single-pass
recovery branch](https://github.com/onnxscibroccoli/kit4initA145g/pull/17)
contains a materially different script that internally refreshes current-boot
KSU authorization before starting the canonical supervisor. The two scripts
and their BIST suites have not yet been reconciled. Do not assume the PR #17
single-pass behavior is present in this branch.

Live device acceptance remains pending. The 2026-12-30 recheck shows a
registry heartbeat for `localhost`, but process enumeration and file/shell
RPCs remain queued or time out; the heartbeat is not treated as proof that the
command channel is responsive. No device-side service, process, or navigation
setting was changed during that recheck. See
[Issue #15's 2026-12-30 runtime/RDC evidence](https://github.com/onnxscibroccoli/kit4initA145g/issues/15#issuecomment-8232576500).
The live DISU broker, post-broker Firefox/RustDesk coexistence, sustained
memory-pressure stability, physical reboot persistence, Samsung navigation
behavior, and **Lock Home screen layout** state remain `NOT_PROVEN`. The
home-screen lock is separate from Kali XFCE panel launchers and must be
verified in One UI Home settings.


## Manual authenticated desktop initialization — `~/initrdknh`

`~/initrdknh` is an operator-invoked post-authentication entrypoint, not an Android boot receiver or Termux:Boot hook. It preserves the existing `~/init` and `~/rust-init` entrypoints. The `check`, `status`, and `stop` actions do not start the desktop. Only an explicit `start` action runs the existing `~/init` bootstrap and then authorizes the RustDesk rendezvous (`hbbs`), relay (`hbbr`), and Kali desktop supervisors for the current kernel boot ID. The runit service wrappers may be supervised while waiting, but the network daemons remain stopped until the marker matches the current boot. Revoking the marker stops the daemons; the marker is invalid after reboot.

```bash
~/initrdknh check   # prerequisite/safety checks; no startup
~/initrdknh status  # read-only desktop/service status
~/initrdknh start   # explicit post-authentication startup for this boot
~/initrdknh stop    # stop RustDesk only; leave KSU/DNS/OverlayFS/DISU intact
```

The wrapper validates the canonical `kit4initA145g-rustdesk/scripts/rust-init` implementation rather than requiring boot-marker code inside a delegating `~/rust-init` shim. It never overwrites an existing non-regular or non-executable `~/rust-init` path. Do not add `~/initrdknh start` to any boot hook.

**2026-12-26 post-reboot verification:** `BROCCOLI_INIT_PROFILE=ksu-only ~/initrdknh start`, `~/rust-init start/status`, and `~/initrdknh check` pass. The handset reports `RUSTDESK_DESKTOP=READY profile=full`, `RUSTDESK_GUI=RUNNING`, HBBS/HBBR and ports 21116/21117 ready, RustDesk server/main IPC ready, X11 `:1`, full XFCE, and TigerVNC `:1`/5901. Recovery follow-up: Termux directional keys restored via `.termux/termux.properties` (`arrows-all`, LEFT/DOWN/UP/RIGHT); Firefox ESR `153.8.0esr` installed in Kali and running in the existing XFCE `:1` session (mapped 1280x669 window). RustDesk services remained running throughout; no RustDesk server/desktop service restart or kill was issued. The supervisor's profile-aware desktop-readiness gate and restored mount/PRoot guards remain in place; GUI policy is enabled without enabling boot autostart. `~/initrdknh check` confirms `AUTOSTART=DISABLED_BY_DESIGN`. Remote client first-frame/input remains `NOT_PROVEN` pending confirmation from the connected peer. Grasshopper docs identify Playwright Core + CDP as the browser automation route; the Kali apt transaction for Python bindings is currently blocked by an outstanding dpkg frontend lock (reported PID 3414), so automation framework installation is NOT_PROVEN and no lock file was removed. See [the current acceptance report](docs/RUSTDESK-ANDROID-KALI-ACCEPTANCE-20261226.md) and [manual recovery runbook](docs/MANUAL-INITRDKNH-RUSTDESK.md).

## One-shot RustDesk recovery — `~/krdnh`

`~/krdnh` is the single manual post-init command for the local Kali + RustDesk stack. After reboot, first complete the existing SamsungRootKit/DirtyInit prerequisites and run `~/init` to establish and verify KSU and restore the approved system services. Once `~/init` succeeds, run only:

```bash
~/krdnh
```

`krdnh` automatically performs the remaining RustDesk/Kali sequence in order: verifies the live KSU root context, invokes `~/rust-init start` internally to write the current-boot authorization and install/enable the three runit-owned RustDesk services, verifies HBBS/HBBR listeners, reconciles Kali `/proc`, `/sys`, `devpts` and `/dev/ptmx`, and delegates VNC + the Kali RustDesk server to the locked canonical desktop supervisor. Do not separately run `~/rust-init start`; it is already part of `~/krdnh`. Then open the Android RustDesk client. `~/krdnh --status` is read-only verification.

The recovery path has one lifecycle owner per component:

1. `rustdesk-hbbs` and `rustdesk-hbbr` are started and supervised only by Termux runit, after the current-boot authorization marker matches. `krdnh` will not launch unmanaged daemon copies or bypass this gate.
2. `nethunter-rustdesk-start.sh` is the sole VNC/chroot RustDesk desktop manager. `krdnh` delegates to it and shares its `START_LOCK_DIR` with the runit desktop supervisor, eliminating the former competing-start race.
3. Desktop health requires the RustDesk `--server` process **and** its live `/tmp/RustDesk-0/ipc` socket, display/desktop readiness, and VNC port 5901. Process existence alone is not accepted as healthy.
4. The readiness wait is 30 seconds to allow asynchronous PRoot/VNC/IPC initialization.

Options: `~/krdnh --status` (read-only, reports `RUSTDESK_BOOT_AUTH=VALID|STALE` and uses canonical IPC/display/VNC checks), `~/krdnh --dry-run` (changes nothing), and `~/krdnh --restart` (restarts supervised hbbs/hbbr and reconciles the desktop without stopping the runit-owned VNC/RustDesk session). If boot authorization is stale, `krdnh` first invokes the guarded `~/rust-init start` handoff to refresh it. If that handoff cannot verify KSU or start the supervised services, `krdnh` fails closed with the specific failed stage; it never launches unmanaged daemons.

Install from the repository checkout:

```bash
install -m 700 "$HOME/kit4initA145g-rustdesk/scripts/krdnh" "$HOME/krdnh"
~/krdnh --status
```

`~/krdnh` is manual only. Do not add it to Termux:Boot or any Android boot hook. The boot-authorization marker is written only by the guarded `~/rust-init start` implementation called internally by `krdnh`. The single-owner repair and its current acceptance limits are recorded in [the 2026-12-29 reconnect report](docs/RUSTDESK-RECONNECT-SINGLE-PASS-2026-12-29.md). Run `bash tests/krdnh-single-pass-static.sh` and `bash tests/krdnh-bist.sh` for static and hermetic lifecycle regression tests.

## NetHunter RustDesk local feature

The X11 capture failure was addressed with the XCB GetImage fallback; its AArch64 library is installed, target-Kali `ldd` passes, all required XCB symbols are present, and the live RustDesk server maps the non-deleted installed library. XFCE/X11/VNC reports READY, and a root-window `xwd` capture succeeds. The RustDesk main GUI process was initially misreported as healthy because the supervisor counted the `--tray` child; the supervisor now excludes `--tray`, and the main GUI was started. The Android client still remains at Connecting. New runtime logs identify a separate transport blocker: RustDesk 1.5.5 requests relay at `127.0.0.1:21117`, then fails with `Failed to receive public key`, while hbbr logs the matching relay request. Host ID, loopback ports, and client/host/hbbs/hbbr public-key alignment have been checked. The installed hbbs/hbbr binaries are byte-for-byte the official 1.1.16 ARM64 release; that server source pins hbb_common `69cea8d`, which lacks KX-v1, while hbb_common `4aa4ed2` adds `KX_VERSION_LATEST=1` and transcript negotiation. Upstream issue #770 proposes the same dependency update and the single `IdPk` namespace move; it remains open. A source-pinned AArch64 musl build workflow now targets hbbs/hbbr only, preserving the existing key pair and ID database. The server binaries have not yet been replaced. The app remains disconnected and first frame/input/reconnect/reboot acceptance is NOT_PROVEN. See [KX-v1 relay root cause](docs/RUSTDESK-KXV1-RELAY-ROOT-CAUSE-20261226.md), [build workflow](.github/workflows/rustdesk-server-kxv1-arm64.yml), [import patch](patches/rustdesk-server-kxv1-hbb-common.patch), and [artifact/guard review](docs/RUSTDESK-ARTIFACT-AND-GUARD-REVIEW-20261226.md). Keep PR #10 in draft.
## Upstream

- **DirtyInit**: https://github.com/combeng6th/DirtyInit (forked to https://github.com/onnxscibroccoli/DirtyInit)
- **SamsungRootKit**: https://github.com/shangu2003/SamsungRootKit (forked to https://github.com/onnxscibroccoli/SamsungRootKit)
- XDA Thread: https://xdaforums.com/t/root-dirtyinit-universal-no-config-u-r-init-s0-root-for-all-samsung-devices.4802242/

## Prior-boot verification — 2026-12-25

**Status: VERIFIED_BY_EXECUTION on the 2026-12-25 SM-A146U boot.** The KSU rollback is stable with the Sui and NeoZygisk modules still disabled. KSU root/LKM is live (u:r:ksu:s0, KMI android15-6.6, PID 1 mount namespace match). The baseline-alpha `~/init` fast path verifies KSU in read-only check-only mode, then runs the guarded services initializer; it does not invoke `ksud late-load` or a module lifecycle when KSU is already healthy. The full manual `~/init` acceptance run completed on-device with hosts, DNS, OverlayFS and DISU verified.

The approved hosts bind is active with SHA-256 127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954. The IPv6 companion contains 217,912 entries. DNS-over-TLS (dns.google) → dnsproxy 127.0.0.1:5354 → dnsmasq 127.0.0.1:5353 is active under Termux UID 10347; Kali's port-53 listener runs as UID 9999. The netd IPv4 redirect completed with APPLY_EXIT=0 and BRCL_DNS4_ACTIVE. Blocked A/AAAA lookups returned 0.0.0.0 / ::; normal example.com resolution succeeded.

Kali PRoot 2025.4 attaches through ~/bin/nh-disu; the DISU shim successfully returned host UID 0. Guest UID 0 is emulated and host-root operations remain broker-authorized. Sui and NeoZygisk remain disabled. SELinux was Permissive on the 2026-12-25 verified boot after explicit operator request. On 2026-12-26, getenforce reports Enforcing again; no global SELinux mode change was made during the RustDesk capture repair. The mounted scratch image was not copied or fscked; the LKG backup was deferred safely.

Use **[the rollback, hosts, DNS and Kali runbook](docs/KERNELSU-ROLLBACK-HOSTS-DNS-KALI.md)** for exact commands, implementation details and reboot acceptance criteria. Post-reboot automatic restoration remains NOT_PROVEN.

## Historical KernelSU LKM Live Milestone — SM-A146U (2026-12-23; prior boot)

Custom ABI-matched `kernelsu-a146u.ko` (`CONFIG_LTO_NONE=y`, `CONFIG_CFI_CLANG=n`, `CONFIG_SHADOW_CALL_STACK=n`, exact `vermagic`, live `module_layout=0x93b4d7ac`, 235/235 live `/proc/kallsyms` symbols resolved) loaded live in RAM on **SM-A146U** via the DEFEX SafePlace-compliant `/system/bin/app_process` + `libksud.so` JNI loader (`REPORT-013`, `VERIFIED_BY_EXECUTION`, zero block/boot writes, zero panic).

![SM-A146U KernelSU Manager Working in Jailbreak Mode (LKM, 2026-12-23)](docs/assets/sm-a146u-kernelsu-lkm-working-2026-12-23.png)

### Historical Verified State (Screenshot + `REPORT-013`; not current-boot evidence)

> **Current-boot qualification (2026-12-24):** State-aware `~/ksuinit` selected the live DirtyInit relay (`uid=0`, `u:r:init:s0`), ran canonical `~/init`, and invoked the firmware-matched loader. Native probe reported `HAS_KSU_BEFORE=0`; loader reported `LOAD_RC=0`, `HAS_KSU_AFTER=1`; Gate B and its kptr restoration both returned 0. KernelSU `su -M` then verified UID 0, `u:r:ksu:s0`, live LKM, KMI `android15-6.6`, and PID 1 mount namespace. A subsequent `ksuinit` run completed `ksud late-load` and created the current-boot marker. `~/.ksu-env.sh` is generated. Sui rish/SystemServer API remains `NOT_PROVEN` (`SUI_PENDING`), but that is non-fatal: `ksuinit` exits 0 once KSU root and late-load are verified. Full details: [`docs/KERNELSU-POST-DIRTYINIT.md`](docs/KERNELSU-POST-DIRTYINIT.md).

- **KernelSU Manager Status:** `Working [Jailbreak mode]`
- **KernelSU Version / Mode:** `32687-5 Custom` (`LKM`)
- **Manager:** `samsung-v2.2 (32687-5)`
- **Kernel:** `6.6.127-android15-8-abA146USQUKEZJ3-4k`
- **Device:** `Samsung Galaxy A14 5G` (`SM-A146U`)
- **Fingerprint:** `samsung/a14xmsq/a14xm:15/AP3A.240905.015.A2/A146USQUKEZJ3:user/release-keys`
- **Loader Result (`REPORT-013`):** `LOAD_RC=0`, `HAS_KSU_AFTER=1`, `APP_PROCESS_EXIT=0`
- **SELinux / Seccomp Observed:** `SELinux status: Enforcing`, `Seccomp status: Filter`

### Follow-Up Engineering Fix (`DIRECTIVE-014`, Commit `8a26f4b`, CI Run `51498332550`)

- Because upstream `diabl0w/KernelSU` (`samsung-v2.2`, `kernel/core/init.c`) unconditionally flipped SELinux from Permissive (`0`) to Enforcing (`1`) on late-load (confirmed by `SELinux status: Enforcing` in the screenshot), post-load Termux calls to `/data/local/tmp/disu/bin/su` returned `Permission denied` (exit 126).
- Branch `feat/kernelsu-lkm-a146u` adds an opt-in `preserve_permissive=1` module parameter to `kernelsu-a146u.ko` (default in `scripts/kernelsu-a146u-load.sh`, with `--enforce` to opt into Enforcing) plus in-process `u:r:su:s0` post-load kernel auditing (`nativePostLoadAudit()`) in `libksud.so` without modifying `broccoli-core`, the DISU production broker, or mandatory `/system/etc/hosts` checks. See [`kernelsu/README.md`](kernelsu/README.md) and [Issue #2 `DIRECTIVE-014`](https://github.com/onnxscibroccoli/kit4initA145g/issues/2#issuecomment-8018756858).

## Baseline alpha — manual integrated `~/init`

**The supported operator workflow is manual, not boot-hook driven.** After running SamsungRootKit and starting DirtyInit, open Termux and run:

```bash
~/init
```

The default `integrated` profile verifies KernelSU root/LKM first (or uses the already-running DirtyInit relay to initialize KernelSU when the KSU `su` provider is not yet available), then calls `scripts/ksu-services-init.sh`. That guarded service entrypoint restores the approved OverlayFS, SHA-pinned hosts bind, Broccoli ad-block DNS, DISU broker, and Kali PRoot helper. It keeps Sui/NeoZygisk disabled during the rollback baseline and skips Sui runtime probes. No KSU/DirtyInit auto-reattach hook is installed or required. The previously installed `20-dirtyinit-watchdog` launcher has been uninstalled, and the watcher's `--install` mode is disabled (exit 64). The separate `20-overlay-image-backup` and `core-automation` launchers remain; neither initializes KernelSU, hosts/DNS, DISU, or Kali.

The SM-A146U's approved ad-block hosts and DNS are the default integrated profile. The exact hosts SHA-256, resolver topology, UID boundaries, and optional SELinux transition are documented in [the baseline-alpha runbook](docs/BASELINE-ALPHA-MANUAL-INIT.md). SELinux Enforcing fails closed unless the operator explicitly opts in with `BROCCOLI_SETENFORCE_PERMISSIVE=1`; this is not silently changed. `BROCCOLI_INIT_PROFILE=ksu-only ~/init` is a diagnostic-only alternative that verifies KSU without starting or changing filtering services. It does not unmount active hosts/DNS state.

See **[instructions.md](instructions.md)** for the short prerequisite and launch sequence, and **[agent.md](agent.md)** for the approved hosts-file source set and updater workflow. Other device owners should review the runbook and select the profile/configuration appropriate to their own device before running the integrated services initializer.

Covers:
- Working full OverlayFS on `/vendor`, `/system_ext`, `/product`
- Historical DISU runtime milestone (2026-12-18): verified Java/Dalvik app_process + JNI transport, Manager UID registration, and host-root bridge. Current-boot broker health must be rechecked after initialization. See [DISU engineering status](disu/README.md).
- Approved file-level bind-mount for `/system/etc/hosts` (mandatory default-on in the full integration profile; no stock fallback when selected)
- Hosts updater source review and safe installation requirements
- Experimental notes for placing a ksu/ksud binary via the same bind method
- 2026-12-18 scratch-image recovery, loop-device fix, and verified periodic external-SD backups

## Confirmed Working (from XDA)

**Device**: SM-A146U (Galaxy A14 5G, Verizon - A146USQUKEZJ3)

- **Build Fingerprint**: `samsung/a14xmsq/a14xm:15/AP3A.240905.015.A2/A146USQUKEZJ3:user/release-keys`
- **Android / Kernel**: Android 15 (SDK 35), `6.6.127-android15-8-abA146USQUKEZJ3-4k`
- **SoC**: MediaTek mt6833

### Working Procedure

1. Enable Shizuku and run **SamsungRootKit v1.0.0** first.
2. Run DirtyInit → Extract CLI to `/data/data/com.termux/files/home/dirtyinit`.
3. Launch from inside Termux (not via rish):
   ```bash
   ~/dirtyinit
   ```

Result:
```
uid=0(root) gid=0(root) groups=3009(readproc) context=u:r:init:s0
Permissive
```

### Proper KernelSU Versions (from SamsungRootKit)

SamsungRootKit v1.0.0 (used in the confirmed working procedure) embeds the proper dual-variant KernelSU support for late-load / persistence paths:

| Variant | Manager APK | ksud | Package |
|---------|---------|------|---------|
| **KernelSU** | `KernelSU_Manager_v3.3.0_32601.apk` | `ksud-samsung-multi-kdp` (unified multi-KMI, embeds kernelsu.ko for android13-5.15 through android16-6.12) | `me.weishu.kernelsu` |
| **KernelSU-Next** | `KernelSU_Next_v3.4.0_33294.apk` | `ksud-samsung-multi-kdp-next` | `com.rifsxd.ksunext` |

These are the versions packaged in the forked SamsungRootKit. For pure DirtyInit (u:r:init:s0) the primary path is user-space OverlayFS rather than kernel-level KernelSU, but the SamsungRootKit-first procedure is what provided stable sessions on this firmware.
### Key Observations

- OverlayFS present in `/proc/filesystems` (`nodev overlay`).
- Permissive SELinux — successful overlay of super partition folders is possible.
- `/system/lib64/libbase.so`:
  - Size: 202544 bytes
  - MD5: `4661de35b96e072bf0266913ccd1faff`
  - SHA-256: `3d246de9bc608a5aba14af2a32dff5615feb54a291dda4a9121f87c753518f3b`
- Stability improved by running SamsungRootKit first (avoids ~1-minute reboot behavior).

## Current Reconciliation — 2026-12-18 (historical comparison to 2026-12-16)

The 2026-12-16 reconciliation and the pre-activation checkpoint on 2026-12-18 recorded stock `/system/etc/hosts` (SHA-256 `425c3e713d5bae19b031bc8639c20c6a23e311a54647ba1824cbf45969a11ff4`) with no active bind. After the subsequent operator approval, the staged candidate was mounted by default in the manual init flow; its SHA-256 is enforced before binding. The scratch image was recovered and repaired on a copy. SD LKG snapshots are attempted only when the mounted ext4 filesystem can be safely frozen; a freeze failure defers backup and preserves the prior LKG rather than copying a live image. See [the recovery and backup log](notes/overlay-image-recovery-backup-20261218.md).

## Scratch image recovery and periodic backup — 2026-12-18

The original 256 MiB scratch image survived reboot and matched its recorded SHA-256. Its ext4 journal/summary metadata was repaired on a separate copy; the original remains preserved. DirtyInit's loop-node calculation was corrected for Linux's loop minor-number shift (`minor = index << 3`), and the rebuilt CLI successfully mounted the recovered image. `/dev/.overlay`, `/vendor`, `/system_ext`, and `/product` are currently verified RW.

The Termux runsv service attempts to snapshot the image every 30 minutes to `/storage/3639-6563/overlay-backups`. It must freeze `/dev/.overlay` through the init relay before copying, verify snapshot SHA-256 and ext4 consistency, then thaw. If freeze fails (for example, EBUSY while overlay mounts are active), it must defer and retain the previous LKG; never copy a live mounted image. The current backup script maintains one verified `overlay_scratch.img.LKG` plus its SHA-256 manifest; older timestamped recovery snapshots are retained as historical fallback. The installed `20-overlay-image-backup` Termux:Boot hook requests only an initial image backup; it does not start DirtyInit, KernelSU, or the integrated services initializer. The `20-dirtyinit-watchdog` KSU reattachment launcher has been uninstalled. A full reboot-start backup test remains pending. See [the detailed recovery and restore procedure](notes/overlay-image-recovery-backup-20261218.md), [the DirtyInit source patch](patches/dirtyinit-overlay-image-safety-20261218.patch), [the backup script](scripts/overlay-image-backup), and [the fail-closed restore helper](scripts/overlay-image-restore).

## DISU broker recovery — historical UID-0 proof and current DEXEC compatibility

The DISU host-root bridge is an existing, previously executed implementation; do not replace it with a new root path. The 2026-12-18 recovery note records a DEXEC child running as UID 0 in `u:r:toolbox:s0`. The DISU runtime README records the live broker at UID/GID 0 in toolbox context and a Kali `su -c id` request returning UID 0 in toolbox context. The 2026-12-21 post-reboot acceptance in commit `28a9426` records the second `~/init` run as idempotent and the Kali PRoot host-root bridge as verified.

The 2026-12-29 regression was in broker recovery, not the Kali rootfs:

- The stale-endpoint path tried to read the root-owned mode-0600 PID file through the DirtyInit `u:r:init:s0` relay. On the current device, that relay can inspect the endpoint but cannot read the PID file; the previous helper therefore failed closed and left the stale socket inode.
- The previous launcher always asked DEXEC to enter `u:r:toolbox:s0` through `/system/bin/sh`. The current DEXEC service rejects that pairing because `/system/bin/sh` is labelled `shell_exec`, not `toolbox_exec`. This is a DEXEC entrypoint compatibility change; it is not evidence that the historical UID-0 bridge was invalid.
- The current boot reports SELinux Enforcing. This follows the documented change in commit `58becca`: the integrated init profile intentionally fails closed in Enforcing mode unless the operator explicitly opts in with `BROCCOLI_SETENFORCE_PERMISSIVE=1 ~/init`. The KernelSU loader change in commit `2693e98` added `preserve_permissive=1`, which preserves an already-Permissive state but does not itself change an Enforcing boot. The profile does not silently weaken SELinux.

The recovery helper now reads protected PID evidence through the already-verified KernelSU `su -M` provider, checks `/proc/net/unix` and the broker process list, and removes a socket/PID pair only when the listener and process are proven absent and the PID is numeric and dead. It first probes the historical toolbox-shell DEXEC entrypoint. If the current DEXEC specifically rejects that entrypoint, it uses the valid `zygote_exec` `app_process` entrypoint and passes broker/JNI paths as Java properties. The broker still executes stock `toolbox_exec` commands such as `/system/bin/id`; live Kali acceptance must verify that `su -c id` continues to return UID 0 in toolbox context. The broker health gate and `allow_all_cli=false` default-deny policy remain mandatory.

Detailed evidence and the exact recovery procedure are in [DISU broker entrypoint regression and recovery](docs/DISU-BROKER-ENTRYPOINT-REGRESSION-20261229.md). The live Kali-side acceptance command is `bash /android/data/data/com.termux/files/home/kit4initA145g/tests/test-kali-disu-uid0-live.sh`; it verifies the existing Android DISU shim returns host UID/GID 0 in `u:r:toolbox:s0`. Live broker restart, Kali acceptance, and XFCE launcher acceptance remain pending until the RDC device session is available; no success is inferred from static tests.

## Kali XFCE desktop launchers — Termux/PRoot boundary

The launcher files are installed inside the Kali XFCE guest, but the repository is stored in Termux on Android. kit-nethunter binds the Android filesystem at /android inside PRoot; the installer therefore locates the checked-in desktop entries at /android/data/data/com.termux/files/home/kit4initA145g/desktop (or accepts KIT_NH_GUEST_DESKTOP as an explicit override).

The two desktop actions have different execution boundaries:

- Kali Terminal runs /bin/bash --login in the already-running Kali guest. It must not call termux-kali-shell, nh-disu, or kit-nethunter from inside XFCE; doing so would attempt to start a second PRoot session from within the first guest.
- Android Root Terminal invokes /android/data/local/tmp/disu/bin/su and sets DISU_SOCKET=/android/data/local/tmp/disu/su.sock. This is the Android-host DISU broker exposed through the PRoot /android bind, not a guest-local /data/local/tmp path.

After ~/init has restored KSU/DISU and the supported disu-proot guest is running with XFCE, install the launchers from the Kali guest:

    bash /android/data/data/com.termux/files/home/kit4initA145g/scripts/setup-xfce-kali-dock.sh
    bash /android/data/data/com.termux/files/home/kit4initA145g/tests/test-termux-kali-launchers.sh

The installer validates the two .desktop files when desktop-file-validate is available. Pin Kali Terminal through XFCE Panel > Add New Items > Launcher, then move it to the leftmost position. Panel plugin IDs and existing panel XML are installation-specific, so the script deliberately does not rewrite panel configuration.

Static launcher regression tests are in tests/test-termux-kali-launchers.sh. A live GUI launch and an Android-root DISU shell acceptance test require an active Kali XFCE session and remain NOT_PROVEN until exercised on-device.

## Termux command-line operation

The supported operator workflow is Termux CLI first. DISU is not limited to the Manager APK: the repository builds and documents a command-line `su` shim and `disu-ctl` client. The Manager is an optional approval/management UI; it does not replace the CLI or bypass broker authorization.

### Session startup and reconciliation

After reboot, Android does not preserve the DirtyInit relay, mount namespace, bind mounts, OverlayFS mounts, DNS processes/firewall rules, or detached DISU broker. Persistent files and verified artifacts remain on storage, but privileged runtime state must be re-established.

**Baseline-alpha recovery is one manual command.** After reboot, complete the external prerequisites in order: run SamsungRootKit, launch DirtyInit from Termux, and verify its relay is live. Then run:

    ~/init

The default integrated profile first accepts an existing KernelSU `su -M` provider (UID 0 / `u:r:ksu:s0`) using a read-only check. If KSU root is not yet available, it verifies the DirtyInit UID 0 / `u:r:init:s0` relay, invokes the firmware-matched KSU ensure path, and requires a working KSU `su` handoff. Once KSU is verified, the entrypoint calls `scripts/ksu-services-init.sh` to restore OverlayFS, approved hosts, DISU, Broccoli DNS, and the Kali PRoot launcher. This is the tested baseline-alpha path; no KSU/DirtyInit Termux:Boot reattachment hook is installed or used, and the watchdog's `--install` mode is disabled. The separate overlay-backup and Core Automation boot entries are not part of this initialization path.

On this SM-A146U, approved ad-blocking hosts and DNS are default-on in the integrated profile. Sui and NeoZygisk stay disabled in the rollback baseline. SELinux Enforcing fails closed; an operator must explicitly opt in to Permissive mode with `BROCCOLI_SETENFORCE_PERMISSIVE=1 ~/init`. Use `BROCCOLI_INIT_PROFILE=ksu-only ~/init` only for KSU diagnostics without starting/reconciling the optional services. See [the baseline-alpha runbook](docs/BASELINE-ALPHA-MANUAL-INIT.md).

If neither KSU `su` nor DirtyInit passes its identity gate, stop. Do not substitute an unprivileged Termux or Shizuku shell for UID 0.

**Current RC1 integration state:** branch feat/disu-kali-production-rc1 reconciles the staged broker JAR/JNI/control client after hosts and Broccoli DNS checks. It verifies the commit-bound SHA256SUMS manifest, stages through the manually initialized DirtyInit relay, and delegates duplicate-process/socket checks to scripts/disu-broker-start. A healthy broker is a strict no-op. A reboot-stale socket is reclaimed only when /proc/net/unix has no matching entry, no broker process exists, and a numeric PID file proves the recorded process is dead; ambiguous or kernel-visible sockets remain untouched. The updated helper passes 10 regression checks. The 2026-12-21 post-reboot device run restored the broker and repeated ~/init idempotently. See [the canonical DISU/NetHunter specification](docs/BLOCKER-RESOLUTION-IMPLEMENTATION.md).

### CLI command reference

| Command | Purpose |
|---|---|
| `~/dirtyinit id` | Verify manually initialized root relay and context |
| `~/dirtyinit mount` | Inspect init-context mount table |
| `~/dirtyinit overlay status` | Inspect OverlayFS state |
| `~/dirtyinit overlay setup /vendor` | Reconcile vendor overlay |
| `~/dirtyinit overlay setup /system_ext` | Reconcile system_ext overlay |
| `~/dirtyinit overlay setup /product` | Reconcile product overlay |
| `~/init` | Termux bootstrap for overlays, hosts, DNS, staged broker reconciliation, Manager UID registration and safe LKG snapshot |
| `~/bin/overlay-image-backup` | Freeze-safe verified SD snapshot; defers on freeze failure |
| `~/bin/overlay-image-restore --confirm I_ACCEPT_OVERLAY_RESTORE` | Explicit offline restore; refuses while image mounted/attached |
| `disu-ctl status` | Query broker status (requires broker and authorized control identity) |
| `disu-ctl list` | List active grants |
| `disu-ctl log --tail 50` | Read recent audit records (authorized control identity required) |
| `su -c 'id'` | Exercise staged DISU shim after explicit UID grant |

DISU CLI requests remain subject to `SO_PEERCRED`, default-deny policy, bounded grants and audit. Do not enable `allow_all_cli` for convenience. Build and protocol details are in [DISU README](disu/README.md).

### Persistence and reboot model

- **Persistent on storage:** repository checkout, DirtyInit CLI files, stable DEXEC binary, staged DISU DEX/JNI/shim/control artifacts, approved hosts backing file, DNS configuration, and verified SD LKG image/manifest.
- **Not persistent across reboot:** manual DirtyInit relay, init mount namespace, loop attachment and `/dev/.overlay`, OverlayFS mounts, `/system/etc/hosts` bind, DNS processes/firewall rules, and detached DISU broker. The staged app_process JAR/JNI/control binaries and policy file remain on storage; `~/init` restores the broker only after relay activation and artifact/hash checks.
- **External app prerequisite:** after reboot, initialize DirtyInit through the external SamsungRootKit/DirtyInit app. Then run `~/init` from Termux. Termux:Boot is unprivileged; its existing hook starts the backup supervisor and requests a backup only.
- **Restore boundary:** `overlay-image-restore` is guarded manual recovery, not the normal boot path. Never restore over an attached or mounted image.
- **Broker restoration boundary:** a complete commit-bound artifact bundle is required in $HOME/.local/share/disu/staged. A healthy broker is never restarted. A socket inode is removed only after proving no matching kernel listener, no broker process, and a numeric dead PID; otherwise startup fails closed. An orphan broker is never killed.

See [the unified DISU + NetHunter RC1 specification and SM-A146U acceptance runbook](docs/BLOCKER-RESOLUTION-IMPLEMENTATION.md). The older feature/kali-nethunter guide is historical context only.

## Goals

- Persistent system OverlayFS using DirtyInit temporary root.
- Support for upcoming hooking engine (system_server / ART / AbxOverflow path).
- Device-specific notes, scripts, and modules for A14 5G family.
- Testing and contribution back to upstream where possible.

**Disclaimer**: For security research and educational purposes only. Temporary root on locked bootloader. Use at your own risk.


# DNS IPv6 progress and post-DoT validation — 2026-12-17

Device: Samsung Galaxy A14 5G SM-A146U, Android 15.
Runtime: Termux + DirtyInit relay; stable DEXEC build is separate from the installed original.

## Verified resolver stack

The already-deployed `/system/etc/hosts` file is read directly. No hosts file content was changed.

- dnsmasq v2.51 listens on `127.0.0.1:5353` and `[::1]:5353`.
- dnsmasq configuration uses `addn-hosts=/system/etc/hosts`, `no-resolv`, and the only upstream `127.0.0.1#5354`.
- dnsproxy v0.87.1 listens on `127.0.0.1:5354` and forwards to `tls://dns.google` using DNS-over-TLS on TCP/853.
- Go certificate validation required `SSL_CERT_FILE=$PREFIX/etc/tls/cert.pem`; with that set, the TLS certificate verified and queries succeeded.
- Cloudflare DoT port 853 timed out on the current carrier path; Google DoT was reachable. There is no plaintext fallback in the staged dnsmasq configuration.
- The hosts test `adservice.google.com` returned `0.0.0.0`; `example.com` resolved upstream.

### IPv4 REDIRECT — end-to-end after DoT integration

A raw DNS query was issued from the netd domain to `1.1.1.1:53`, not to the local resolver. The dedicated IPv4 REDIRECT chain delivered it to dnsmasq, which matched the deployed hosts file and returned the block response.
Observed response:
- transaction ID: `0x1234`;
- DNS RCODE: 0;
- answer count: 1;
- A record: `0.0.0.0`;
- response length: 54 bytes.

dnsmasq logged `query[A] adservice.google.com` from the device's cellular source address and `/system/etc/hosts ... is 0.0.0.0`. This verifies the active IPv4 interception path after switching dnsmasq's upstream to DoT.

### IPv6 resolver service

The production dnsmasq configuration was updated to:

`listen-address=127.0.0.1,::1`

Both IPv6 UDP and TCP were tested against `[::1]:5353`:
- UDP `adservice.google.com` returned `0.0.0.0`.
- TCP `example.com` returned RCODE 0 and two A answers.
- Equivalent IPv4 TCP queries also succeeded.

This establishes an IPv6-capable local resolver endpoint and encrypted upstream. It does **not** mean external IPv6 DNS traffic is transparently intercepted.

## IPv6 interception barriers

Read-only kernel/module inventory:
- IPv6 mangle, raw, and filter tables exist.
- IPv6 NAT is not built: `CONFIG_IP6_NF_NAT` is unset; no matching `ip6table_nat` module was found in the inspected module paths.
- The TPROXY target is available in ip6tables, but an actual insertion into the local `OUTPUT` chain returned `EINVAL`. The temporary test rule was not retained.
- No IPv6 firewall rule, fwmark, policy rule, or route was installed.

The conventional TPROXY path is PREROUTING. Locally generated OUTPUT traffic would need a separately validated mark + policy-routing path and a transparent IPv6 socket that preserves the original destination address as the reply source.

A custom C helper launched as a DEXEC child was killed with SIGKILL even after temporary file-label experiments. The generic DEXEC wrapper now correctly reports a child signal and refuses to retry after a child starts. No attempt was made to bypass the SELinux entrypoint restriction. The remaining IPv6 transparent-socket work must use a supported system entrypoint/service path or another documented kernel-supported mechanism.

A dnsmasq config using `listen-address=::` was rejected by this Android dnsmasq build; `listen-address=::1` is accepted and verified.



## 2026-12-17 19:20 — additional validation and resolver-path findings

### IPv4 TCP and UDP interception after DoT

Both transport protocols now have independent netd-domain end-to-end tests against external DNS server `1.1.1.1:53`:

- UDP query ID `0x1234`: 54-byte DNS response, RCODE 0, one A answer, `0.0.0.0`.
- TCP query ID `0x4321`: 56-byte DNS-over-TCP frame (54-byte DNS message), RCODE 0, one A answer, `0.0.0.0`.

The dnsmasq log recorded the intercepted `adservice.google.com` query and hosts-file answer. This confirms the active IPv4 REDIRECT path for both UDP and TCP after dnsmasq's upstream was changed to DNS-over-TLS.

### IPv6 loopback endpoint

The updated production configuration `listen-address=127.0.0.1,::1` passed validation. Tests against `[::1]:5353` passed:
- UDP query for `adservice.google.com` returned `0.0.0.0`.
- TCP query for `example.com` returned RCODE 0 with two A answers.

This is a functional IPv6 local resolver endpoint. It does not transparently redirect arbitrary external IPv6 DNS traffic.

### Native Android resolver route — read-only investigation only

- The read-only `IDnsResolver.getResolverInfo` Binder transaction previously succeeded for netId 114 and returned active DNS servers plus a non-empty TLS-server list.
- `ndc resolver help`, `ndc resolver getnetdns 114`, and `ndc resolver status` were killed through the current shell/netd execution path.
- Attempts to read `private_dns_mode` and `private_dns_specifier` through the shell settings command were also killed.
- `IDnsResolver.setResolverConfiguration` takes a `ResolverParamsParcel` containing plain DNS servers and TLS-related fields. The read-only result does not expose the TLS hostname (`tlsName`). A partial parcel write could clear or misconfigure the existing Private DNS path.
- No resolver configuration, Private DNS setting, or per-network DNS server was changed.

Reference: [Android 15 IDnsResolver.aidl](https://android.googlesource.com/platform/packages/modules/DnsResolver/+/refs/tags/android-security-15.0.0_r14/binder/android/net/IDnsResolver.aidl). The setter is permission-gated and is not being invoked without a complete, restorable snapshot.

### IPv6 interception status

- IPv6 NAT is not built (`CONFIG_IP6_NF_NAT` unset); no matching `ip6table_nat` module was found.
- An actual TPROXY insertion into local `OUTPUT` returned `EINVAL`; the temporary test was removed.
- A custom C transparent-socket helper was killed with SIGKILL through DEXEC even after temporary entrypoint-label tests. The safe wrapper reports the signal and stops; no retry or SELinux bypass was attempted.
- No IPv6 mark, policy rule, route, or interception chain is active.
- The IPv6 loopback resolver is active and verified. Transparent interception of arbitrary external IPv6 DNS remains unresolved.

No hosts content, Private DNS, IPv6 enablement, or unrelated firewall state was modified.


## DEXEC stability and shell integration

The separate stable binary is `$HOME/dirtyinit-stable-v2`; the original `$HOME/dirtyinit` is preserved.

Stable-v2 SHA-256:
`e2e43325bc77d21e06cfc106bfb6af11e2afc0a630b8ad325c5af8cd3f1c1205`

The updated source build:
- validates exec-context readback and fails closed on mismatch;
- clears stale exec context before a new DEXEC;
- checks exec request/response I/O;
- propagates real child exit codes, signals, and timeout 124;
- preserves argv boundaries in direct command mode;
- propagates nonzero status through top-level command/file modes.

Tests:
- explicit netd shell exited 0;
- child exit 23 was returned to Termux as 23;
- a following successful netd invocation worked;
- auto-label `/system/bin/id` transitioned to toolbox and exited 0;
- `dexec-safe.sh` passed exit-0, exit-23, and argument-with-spaces tests;
- the wrapper caps retries at 12 and does not retry after a child has started;- the `~/init` hook exports the stable DEXEC binary and `~/bin` path; optional `~/init --dns` starts the resolver stack. The hook passed `bash -n`; the resolver orchestrator was tested directly.

### Startup orchestration repair

The dnsproxy PID file originally captured a launcher PID rather than the actual listener PID after process detachment. The start/stop scripts now discover the live listener through `netstat -anp`, record the actual dnsproxy PID, and avoid the `pipefail`/SIGPIPE issue by letting awk consume the complete netstat stream. The full `broccoli-dns/start.sh` orchestrator then completed with `BROCCOLI_DNS_START_VERIFIED`.

## Preservation

- Existing `/system/etc/hosts` content was not edited.
- Android Private DNS settings were not changed.
- IPv6 was not disabled.
- No IPv6 interception rule or route is active.
- The dedicated IPv4 Broccoli chain remains active and reversible.
- No unrelated firewall chains were changed.

## Next checkpoint

1. Continue with the Android native resolver configuration path only if it can preserve the user's Private DNS policy.
2. Find a supported system service/entrypoint that can create the required transparent IPv6 socket; do not bypass SELinux or retry a child that has already started.
3. Test any IPv6 mark/policy-routing changes with an impossible-match rule first, then end-to-end query/response source verification, and always roll back.



## DirtyInit DEXEC Stability — 2026-12-17

The stable DEXEC source patch and its reproducible patch scripts are preserved under `patches/`. See [implementation and verification note](notes/dexec-stability-implementation-20261217.md), [unified source diff](patches/dirtyinit-dexec-stability-20261217.patch), and [safe retry wrapper](scripts/dexec-safe.sh). The stable-v2 binary hash is recorded in the note; the original installed DirtyInit binary was preserved.


## DISU — DirtyInit Superuser Interface (in development)

The DISU protocol, native broker/shim/control source, and Android companion are under [disu/](disu/README.md) and [companion/](companion/). Work is isolated on `feat/dirtyinit-sud-shim`. The native binaries compile on the A14, but the custom broker ELF is killed by SIGKILL through the current DEXEC toolbox path, so no live socket or root broker exists. The companion now contains source-level status/policy/audit RPC and safe module ZIP inspection; module lifecycle remains disabled pending a working, verified broker. See [the implementation and test log](notes/disu-single-pass-implementation-20261217.md). Do not treat this build as production-ready.


## DISU broker implementation status — 2026-12-17

An experimental native broker, framed `su` client, control CLI, and Makefile are present under [disu/](disu/README.md). The sources compile on the SM-A146U using Termux clang with `-Wall -Wextra -Werror`. They are staged under `/data/local/tmp/disu/bin`, but the custom broker ELF is killed by SIGKILL when launched through the current DEXEC toolbox path. Consequently `su.sock` is absent, command requests return `ENOENT (2)`, and the broker stream/policy RPC gates remain unverified. No PATH hook or init change was made. The Android Manager now has a source-level 0x09/0x0A client for status, UID policy, and audit, plus safe ZIP metadata/SHA-256 inspection; module lifecycle operations remain disabled, and the APK has not yet been rebuilt or runtime-tested against the broker. See [the exact run log](notes/disu-single-pass-implementation-20261217.md). Do not use this build as a production root broker.


## Current engineering state — 2026-12-18

This section supersedes earlier pre-activation status notes above.

- Starting branch/HEAD: `feat/dirtyinit-sud-shim` at `507f01314ff8639cea36887e3b4c5f3cf1e4b622`.
- Privilege remains manual: the operator starts SamsungRootKit/DirtyInit; `~/init` never launches an exploit, claims Termux:Boot privilege, or installs a privileged boot hook.
- `~/init.back.20261218` preserves the prior init (SHA-256 `135924c8e3782f339a7834526b44678b2a34d54baa81e209ffff89b34ff239e2`).
- `~/init` is idempotent and mandatory default-on for the approved hosts candidate (SHA-256 `127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`) and the complete existing DNS stack. There is no normal filtering opt-out or stock-hosts fallback; the former `--disable-hosts` option has been removed.
- OverlayFS remains limited to `/vendor`, `/system_ext`, and `/product`; no full `/system` overlay is attempted.
- The DNS stack uses dnsmasq on `127.0.0.1:5353` and `[::1]:5353`, dnsproxy on `127.0.0.1:5354`, DNS-over-TLS to `tls://dns.google:853`, and the existing idempotent IPv4 UDP/TCP REDIRECT chain. No plaintext fallback or external IPv6 interception is claimed.
- Recovery helper `scripts/overlay-image-recover` checks mount state before filesystem checks, refuses attached-but-unmounted loop images, preserves corrupt images, and restores only from a manifest-verified, offline-`e2fsck -fn`-clean LKG.
- Backup script `scripts/overlay-image-backup` may atomically refresh the SD LKG only after freeze/copy/hash/offline-e2fsck/thaw all succeed. On freeze failure, retain the previous dated recovery image/LKG and defer the new snapshot.
- `scripts/test-overlay-image-recover` passed missing-image recovery, corrupt-image preservation/recovery, mounted-image no-touch guard, and bad-manifest fail-closed tests.
- DISU work remains isolated and untouched by this overlay/hosts/DNS change.

Run `bash -n ~/init` and `~/init` from Termux after the manual relay is live. A successful run prints `BROCCOLI_DNS_START_VERIFIED`, DNS query-test results, and a verified LKG snapshot status.


## Mandatory filtering and companion manager policy

The normative policy is [docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md](docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md). It requires the approved ad-blocking hosts file and Broccoli DNS to remain enabled by default, forbids silent stock-hosts fallback, and defines regression gates. It also specifies external Magisk/KernelSU repository support, safe module acquisition, and GUI-mediated DISU superuser requests. Older historical snapshots are not current operating policy.


## DISU continuation status — 2026-12-19 (historical checkpoint; superseded by 2026-12-20 production connection)

This section supersedes earlier DISU status snapshots in this README and `disu/README.md`. The active branch is `feat/dirtyinit-sud-shim`, starting this continuation at `7c9af7effcd84a169495a9fa0ea2dfcbadce80ad`.

- Gate 3 and Gate 4 passed their isolated runtime matrices. The subsequent 2026-12-20 cutover deployed the `425f866` DEX/JNI broker to production PID 19320; this does not convert the isolated full-semantics matrix into a full production PTY/namespace acceptance.
- Gate 5 now has a bounded, inert package store: archive validation, metadata parsing, compatibility/conflict checks, atomic private staging, integrity verification, list/inspect, metadata-only enable/disable, remove, and disable-all. Module scripts are never executed and no Magisk/KernelSU boot hooks are installed.
- The Manager now has explicit KernelSU catalog, Magisk MMRL JSON v2, and custom JSON v1 adapters; source enable/disable/remove, catalog search, release inspection, HTTPS download limits/redirect checks, SHA-256 verification where supplied, and inert package staging.
- The Manager app's private `cache/disu-quarantine` is authenticated by the broker using `SO_PEERCRED` UID and filesystem owner/mode checks before the root broker copies and validates the archive. The reinstalled Manager package now has UID 10411, which is registered in production policy.
- Gate 5 passed isolated runtime acceptance: archive safety, authenticated manager-cache ownership, compatibility/conflict rejection, inert package lifecycle, and script non-execution all passed. The 2026-12-20 production broker includes the backend and returns an empty module list. The APK was subsequently installed by the user; its SHA-256 and package UID 10411 were verified. Production allow-once/resume and deny tests passed; the Manager app's own post-reinstall UI/RPC refresh remains pending.
- At the 2026-12-19 checkpoint, production PID 10531 and the old staged `su` were untouched. The 2026-12-20 production cutover replaced PID 10531 with PID 19320 and updated the staged `su`; rollback copies were preserved. No module has been loaded into the system.

See [DISU implementation and gate evidence](disu/README.md), [runtime matrix](disu/runtime-matrix-20261218.md), and [normative Manager specification](docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md).


### DISU request-queue continuation — 2026-12-19

At the 2026-12-19 checkpoint, the Manager queue UI and broker request queue were implemented, but the live execution/approval path had not yet been verified. This historical checkpoint is superseded by the 2026-12-20 production acceptance below: allow-once/resume and deny both passed against the production broker. See `disu/README.md` for exact evidence and remaining UI-refresh limits.


## DISU production connection — 2026-12-20

The Galaxy A14 production broker now runs the commit-bound `425f866` DEX/JNI build. The installed Manager APK checksum matches the same artifact; uninstall/reinstall changed the Android package UID from 10410 to 10411, so the broker's registered `manager_uid` was updated to 10411. The broker is listening at `/data/local/tmp/disu/su.sock` (PID 19320, root, PPID 1). `allow_all_cli=false`; the pre-existing UID-0 grant was preserved.

The production `su` client was exercised end-to-end: an ungranted UID 10347 request entered the pending queue; authenticated `allow_once` resumed `/system/bin/id` as UID 0 and returned exit 0; a second request was denied with EACCES/exit 126. The queue drained and no UID 10347 grant was created.

Historical note (superseded by the RC1 foreground-monitor follow-up): the module manager is an inert private package store. It supports repository browsing and metadata-validated staging, but does not execute module scripts, install system overlays, or activate Magisk/KernelSU boot hooks. The current Manager now requests `SYSTEM_ALERT_WINDOW` solely for the explicitly user-enabled superuser approval overlay; the permission must be granted manually in Android Settings.

## DISU Manager UI and module compatibility — 2026-12-20

Historical note (superseded): the Manager UI began as a standard Activity/dialog flow. The RC1 follow-up adds a user-started foreground approval monitor and permission-gated floating overlay for pending DISU requests. See the module compatibility and test matrix at docs/DISU-MODULE-COMPATIBILITY-AND-TEST-MATRIX.md for backend boundaries and safe candidate modules.

Important: the current production module package store validates and stages ZIPs but does not execute Magisk/KernelSU hooks or install systemless mounts. Device-side inspection from the unprivileged Termux context did not establish a Magisk or KernelSU backend. A subsequent privileged DEXEC preflight exited 137 before returning evidence; no module installation, broker mutation, or system change was attempted. Do not enable real modules until backend detection and isolated lifecycle gates pass.


## DISU provider-delegated module install — 2026-12-20

A separate provider adapter now performs a filesystem-only candidate probe for Magisk and KernelSU and, when a candidate is detected, exposes an explicit confirmed handoff to the provider's own installer CLI. Magisk uses magisk --install-module; KernelSU uses ksud module install. DISU rechecks staged package identity and SHA-256 before delegation, captures provider output in a root-private log, and does not execute provider scripts itself. The probe is not a runtime health check; the response explicitly says runtime_install=not_verified. No module has yet been installed on the Galaxy A14 through this adapter. See docs/DISU-MODULE-COMPATIBILITY-AND-TEST-MATRIX.md and disu/README.md.

### 2026-12-20 provider adapter validation update
The new provider adapter and Manager UI compile path are covered by local Java 8 lint-as-error tests; provider fake-executable tests, module archive safety tests, and broker request-queue tests passed. On-device, a synthetic no-op ZIP passed the production DISU inert-store lifecycle (stage/list/inspect/metadata enable-disable/remove), and its install/service hook sentinel remained absent. The fixture was removed and the store returned to empty. Privileged preflight confirmed no Magisk or KernelSU binaries/module root on this A14, so actual provider installation remains unavailable on this device. No third-party module was installed.

### Build and device acceptance closure — 2026-12-20

Commit 24931febc38aa0111fdb971eb38bfa4823f7ca56 passed all three workflows: Android companion build/lint, commit-bound Manager artifact, and native AArch64 + DEX/JNI + Manager build/lint. CI provider-adapter, archive-safety and broker request-queue regressions passed. The commit-bound bundle's SHA256SUMS manifest was verified locally; APK SHA-256 is c2ba20d56ba587e6d69b99d4821d5b09378cd864740392ec332335e85cd603c2.

The new DEX was launched in an isolated Android app_process and its provider status/install RPCs were tested. Both Magisk and KernelSU are absent on the Galaxy A14, so actual provider installation is not available. The synthetic no-op module passed the existing DISU inert-store lifecycle and was removed. Existing OverlayFS mounts were observed on /vendor, /system_ext and /product; /system itself is not overlaid. Direct writes into the mounted upperdir hung and were aborted without residue, so a DISU-native static overlay loader remains unimplemented pending a safe merged-mount transaction/rollback design. Production broker policy and module list remain unchanged.

### Production provider-RPC cutover — 2026-12-20

The commit-bound broker JAR was deployed to the production DISU broker with a pre-deployment backup at /data/local/tmp/disu-update-pre-provider-24931. The broker restarted from PID 19320 to PID 8854. Production status still reports admin UID 10347, Manager UID 10411, allow_all_cli=false and two existing grants. The new module_backend_status RPC is live and reports Magisk/KernelSU unavailable; a provider install attempt fails closed when the provider is absent. The production module list remains empty and policy was not changed.

## 2026-12-21 post-reboot acceptance update

After reboot, the manually initialized DirtyInit relay was verified as UID 0 in init context. The production app_process broker was recovered and is healthy at PID 24447; status reports admin UID 10347, Manager UID 10416, allow_all_cli=false, and two grants. The approved overlay/hosts state and Broccoli DNS stack were restored. Running ~/init a second time passed idempotency without restarting the healthy broker or disturbing the live overlay/DNS state.

Kali PRoot execution passed on device. Guest UID 0 remains emulated with CapEff=0 and NoNewPrivs=1; invoking su -c id from Kali returned actual host UID/GID 0 with CapEff 000001ffffffffff. Android filesystem paths were visible. The already-run DNS checks confirmed blocked A/AAAA answers and normal A/AAAA resolution. Direct root-mode chroot preflight returned error 77 because Samsung DEFEX SafePlace kills the child; no mounts were created and no DEFEX/SELinux weakening was attempted.

The DISU Manager overlay AppOp is allowed, but the Manager process and foreground monitor were not running at inspection. Actual Android 15 overlay visibility and live Allow Once / confirmed Allow Always / Deny remain NOT_PROVEN. Broker restart persistence also remains NOT_PROVEN. See docs/ANDROID15-PROMPT-ACCEPTANCE.md.

## Unified DISU + NetHunter RC1 integration

The reconciliation branch `feat/disu-kali-production-rc1` integrates the blocker-resolution and GUI-prompt branches without moving their refs. Permanent approvals are represented by `expires_at=0` in the single root-owned atomic `policy.json`; the previous boot-scoped sidecar is not authoritative. The Manager's user-started `SuPromptMonitorService` runs as a specialUse foreground service, polls authenticated broker requests, and displays a `TYPE_APPLICATION_OVERLAY` approval panel after the user explicitly grants Display over other apps permission. It shows broker-verified UID/GID/PID and PackageManager mapping, and provides Allow Once, confirmed Allow Always, and Deny. The broker no longer attempts to force-start a background Activity. UID grants can be revoked from the Manager UI or `disu-ctl`.

`scripts/kit-nethunter` now exposes one CLI for `--mode root` (DISU-authorized chroot attempt) and `--mode proot` (PRoot guest UID 0 emulation with a DISU host-root bridge). The root helper tracks only its own mounts and unwinds them in reverse order. Both modes point Kali DNS at Broccoli DNS on 127.0.0.1.

The updated init stages the commit-bound broker JAR/JNI/control client from $HOME/.local/share/disu/staged through the manually initialized DirtyInit relay after DNS checks. It leaves a healthy broker untouched and reclaims only a proven reboot-stale socket/PID pair; kernel-visible or ambiguous endpoints and orphan processes remain protected. The existing production su shim is preserved by routine bootstrap; the new CI shim is delivered as a separately verifiable artifact.

The original RC1 Termux-host tests and exact-commit GitHub Actions build passed. The current worktree adds UID registration, live-image backup safety, DEFEX-aware root preflight, Kali DNS and reboot-stale broker endpoint recovery; final commit-bound CI is pending. On 2026-12-21, the post-reboot ~/init run and repeat idempotency run passed; broker PID 24447 is healthy with Manager UID 10416, default-deny and two grants. Kali PRoot runtime, actual host-root bridge and A/AAAA DNS checks passed; direct chroot preflight returns 77 due DEFEX. Manager overlay AppOp is allowed, but the Manager monitor process/service is not running. Android 15 visible prompt decisions and broker-restart persistence remain NOT_PROVEN. See [the canonical implementation document](docs/BLOCKER-RESOLUTION-IMPLEMENTATION.md).

## Historical blocker-resolution notes

The following follow-up records describe the state of the repository at the time they were written. Their old statements that the GUI grant was boot-scoped or that NetHunter execution was only a preflight plan are superseded by the RC1 integration above. Preserve them as historical evidence, not as current implementation instructions.

## Agentic blocker-resolution follow-up — 2026-12-21

Branch feat/agentic-blocker-resolution uses the exact persistent-grant confirmation token I_ACCEPT_PERSISTENT_ROOT_RISK; the Manager displays the phrase before sending the authenticated allow_always decision. Foreground request polling is guarded against overlapping RPC calls and rechecks Activity state before opening a prompt.

Historical as of the blocker-resolution follow-up: NetHunter execution was intentionally fail-closed because scoped mounts and reverse cleanup had not yet been implemented. That statement is superseded by the RC1 scripts/kit-nethunter root/proot implementation and host dry-run tests. The new direct chroot path is still NOT_PROVEN on the target until the current acceptance runbook is executed; the old device-tested PRoot session does not prove the new launcher.

Historical device-verified Kali update (2026-12-20; prior launcher, not the RC1 code): the existing Kali GNU/Linux Rolling 2025.4 rootfs is at /data/local/tmp/kali/rootfs and PRoot is at /data/local/tmp/kali/bin/proot. Direct PRoot under Termux initially returned Function not implemented because Termux LD_PRELOAD was active; unsetting LD_PRELOAD and supplying a Termux-private libtalloc.so.2 copy resolved it. scripts/kit-nethunter supports check --mode disu-proot and start --mode proot --; the current nh-disu wrapper uses this supported PRoot interface and does not pass the obsolete --execute flag. This mode runs PRoot as Termux UID with guest UID 0 emulation, binds Android / at /android, and puts the DISU su shim first in guest PATH. Device execution verified id inside Kali as emulated UID 0, command -v su resolving to /android/data/local/tmp/disu/bin/su, and su -c id returning actual UID 0 in u:r:toolbox:s0. /android exposes the Android filesystem view, but ordinary PRoot operations retain Termux permissions; actual Android-root operations must explicitly use su -c. This is not a true chroot or a grant of raw kernel capabilities to the PRoot process. The ~/bin/nh-disu wrapper is installed. The old direct chroot remains killed and PRoot launched under DISU root still returns 137; true disu-root chroot mode remains fail-closed. The DISU broker remains admin UID 10347, Manager UID 10411, allow_all_cli=false, with the previously observed three grants; no grant was added. The protected persistent-grant sidecar remains unavailable to unprivileged inspection. The live ~/init broker-reconcile block was updated with a byte-for-byte backup; no broker, grant, mount, module or Kali rootfs runtime state was changed. The Termux-private libtalloc copy and nh-disu wrapper are user-space support artifacts.


Historical init implementation before RC1: a read-only DISU health gate ran immediately after manual relay verification. RC1 removes that duplicate early gate and performs a single broker reconciliation after hosts/DNS validation. The new path verifies the staged manifest, copies the DEX/JNI/control client through DirtyInit, and invokes the existing broker-start helper, which keeps the healthy no-op and stale-socket/orphan-process refusal behavior. This new post-reboot path is not yet device-accepted.


Historical helper behavior: the broker-start helper was previously invoked directly after relay verification, but the bootstrap did not stage all the newly built JAR/JNI/control artifacts into its runtime paths. RC1 now performs manifest-verified staging after DNS checks and invokes that same helper. The helper's healthy no-op, duplicate-process refusal and stale-socket refusal retain their prior host/device evidence; the new init-to-stage-to-start sequence has only been source- and host-tested so far.


The Android shell syntax check for the staged broker daemon launcher also passed under toolbox DEXEC; the temporary protected copy was hash-checked and removed. No second broker was launched.


Kali launch shortcut: run `~/nh-disu` for an interactive login shell (or `nh-disu` when `~/bin` is on PATH), or `~/nh-disu /bin/sh -c 'id; command -v su; su -c id'` to verify the emulated guest UID and actual DISU host-root bridge. `scripts/ksu-services-init.sh` installs or repairs `~/nh-disu` as a symlink to `~/bin/nh-disu`; an unrelated pre-existing path is preserved with a timestamped backup. PRoot runs as the Termux app UID and does not bypass Android DAC: Kali's default `/root` mode 0700 prevents login Bash from reading `.bash_profile`. Before launching PRoot, `scripts/kit-nethunter` now uses the already-validated DISU bridge to set the guest `/root` directory to 0755 and existing `.bash_profile`, `.bashrc`, and `.profile` files to 0644 only when they are inaccessible. It also repairs a Kali `.profile` that overwrites `PATH`, preserving `/android/data/local/tmp/disu/bin` first so `su` continues to resolve to the DISU shim after login; the original profile is backed up before this edit. These changes are scoped to the Kali rootfs and do not grant Android root to the PRoot process. The Termux `LD_PRELOAD` workaround is documented in https://github.com/termux/termux-app/issues/4555.

## KernelSU device-readiness checkpoint — 2026-12-21

Read-only SM-A146U reconnaissance is recorded in [notes/kernelsu-device-readiness-20261221.md](notes/kernelsu-device-readiness-20261221.md). The device confirms SCS and CFI are disabled and exposes the stock module vermagic, but exact `Module.symvers`, matching kernel build artifacts, signing requirements and KDP/DEFEX source compatibility are not established. No custom module was loaded; a vermagic-only build is not accepted as safe.


## KSU-only recovery profile — 2026-12-25

The Termux init entrypoint defaults to KSU-only recovery. If an existing KernelSU su provider is active, it uses --check-only and does not invoke ksud late-load or a module lifecycle. If KSU root is absent, it can use the verified DirtyInit fallback to load the firmware-matched KSU LKM. It does not start optional OverlayFS/hosts/DISU/DNS/Sui integrations or change module enable/disable markers. Sui and NeoZygisk remain disabled.

To reattach approved services after KSU rollback:

    bash "$HOME/kit4initA145g/scripts/ksu-services-init.sh"

This KSU-aware wrapper uses the read-only KSU preflight and preserves the resolver UID boundary. Current-boot service restoration is verified; post-reboot automatic restoration remains NOT_PROVEN.

KernelSU's module manager remains available. Install and explicitly enable
future modules through KernelSU Manager; do not manually remove disable
markers. See docs/KERNELSU-ONLY-RECOVERY.md.

## KernelSU / NeoZygisk / Sui runtime acceptance

The SM-A146U KernelSU runtime and the pending NeoZygisk/Sui module activation state are tracked on feat/kernelsu-lkm-a146u. Use [scripts/verify-zygisk-runtime.sh](scripts/verify-zygisk-runtime.sh) for read-only device verification and [docs/ZYGISK-RUNTIME-ACCEPTANCE.md](docs/ZYGISK-RUNTIME-ACCEPTANCE.md) for activation gates and functional acceptance. Do not manually promote /data/adb/modules_update; KernelSU applies staged updates through its supported reboot lifecycle.


## KernelSU / NeoZygisk / Sui current-boot recovery

The canonical temporary-root reattachment entrypoint is:

```bash
bash "$HOME/kit4initA145g/scripts/ksuinit"
```

Run after SamsungRootKit and DirtyInit have been initialized when KSU is not yet active. The wrapper verifies KernelSU root with `su -M` first and runs the tracked `ksud late-load` preflight once per boot. If KSU root is absent, it validates DirtyInit UID 0 / `u:r:init:s0` and invokes the full `~/init` bootstrap. The tracked init loads the firmware-matched LKM through DirtyInit DEXEC and runs module lifecycle stages through KSU root. It does not rely on raw `insmod` or a kernel reboot.

See [KernelSU post-DirtyInit runbook](docs/KERNELSU-POST-DIRTYINIT.md) and [Zygisk/Sui acceptance checklist](docs/ZYGISK-RUNTIME-ACCEPTANCE.md). The latest device checkpoint has KSU root and late-load verified, with rish responding. Sui's supervisor still reports waiting for current-SystemServer injection; SystemServer/SystemUI injection and a fresh app permission prompt remain `NOT_PROVEN`. Before the targeted Zygote restart, WindowManager reported the device was not logically locked (`mKeyguardShowing=false`, `deviceLocked=0`). The restart request returned 0, but post-restart PID/marker/keypad verification is pending RDC reconnection.


## Optional DirtyInit boot watcher (2026-12-24)

An opt-in Termux:Boot watcher is available at [scripts/dirtyinit-watchdog.sh](scripts/dirtyinit-watchdog.sh). It checks the live `~/dirtyinit id` response every 30 seconds, requires UID 0 plus `u:r:init:s0`, waits for `~/init` and `~/ksuinit`, then dispatches `ksuinit` once per boot with a persistent attempt marker. It does not initialize DirtyInit itself, modify module state, or request a reboot. The Termux:Boot launcher is installed on the device at `~/.termux/boot/20-dirtyinit-watchdog`; the daemon is not running now and its next-boot execution is not yet verified. See [the watcher runbook](docs/OPTIONAL-DIRTYINIT-BOOT-WATCHER.md).

Validation added: `tests/dirtyinit-watchdog.test.sh` covers the identity gate, init-entrypoint gate, one-shot marker, idempotency, and invalid-mode rejection. On-device syntax and all three regression suites passed on 2026-12-24. The launcher syntax and executable mode were verified after installation.


### Sui current-boot gate — 2026-12-24
NeoZygisk reports its monitor and Zygote64 healthy and lists Sui as its active module, and KernelSU reports both modules enabled. However, the Sui supervisor is still waiting for injection into the current SystemServer. Its persisted handoff boot ID is stale relative to the current kernel boot ID. Sui Binder/permission acceptance remains NOT_PROVEN. No framework restart or reboot was attempted; see [current-boot Sui diagnosis](docs/ZYGISK-RUNTIME-ACCEPTANCE.md).


KernelSU/Sui follow-up: KernelSU source for this device branch defaults non-root apps to Umount Modules ON. SystemServer/Settings UID 1000 and SystemUI UID 10061 are the narrow profiles to inspect; the proposed correction is to turn Umount Modules OFF for only those UIDs while keeping the global default ON. This remains unapplied pending manager-only profile configuration. No reboot has been performed.


## Current engineering update — 2026-12-24 16:38 EST

### Sui / KernelSU App Profiles

- KernelSU Manager now has Custom App Profiles saved for UID 10061 (android.uid.systemui, 3 packages) and UID 1000 (android.uid.system, 43 packages). Umount modules is OFF for those two shared UIDs; Superuser/root remains OFF for both.
- Global "Umount modules by default" remains ON. The UID 1000 exception necessarily covers all 43 packages sharing that UID, not only Settings; this is the narrowest available UID-level boundary that also covers SystemServer.
- These settings are saved, but the current SystemServer has not been reinjected. Sui supervisor still waits for current-SystemServer Zygisk injection, the saved handoff boot ID is stale, and Termux rish reports "Server is not running". Sui Binder/permission acceptance remains NOT_PROVEN. See docs/ZYGISK-RUNTIME-ACCEPTANCE.md.
- No framework restart or reboot was performed. Soft reboot remains gated on separate explicit user approval.

### DirtyInit watcher

- The optional watcher daemon is running in the current boot, logging WAITING_FOR_DIRTYINIT every approximately 32 seconds while ~/dirtyinit returns Permission denied.
- The Termux:Boot package and launcher are installed. Termux:Boot's documented one-time first launch from its app icon is still pending, so automatic execution on a future boot is not yet proven.
- No KSUINIT dispatch has occurred in this boot because DirtyInit has not passed its identity check.

### Automatic KernelSU module activation

- New post-fs-data policy script and regression tests are committed. On KernelSU's samsung-v2.2 source order, common post-fs-data.d hooks run before modules_update rotation; the policy clears staged disable markers for new modules/active updates while preserving a user's existing disabled state and pending removals.
- All new tests and the existing ksuinit, preflight, and watcher suites pass on the device.
- The live hook is installed at /data/adb/post-fs-data.d/00-broccoli-auto-enable-modules.sh (0755, adb_data_file SELinux label); its SHA-256 matches the repository script and production dry-run returned 0. Live post-fs-data execution remains NOT_PROVEN until the next boot.
- See docs/KERNELSU-AUTO-ENABLE-MODULES.md. Live post-fs-data activation remains NOT_PROVEN until installation and a future boot.



Sui's current SystemServer injection remains the final critical blocker: the supervisor still waits for a current-boot Zygisk callback, and the handoff marker is stale. The root Shizuku server/rish shell works (UID 0, u:r:ksu:s0), but the SystemUI permission dialog and allow/deny flow are not yet accepted. The two KernelSU mount-profile exceptions are saved; only a separately approved soft reboot can create the new SystemServer fork needed to verify the integrated Sui path.


### Latest verification

- On-device regression: all four suites passed (ksuinit, preflight, DirtyInit watcher, auto-enable module policy).
- GitHub Actions Run #84: 4/4 jobs passed — https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51673057537.
- Live auto-enable hook is installed and production dry-run passes; actual post-fs-data execution is pending the next boot.
- Sui's rish root-shell path is working. Sui SystemServer/SystemUI injection and permission UI are still pending a new Zygote/SystemServer fork. No reboot has been performed.


### Recovery boot incident investigation — 2026-12-24

- Initial unprivileged assessment was NOT_PROVEN; this statement is superseded by the privileged recovery evidence section appended below. RDC root has since recovered the Samsung RescueParty and SystemServer crash records.
- Inspected all three Termux:Boot launchers. They start a Bash DirtyInit watcher, an overlay backup/runsvdir service tree, and a Python core automation loop. None directly invokes a JAR or app_process.
- ART emitted repeated short-lived app_process messages reporting Samsung boot.oat OAT version mismatch (expected 0x32373900, got 0x32373500), imageless fallback, and System.exit status 0. These messages overlap repeated RDC/rish diagnostics and are not proof of a recovery trigger.
- Fixed the DirtyInit watcher stale-lock bug: lock owner now records boot ID/PID and prior-boot or legacy empty locks are reclaimed safely. Device regression test passes, including stale-lock recovery.
- See docs/INCIDENT-2026-12-24-RECOVERY-BOOT.md. Android Developer Verification 24-hour wait is a separate anti-coercion safeguard; setenforce 0 does not bypass it. ADB APK installs are unaffected per Android documentation.

## Recovery incident findings — 2026-12-24 17:55 EST

Privileged RDC collection narrowed the recovery incident to a Samsung bootchecker RescueParty path. Recovery logs contain prompt_and_wipe_app_data and reason=RescueParty by bootchecker; the inspected log shows no completed data wipe.

Dropbox records a fatal Android system_server exception at 16:54:17 EST in Accessibility FlashNotificationsController: camera flash notification attempted setTorchMode for invalid camera ID 0. A MediaTek camerahalserver native SIGSEGV/null dereference was recorded at 16:44:50 EST in proprietary ISP/NVRAM/pipeline libraries. The camera HAL was healthy again in the current boot. The evidence supports a likely chain from camera HAL failure to invalid camera ID, fatal SystemServer exception, and Samsung bootchecker recovery; the exact underlying HAL defect and complete bootchecker decision chain remain NOT_PROVEN. Repeated linker messages claim libudf.so is missing, but the library exists in the current vendor filesystem; linker namespace resolution remains under investigation.

A reversible accessibility mitigation moved notification feedback from camera flash to screen flash: camera_flash_notification=0, screen_flash_notification=1. Original values (1/0) are backed up in the Termux home cache for restoration after camera stability is established. No reboot was requested.

Current boot ID remains ec50fed3-cff5-4ffd-b487-19e641ce13cb. RDC su verifies UID 0 in u:r:ksu:s0; SELinux is Permissive; KernelSU LKM/root and late-load pass; DirtyInit watcher dispatched ksuinit successfully (rc=0). NeoZygisk and Sui remain enabled. /data/adb/modules_update is empty. All six device regression suites pass: KSUINIT, DirtyInit watchdog, KernelSU preflight, auto-enable module policy, init ordering, and Zygisk verifier. GitHub Actions run #51679268162 completed 4/4 jobs successfully.

See docs/INCIDENT-2026-12-24-RECOVERY-BOOT.md. No vendor library, framework binary, boot image, recovery partition, or module state was modified.

Follow-up observation at 17:58 EST: current camerahalserver PID 1179 has /vendor/lib64/libudf.so mapped and shares PID 1's mount namespace. The camera-flash-to-screen-flash workaround is active; both camera HAL services remain running. A separate dnsmasq busy-loop/resource anomaly (approximately 95% of one core) was observed and is not attributed to the recovery incident. DNS/firewall state was preserved pending isolated diagnosis.


## Sui integration — 2026-12-24

Sui v13.5.4.3 build 619 is installed and its supervisor is running, but the current SystemServer injection marker is stale. Diagnostics show the KernelSU per-app Umount-modules policy is already disabled for UID 1000 and UID 10061; that suspected blocker is ruled out. KernelSU manager identity is valid (manager UID 10407, flags 0x7).

The actual lifecycle gap is that the late-loaded bootstrap ran `ksud late-load` without explicitly triggering KernelSU's `post-fs-data` event, which starts NeoZygisk's monitor. The branch now runs post-fs-data once per boot before late-load, reconciles a missing post-fs-data marker independently of the late-load marker, and reports separate monitor, current-SystemServer injection-marker and rish acceptance gates. GitHub Actions run [#51685971542](https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51685971542) passed all four jobs, including Shell/Python regressions and the LKM/DEX/libksud builds. Run #51686171903 is queued with an additional negative test proving that enabled kernel_umount blocks Sui readiness. Device verification remains pending: the NeoZygisk monitor was started manually, but the final Zygote tracer state and Sui Binder/rish service are not yet confirmed. See [Sui/NeoZygisk investigation](docs/KERNELSU-POST-DIRTYINIT.md).


NeoZygisk additionally requires the separate global KernelSU `kernel_umount` feature to be disabled; this is not the per-app `umount_modules` profile setting. Per-app unmount remains false for UID 1000 and 10061. The preflight now records `zygisk-ptrace64 status`, `ksud feature list`, `feature get kernel_umount`, and `feature check kernel_umount` so module ownership and runtime value are observed before any change. The global KernelSU `kernel_umount` feature was explicitly disabled and verified disabled; per-app `umount_modules` remains false for UIDs 1000 and 10061. The installed NeoZygisk v2.4 tracer does not expose the newer `stage late-load` interface. Do not experiment with `trace <pid>`: the v2.4 source can SIGKILL the target when injection fails. See [the pinned late-load candidate and safety gates](docs/NEOZYGISK-LATE-LOAD-CANDIDATE.md).


Device transport note: RDC currently reports the SM-A146U Offline with a stale last-seen timestamp. No new boot ID or recovery record is available, so a reboot is not confirmed. The outstanding foreground trace 842 command has an unknown final state. The next device session must reconcile that process, inspect NeoZygisk status and the global kernel_umount feature, then use the documented trace <current-SystemServer-PID> --system_server mode only after prerequisites pass.


Latest CI run [#51686349055](https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51686349055) passed all four jobs: Shell/Python regressions (including the kernel_umount negative gate), SM-A146U KernelSU LKM, DEX loader JAR, and libksud.so. RDC is Offline with stale last-seen; no new boot or recovery record has been confirmed.


## NeoZygisk late-load compatibility candidate — 2026-12-24

The installed NeoZygisk v2.4 build 289 lacks the `late-load.sh` entrypoint and `stage late-load` tracer command. Upstream commit `cc0bbba7c2e0215b0f3fe1fb27e2ee88ade9e688` contains the late-load implementation and KernelSU `kernel_umount` ownership metadata. A pinned GitHub Actions build now produces a checksum-verified install candidate without modifying the live device. See [candidate build and acceptance gates](docs/NEOZYGISK-LATE-LOAD-CANDIDATE.md) and [the workflow](.github/workflows/neozygisk-late-load-build.yml).

Current live checkpoint: boot ID `c88374ad-3507-441b-a3d2-6781bd37913c`, SystemServer PID 1532, SELinux Enforcing. Sui 13.5.4.3 build 619 and NeoZygisk v2.4 build 289 are installed; Sui supervisor still waits for current-SystemServer injection. The correct Sui rish wrapper is `/data/adb/modules/zygisk-sui/rish` (not the previously probed `bin/rish` path). Binder/rish acceptance remains NOT_PROVEN. No module replacement, framework restart, or reboot has been performed.


## NeoZygisk candidate build and staging — 2026-12-24 18:58 EST

- GitHub Actions run [#51689143851](https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51689143851) completed successfully: pinned upstream NeoZygisk commit `cc0bbba7c2e0215b0f3fe1fb27e2ee88ade9e688`, release/debug build, arm64 package-layout checks, late-load script check, and artifact upload all passed.
- Artifact ID: `17808914838`; outer artifact SHA-256: `18b79d7b74a197959cb079a2c61b42f43e97b6034f3df4eaf3d7259edeb945e0`.
- Inner install ZIP: `NeoZygisk-v2.4-301-cc0bbba-release.zip`; SHA-256: `35897810c6f221ca6a687dcc9aeea82c5e7a2782aae3b2a67d45e494a8de5011`.
- The package was downloaded to the device and both the outer artifact and inner ZIP were checksum-verified. KernelSU accepted the install command and placed the candidate in `/data/adb/modules_update/zygisksu`; registry reports `update=true`. The current active payload still reports tracer `v2.4-289-08080ef-release`, and its active directory lacks `late-load.sh`. The installer printed “Applying without a reboot”, but KernelSU did not complete hot activation; do not claim the candidate is active.
- Existing v2.4-289 active module backup SHA-256: `9ea73fd2fb9f3b4352b93658f062b4fda9932fc0c847dff2b6c91bedc2c1c3c3`.
- Candidate, Actions artifact, backup, checksum manifest, provenance and device-state record are preserved on external SD at `/storage/3639-6563/Broccoli/Kit4initA145g/NeoZygisk-candidates/2026-12-24`.
- Current boot ID remains `c88374ad-3507-441b-a3d2-6781bd37913c`; SystemServer PID remains `1532`; SELinux remains Enforcing. No reboot or framework restart was performed. Sui Binder/rish remains NOT_PROVEN; the supervisor still waits for current-SystemServer injection.


### Post-staging verification — 2026-12-24
- Device read-only verifier: `pass=14 not_proven=7 fail=0`. It correctly distinguishes the staged v2.4-301 candidate from the still-running v2.4-289 tracer and reports current SystemServer/Sui Binder acceptance as NOT_PROVEN.
- KernelSU LKM/DEX/libksud/script CI run [#51690252206](https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51690252206): **4/4 jobs successful**.
- No framework restart or reboot. The candidate remains staged for KernelSU-supported activation; external-SD rollback archive is verified.


## Activation follow-through — 2026-12-24 19:08 EST

- KernelSU `ksud late-load` promoted the previously staged NeoZygisk v2.4-301 package from `modules_update/zygisksu` into the active `modules/zygisksu` directory. Registry changed to `update=false`; active tracer version verified as `NeoZygisk Tracer v2.4-301-cc0bbba-release`.
- KernelSU late-load reloaded its saved feature configuration and changed `kernel_umount` from the runtime value 0 back to persisted value 1. Corrected by setting `kernel_umount=0`, running `ksud feature save`, then `ksud feature load`; read-back verified disabled. Persisted `/data/adb/ksu/.feature_config` SHA-256: `9039e65533bdf00f2bd2f7ea831023be993bc2d78c49fd9529ece7745e792df5`. This prevents a later late-load from silently reapplying the previous saved value of 1.
- The prior v2.4-289 monitor survived module promotion with its executable and working directory deleted, still holding ptrace on init. Its own mapped executable was used for the supported `ctl exit`; this returned `command sent`, and `/proc/1/status` then showed `TracerPid: 0`.
- Running the new v2.4-301 `hotinstall.sh` then succeeded: it started the new monitor and reported `the new monitor is armed; zygote keeps the running injector until it restarts`. This avoids a full device reboot.
- Running the new `service.sh` stage under the KernelSU caller environment then returned `a zygote carries our library without hooks, which only a restart clears` and `restarting zygote`. The upstream release logic performs a userspace zygote stop/start asynchronously; it does not issue `reboot`. A follow-up runtime collection command was interrupted by that userspace restart and remains pending as of this note.
- **Still pending:** post-restart Zygote/SystemServer PIDs, Sui supervisor/Binder service, `rish` round-trip and UI allow/deny acceptance. No claim of successful Sui injection is made yet. The device kernel boot ID had not changed at the last completed checkpoint; check it again after the userspace restart settles.


### Latest NeoZygisk activation record (2026-12-24)

See [late-load activation and persistence record](notes/neozygisk-activation-20261224.md). KernelSU promoted NeoZygisk v2.4-301, the replacement monitor was armed, and the service stage requested an Android userspace Zygote restart. RDC is now offline, so post-restart injection, Sui Binder/rish, and final feature-state readback remain `NOT_PROVEN`. The `kernel_umount=0` value was explicitly saved and reloaded before the restart request; recheck it on reconnect.


### Post-boot root bridge status (2026-12-24)

The latest live RDC/Shizuku probe found Android boot completed and SELinux enforcing, but Termux's su wrapper could not find an executable root backend and /proc/modules did not list kernelsu/zygisk. Shizuku rish is UID 2000 shell, not root. See [post-boot root bridge status](notes/postboot-root-bridge-status-20261224.md); the prior NeoZygisk activation record remains historical and does not prove post-boot persistence.

## Local NetHunter RustDesk (feature branch)

The local-only RustDesk Server OSS implementation for the SM-A146U is developed on [`feat/nethunter-rustdesk-local`](https://github.com/onnxscibroccoli/kit4initA145g/tree/feat/nethunter-rustdesk-local). See [the deployment runbook](docs/NETHUNTER-RUSTDESK-LOCAL.md), [the 2026-12-26 Android memory/RDC investigation](docs/ANDROID-MEMORY-RDC-INVESTIGATION-20261226.md), [Termux service manager](scripts/nethunter-rustdesk-local.sh), and [checksum-verified ARM64 server installer](scripts/nethunter-rustdesk-install-server.sh), plus the [Kali ARM64 desktop-client installer](scripts/nethunter-rustdesk-install-client.sh). The PRoot permission helper changes directory group access only and keeps a restore manifest. This feature is isolated from the baseline `~/init` and does not enable external RustDesk access.

## Android RustDesk and process-pressure follow-up — 2026-12-26

Fresh SM-A146U verification, Android consent gates, OOM guard measurements and RDC process reconciliation are recorded in docs/ANDROID-RUSTDESK-FOLLOWUP-20261226.md. The local RustDesk host daemon, IPC, password mode, rendezvous/relay, TigerVNC :1 and XFCE desktop are verified. The Android peer reaches Connected, waiting for image; this confirms connection establishment, not video delivery. The five-minute XFCE/VNC desktop soak now passes 30/30 samples with zero failures, but it is not a RustDesk video-session soak. The first frame remains blocked by the verified SysV shmget ENOSYS capture defect pending the patched ARM64 library build and deployment. Android first frame, input, reconnect and reboot persistence remain NOT_PROVEN. Keep PR #10 in draft.
### RustDesk PRoot IPC/password correction — 2026-12-26

The first password command did not persist because Kali PRoot had no discoverable RustDesk per-user --server IPC process. The feature branch now starts the --server process before the GUI, validates the IPC socket via /proc/net/unix, and includes a hidden-input Termux password helper that requires RustDesk's Done! acknowledgement and persisted-config verification. Current device status: daemon and IPC are running; permanent password is configured and verified in password approval mode; Android/Kali rendezvous and relay values and public-key fingerprints match. The Android peer reaches the connected/waiting-for-image state, but first-frame delivery remains NOT_PROVEN. See docs/ANDROID-RUSTDESK-FOLLOWUP-20261226.md.
## NetHunter RustDesk chroot supervisor (2026-12-26)

RustDesk's Linux root-management CLI compares canonical /proc/<pid>/exe paths when routing password changes to the active --server IPC process. Under this PRoot setup, /proc/<pid>/exe resolves to the PRoot launcher (prooted-*), so the CLI reports that no matching --server process exists. The fix is to run only the RustDesk daemon and GUI through the KernelSU-backed Kali chroot, with the rootfs /proc bind-mounted; keep the VNC desktop itself in PRoot.

- Start desktop + chroot daemon + GUI: ~/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-start.sh start
- Inspect state: ~/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-start.sh status
- Set/verify a permanent password (hidden local prompt): ~/set-rustdesk-password.sh
- Stop RustDesk processes and the VNC display: ~/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-start.sh stop

The VNC display is :1, bound to localhost only. The hbbs/hbbr rendezvous and relay services remain separate Termux runit services and loopback-firewalled. Do not run rustdesk --server from the PRoot xstartup script; it is desktop-only now.

Current runtime evidence: chroot daemon and main IPC are running; RustDesk CLI --option reads for rendezvous, relay, approval mode, and verification method succeed. The permanent password is configured and verified in password approval mode. The Android app reaches the peer's connected/waiting-for-image state; authenticated video delivery and the first rendered frame remain NOT_PROVEN.


## Kali XFCE desktop restoration — 2026-12-26

The managed VNC xstartup now refreshes GdkPixbuf/MIME/icon caches, selects Adwaita, removes the stale panel plugin reference, and launches a D-Bus-backed XFCE session plus its core clients. X11 checks show xfce4-session, xfwm4, xfce4-panel, xfdesktop, xfsettingsd, Thunar, and the RustDesk tray; an xfce4-terminal smoke window rendered. The five-minute XFCE/VNC host-process soak passed 30/30 samples, and a controlled runit stop/start restored the full desktop with exactly one VNC PRoot launcher. RustDesk Android first-frame delivery remains NOT_PROVEN until the separate SysV shared-memory capture patch builds and is deployed. See [the full XFCE/RustDesk restoration report](docs/KALI-XFCE-RUSTDESK-DESKTOP-20261226.md).


## Current RustDesk first-frame continuation — 2026-12-26 14:57 EST

- Live RustDesk desktop service status: server RUNNING; main IPC, AppIndicator and GUI READY; TigerVNC :1 / X11 1280x720 READY; loopback ports 5901, 21116 and 21117 reachable; exactly one VNC PRoot launcher.
- Corrected desktop soak: tests/nethunter-rustdesk-soak.py completed 30/30 samples over five minutes with zero failures. All required RustDesk/VNC/XFCE processes retained stable PIDs. Three sampled XWD framebuffer captures each measured 3,689,579 bytes. This verifies the XFCE/VNC desktop pipeline, not RustDesk video delivery.
- The native RustDesk 1.5.5 library remains stock and unchanged. Its verified SHA-256 is 53c70c2e9f470ac4411cf340097e861f145504d7d1f6fe2024579b7bb623dc5c. KSU/chroot SysV shmget remains -1 / errno 38 / ENOSYS.
- Grok Bot commit 8cb3fda corrected missing vpx.pc and dynamic codec linkage in the fast workflow, and moved ARM64 codec metadata out of the x86_64 bridge-generation job in the full workflow. The revised workflows stage PIC static libyuv, libvpx, libaom and libopus archives and reject those codec shared objects in DT_NEEDED.
- Fast ARM64 build 51999396288 and full build 51999396334 failed at compile because the workflow disabled the upstream-required scrap/wayland module (28 E0433/E0432 errors). The corrected workflow now preserves that feature, uses Ubuntu 24.04 ARM, and installs GStreamer/Wayland build dependencies. Static validation 51999401274 and follow-up validation 52000941715 passed. The corrected native build has not yet run; no custom library is installed.
- Next gate: verify the completed artifact's SHA-256, AArch64 ELF identity, DT_NEEDED and XCB GetImage linkage; then deploy only through the guarded library installer with the verified stock rollback. Require a fresh Android first frame before input, reconnect or session-soak acceptance. PR #10 remains draft.


## RustDesk CI compile diagnosis and second-stage correction — 2026-12-26

The first Grok-corrected codec builds reached Rust compilation, then both failed with 28 E0433/E0432 errors: the workflow had removed the upstream scrap/wayland feature to avoid GStreamer/PipeWire build dependencies, but RustDesk 1.5.5 unconditionally references scrap::wayland from its Linux source (including flutter_ffi.rs, server/wayland.rs, ipc.rs, display_service.rs, uinput.rs, rdp_input.rs and input_service.rs). X11 is the runtime desktop backend, but that does not make the upstream Wayland module optional at compile time.

The next workflow revision restores the exact upstream scrap dependency feature, installs GStreamer and Wayland development headers, verifies their pkg-config metadata, and checks the resulting artifact with ldd. The installed stock library's existing DT_NEEDED set already proves the Kali rootfs has compatible GStreamer, gstapp, gstvideo, gstallocators, DBus and Wayland runtime libraries.

The Ubuntu 22.04 ARM runner also reproduced the libunwind-dev dependency conflict previously reported for GitHub-hosted Jammy runners; the build jobs now move to Ubuntu 24.04 ARM and explicitly install libunwind-dev. See openFrameworks issue #8543 for the same Jammy runner issue and its 24.04 workaround: https://github.com/openframeworks/openFrameworks/issues/8543.

Both first native builds (#51999396288 and #51999396334) are FAILED. The corrected workflows, including the preserved upstream Wayland compile feature, GStreamer headers, Ubuntu 24.04 ARM runner, static codec metadata and ldd checks, were pushed in commit 0332ee5; fresh native runs are pending. The stock RustDesk library remains installed and unchanged. First-frame delivery remains NOT_PROVEN.


## Current RustDesk engineering checkpoint — 2026-12-26

- Capture root cause: SysV shared memory is unavailable (`shmget=ENOSYS`); X11 framebuffer capture itself works. The XCB GetImage fallback has compiled in the fast ARM64 workflow and its XCB undefined symbols are present in the artifact.
- Do not deploy the older fast artifact from #52001396327: its ZIP lacks the expected `ldd.txt` and complete manifest. Wait for a corrected artifact with dependency audit, then run `ldd` inside the Kali rootfs before swapping.
- Install/rollback hardening is committed on this feature branch: XCB symbol and libxcb resolution checks, clean-stop gate, full supervisor health gate, and explicit stock-library rollback. Static tests and the dedicated shell-static workflow are committed; independent execution is pending.
- The phone RDC endpoint is unresponsive. No device-side changes were made after the endpoint began timing out. Preserve the current stock library and existing desktop/relay services until RDC reconnects.
- Detailed checkpoints: `docs/RUSTDESK-ENGINEERING-CHECKPOINT-20261226.md`, `docs/RUSTDESK-CI-ARTIFACT-AUDIT-20261226.md`, `docs/RUSTDESK-INSTALL-GUARD-HARDENING-20261226.md`, and `docs/KALI-XFCE-RUSTDESK-DESKTOP-20261226.md`.

The KX-v1 server build now also pins the vendored static OpenSSL feature and ships an on-device artifact verifier: [vendored OpenSSL patch](patches/rustdesk-server-kxv1-vendored-openssl.patch), [artifact verifier](scripts/verify-rustdesk-server-kxv1-artifact.sh). Installer/supervisor stop, swap, rollback, path and live-map gates have been hardened and pass the expanded static acceptance suite. The KX-v1 server artifact is still pending; no hbbs/hbbr binaries have been replaced.

The server build also pins the stale Ed25519 lock entry to the currently used compatible pair (ed25519 1.5.3 / signature 1.6.4), verifies Cargo metadata in locked mode, and retains the vendored static OpenSSL path.


## RustDesk Android ↔ Kali live-session verification — 2026-12-26

**First frame, touch, and keyboard are now VERIFIED_BY_EXECUTION.** The Android RustDesk client displays the Kali XFCE desktop; remote touch opened the XFCE Applications menu; a remote keyboard command executed in the Kali UID-0 terminal. The session remained foreground and visible for a 20-second hold.

The working client transport setting is **Use WebSocket = OFF**. With it disabled, the Android client established a direct loopback TCP peer connection; `ALWAYS_USE_RELAY=N`. The server key and loopback ID/relay configuration were not changed.

The live PTY repair created `/dev/ptmx -> pts/ptmx` and mounted devpts inside the Kali rootfs, allowing the root terminal to open. The mount is not yet startup-persistent. Xvnc/XFCE remains PRoot because Samsung DEFEX SafePlace blocks the chroot desktop path; RustDesk host and root terminal use the kernel chroot. Do not force or bypass the blocked desktop path.

The guarded baseline found `/data` at **98% used / ~1.39 GiB free**. Low-memory remediation and reboot testing are paused until at least 2 GiB are free and usage is below 90%. The current session is working; reboot persistence and a five-minute soak remain NOT_PROVEN.

Detailed evidence and remaining gates: [RustDesk Android ↔ Kali acceptance report](docs/RUSTDESK-ANDROID-KALI-ACCEPTANCE-20261226.md). This update supersedes earlier first-frame NOT_PROVEN notes for the current live session only.


## Manual post-reboot RustDesk/Kali initialization

After SamsungRootKit and the manually started DirtyInit relay are ready, open Termux and run `~/initrdknh`. This entrypoint runs the existing `~/init` bootstrap first, then explicitly authorizes and starts the RustDesk/Kali desktop supervisor for the current Android boot. It is not installed in Termux:Boot or any Android boot receiver; a new boot requires a fresh manual invocation. See [docs/MANUAL-INITRDKNH-RUSTDESK.md](docs/MANUAL-INITRDKNH-RUSTDESK.md).


## Android storage and browser automation audit

The current Termux/Kali filesystem inventory, duplicate-rootfs safety gate, storage recovery requirements, Firefox ESR plan, and Grasshopper/Playwright integration findings are tracked in [docs/ANDROID-STORAGE-BROWSER-AUDIT-20261226.md](docs/ANDROID-STORAGE-BROWSER-AUDIT-20261226.md).


## Firefox ESR and Android mobile-network path — 2026-12-26

**Network path: VERIFIED_BY_EXECUTION. Firefox page rendering: NOT_PROVEN.**

- Installed Kali ARM64 package `firefox-esr` version `153.8.0esr-2` in `/data/local/tmp/kali/rootfs`.
- Firefox ESR is running in the existing Kali X11 desktop (main process observed as PID `32069`; a `1280x669` Firefox window was present on display `:1`).
- Android modem properties reported `LTE` and operator `Verizon`.
- DNS resolution for `example.com` succeeded from inside the Kali chroot.
- HTTPS HEAD to `https://example.com` returned `HTTP/2 200` from inside the Kali chroot; the Android/Termux host HTTPS check also returned `HTTP/2 200`.
- A chroot shares the Android host network namespace; no separate cellular modem passthrough, proxy, VPN, or APN configuration is required for ordinary outbound traffic. No proxy settings were added to Firefox.
- The active Android default transport (cellular versus Wi-Fi) was not independently established: the non-root Termux Settings query was denied, and the available connectivity dump did not expose a readable transport record. LTE radio availability is confirmed, but cellular-only routing remains `NOT_PROVEN`.
- A browser-level page-load confirmation remains `NOT_PROVEN`: the GUI navigation attempt did not yield a verifiable page title, and a separate headless screenshot smoke test timed out without producing an image. The successful chroot HTTPS probe confirms the network path, not Firefox's rendered page. Firefox's existing GUI process remained running after the test. Keep the RustDesk server, desktop supervisor, and rendezvous/relay services untouched while completing that final UI check.



## Firefox ESR cellular connectivity root-cause repair — 2026-12-26

**Android cellular + Kali HTTPS: VERIFIED_BY_EXECUTION. Firefox no-proxy profile repair: VERIFIED_BY_EXECUTION. Firefox rendered-page visual acceptance: NOT_PROVEN pending peer-side inspection.** The Android active default network was Verizon `MOBILE[LTE]` (network 100, `TRANSPORT_CELLULAR`, `VALIDATED`) on `rmnet1`, with default IPv4 route via `100.66.0.1`. Tests run inside the Kali chroot returned DNS records and `curl -IL https://example.com = HTTP/2 200`; `wget --spider` returned `HTTP/1.1 200 OK`. The mobile network and Kali TCP/IP/DNS/TLS path were therefore healthy.

The fault boundary was Firefox's proxy selection. The active profile had no explicit proxy override; the minimal Kali desktop has no `gsettings` executable and logs a missing `/etc/dconf/db/local`, so relying on system-proxy integration is unsafe. The active profile now persists `user_pref("network.proxy.type", 0);` in `user.js` (direct connection / no proxy); Firefox's generated `prefs.js` confirms the setting was applied. Firefox was relaunched in the existing X11 :1 display with `https://example.com` as its initial URL. RustDesk services and routing were left untouched. The profile backup remains at `/data/local/tmp/kali/rootfs/tmp/firefox-profile-backup-20261226-0258/profile`. See [the detailed Firefox cellular-network root-cause report](docs/FIREFOX-MOBILE-NETWORK-ROOT-CAUSE-20261226.md). The remaining gate is a peer-side visual confirmation that the page rendered; do not mark browser rendering passed until that is observed.


## Firefox real-site network verification correction — 2026-12-26

This section supersedes the earlier example.com-only diagnostic claims above. Real public sites were tested from inside the Kali rootfs: Google, Wikipedia, and Cloudflare each returned HTTP 200 over HTTPS; Google and Wikipedia full response bodies downloaded successfully. Measured DNS, TCP, and TLS timings are recorded in [the corrected Firefox diagnostics report](docs/diagnostics/2026-12-26-firefox-network.md).

The rootfs network stack is not the cause of the general connectivity failure. Firefox's active profile has direct-connection mode configured (network.proxy.type=0), but the GUI screenshot still showed a blank page and no successful Google/Wikipedia render has been captured. Therefore Firefox's browser-specific root cause and rendered-page acceptance remain NOT_PROVEN. The prior README claim that proxy selection was a confirmed root cause is not supported by this test evidence and must not be treated as established. Cellular-only routing also remains NOT_PROVEN in this diagnostic pass because the active default transport was not independently checked. RustDesk services were not intentionally stopped or restarted.


## Android runtime reliability (2026-12-28)

Live LMKD, RustDesk listener/firewall, and Firefox diagnostics are tracked in [the runtime reliability report](docs/RUSTDESK-FIREFOX-RUNTIME-RELIABILITY-20261228.md). The report distinguishes verified device evidence from source-only changes and remaining NOT_PROVEN checks. Do not treat the OOM-priority hardening as active until the runit guard is restarted and its effective `oom_score_adj` values are read back.

## Kali desktop launchers and reboot recovery

The canonical Kali desktop start reconciles Firefox's Xauthority/profile ownership plus the Firefox, Kali Terminal, and Android Root Terminal launchers. `krdnh` now validates devpts PTY permissions and remounts inherited mounts in place when options are unusable. See [Kali desktop launcher reboot reliability](docs/KALI-DESKTOP-LAUNCHER-REBOOT-RELIABILITY-20261229.md). After the normal KSU reattach, the supported sequence remains `~/init` followed by `~/krdnh`.


## Firefox online-state and automatic startup correction — 2026-12-29

Firefox's PRoot profile now pins network.manage-offline-status=false and network.online=true. A fresh-profile A/B test rendered Example Domain while the same Kali UID's DNS and HTTPS probes passed, isolating the browser failure to Firefox offline/link-state handling rather than Android routing or TLS. The canonical desktop start now performs a Kali-UID HTTPS preflight, opens Firefox, and waits for the page title before reporting READY. The launcher also restores minimized Firefox windows. See docs/KALI-DESKTOP-LAUNCHER-REBOOT-RELIABILITY-20261229.md.

The current-boot Broccoli DNS service marker was separately found stale while SELinux was Enforcing. This change does not silently change SELinux or claim the filtering DNS stack is active; that remains an explicitly gated init task.


## Final Firefox browser acceptance — 2026-12-30

Firefox's PRoot offline/link-state issue is now VERIFIED_BY_EXECUTION on the live SM-A146U desktop. The Kali UID 100000 profile pins network.manage-offline-status=false, network.online=true, direct connection (network.proxy.type=0), and the tested system resolver (network.trr.mode=5). The canonical ~/init → ~/krdnh path runs a certificate-verified HTTPS preflight, opens/restores Firefox at https://example.com, and waits for the rendered Example Domain window title before reporting READY. Firefox remained running after ~/krdnh exited, and live X11 windows showed rendered Google/Example Domain content. No network toggle or manual proxy setting is needed.

The previous GitHub BIST failure was in the devpts test fixture, not the device mount path. The hermetic fixture now models valid devpts options and verifies an inherited mode=600,ptmxmode=000 mount is remounted in place without creating a duplicate. Local Kali PRoot results: KRDNH_BIST=PASS and ALL_TESTS_PASSED; GitHub CI must be rerun on the pushed commit before CI is called green. Physical handset reboot acceptance remains NOT_PROVEN.

The Android Root Terminal is a separate DISU-dependent feature. Its broker socket was unavailable on this boot while SELinux was Enforcing; this Firefox repair did not bypass the broker, relax its default-deny policy, or claim that terminal path is functional.


GitHub validation for PR #22 is green: NetHunter RustDesk static validation run 52653974756 (run number 216), commit c7ea4768bf6020f560f368892d031256ff6540fa, completed SUCCESS across all workflow steps, including ShellCheck and the unified BIST. A live Firefox navigation test also rendered Wikipedia and then Example Domain in the same running Kali browser window; the Wikipedia HTTPS request returned HTTP/2 200. PR #22 remains open; no physical Android reboot was performed, so reboot persistence is still NOT_PROVEN.

## Kali chroot device nodes and Firefox NSS

Firefox ESR's network failure in the Kali chroot was traced to an incomplete
/dev view: /dev/null was a regular file and /dev/zero, /dev/random, and
/dev/urandom were not usable character devices. NSS/Firefox then failed to
create socket transports (rv=804b0033, NS_ERROR_UNKNOWN_SOCKET_TYPE). This
was not a general Android cellular-route, DNS-resolution, or CA trust failure:
Kali curl already completed verified HTTPS requests.

The manual KSU services initializer now calls
scripts/ensure-kali-chroot-devices.sh after KSU root verification and before
DNS startup. Its root helper bind-mounts only Android /dev/null, /dev/zero,
/dev/random, and /dev/urandom into the existing Kali rootfs. It does not
restart RustDesk, unmount the chroot, alter firewall rules, or install a boot
hook. The hook runs only through the existing manual ~/init / ~/initrdknh path.

Firefox's existing profile is kept intact. Its user.js now pins
network.proxy.type=0 (direct connection) and network.trr.mode=5 (use the
rootfs resolver instead of Firefox DoH). The Kali resolver remains
1.1.1.1 and 1.0.0.1 while Broccoli DNS remains separately isolated and NOT_VERIFIED.
Do not redirect Kali to 127.0.0.1 until the Broccoli DNS listener on port 53
and its upstream have passed the DNS integration test.

Validation on 2026-12-26:
- KALI_CHROOT_DEVICE_BIND=PASS from the live root helper.
- KALI_CHROOT_DEVICE_NODES_STATIC=PASS.
- Firefox ESR rendered the Google home page in the RustDesk-visible X11 desktop
  using the preserved user profile.
- Firefox log count for rv=804b0033: zero after the device-node bind.
- The browser completed network requests (OnStopRequest status=0).
- Broccoli DNS startup is NOT VERIFIED: the existing IPv6-hosts integrity
  check rejected generated output hash
  425c3e713d5bae19b031bc8639c20c6a23e311a54647ba1824cbf45969a11ff4.
  The approved hosts source was not modified. The DoT proxy alone was observed
  on 127.0.0.1:5354; ports 53 and 5353 were not active at the time of the
  check. Firefox therefore stays on the direct rootfs resolver to avoid a
  dependency on an incomplete DNS stack.
- Reboot persistence has not yet been tested. The helper is wired into the
  next manual KSU init; no automatic boot launch was added.


### Kali Firefox network and shared ad-block hosts

The manual `~/init` flow first restores the Kali chroot device nodes required
for NSS/Firefox, then verifies and activates the approved Android hosts bind.
Immediately after the Android `/system/etc/hosts` SHA-256 is verified,
`scripts/ensure-kali-chroot-hosts.sh` bind-mounts that same file over
`/data/local/tmp/kali/rootfs/etc/hosts`. Kali's NSS configuration must retain
`files` in its `hosts:` lookup order, so blocked names are rejected locally
before DNS. After the full Broccoli DNS stack starts, `scripts/configure-kali-resolver.sh`
verifies that the Kali port-53 listener blocks both A and AAAA records for a
known advertising domain and resolves an ordinary domain. Only then does it
set `127.0.0.1` as Kali's primary resolver, retaining `1.1.1.1` and
`1.0.0.1` as failover so Firefox can still resolve ordinary sites if the
local listener is unavailable. If the DNS stack fails its checks, the helper
does not alter the existing resolver. The hosts bind and resolver setup are
re-established by the next manual `~/init` after reboot; no boot-time service
or automatic server launch is added.

The helper refuses to bind unless the Android source matches the approved
SHA-256 `127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`.
It does not replace the approved source, rewrite Kali's resolver, or bypass
Broccoli DNS integrity checks.


## Android app/process reliability

The bounded, runit-supervised Android OOM guard for Termux, ChatGPT, Chrome, RustDesk, Desktop Commander, and Firefox is documented in [the 2026-12-28 OOM guard report](docs/ANDROID-APP-OOM-GUARD-20261228.md). The guard is manually KSU-authorized, resource-gated, and does not disable LMKD.

The same manual `~/init` path now installs a user-space `broccoli-runtime-wakelock` runit service when Termux:API's `termux-wake-lock` / `termux-wake-unlock` commands are available. It holds a partial CPU wakelock while Termux runit is active and releases it on service stop; it does not require root, install a Termux:Boot hook, or disable LMKD. The OOM guard also protects `com.termux.api` at the process tier. Android battery-optimization exemption for Termux remains a separate device setting that must be verified.

## 2026-12-30 integration: retain the proven DISU and Firefox stack

This integration branch reuses the existing DISU DEX/JNI broker and Kali
`su` shim. The acceptance target remains an actual Kali-originated
`su -c 'id; id -Z'` result of Android host UID/GID 0 in
`u:r:toolbox:s0`; PRoot's emulated guest UID 0 is not sufficient.

The manual `~/init` path enters the existing KSU services initializer,
reconciles DISU, then starts the resolver through
`scripts/start-broccoli-dns-ksu-aware.sh`. That wrapper delegates resolver
startup only to `scripts/start-dnsmasq.sh`, which is the single owner of
both daemon launch paths. It enables the current-boot runit supervisor when
available; otherwise it starts/verifies DNSProxy before dnsmasq itself. This
prevents an unsupervised proxy from racing first-run runit installation. The
proxy source uses certificate-verified
Google and Cloudflare DoH in parallel over HTTPS/443 with
`SSL_CERT_FILE=$PREFIX/etc/tls/cert.pem`; it does not enable insecure TLS
or plaintext upstream fallback. The existing dnsmasq, Kali port-53 listener,
approved hosts source, and netd redirect topology are retained.

Kali PRoot and root/chroot resolver files are generated in this order:
`127.0.0.1`, `1.1.1.1`, `1.0.0.1`. The obsolete `::1` fallback was
removed because the Kali listener is IPv4 loopback only. The DNS regression
tests now check the exact IPv4 fallback policy and the tracked DoH launch path.

The Termux runit DNS installer is invoked only from the manual KSU `~/init` path by
`scripts/start-dnsmasq.sh` when Termux runit and dnsmasq prerequisites exist.
It installs service run scripts, writes `authorized_boot_id` only for the
current kernel boot, then removes each service's `down` marker. The run
scripts wait for that marker and use the certificate-verified DoH proxy.
Before returning READY, the launcher validates the existing proxy's exact
argv/CA configuration and the dnsmasq process argv, executable and config.
No Termux:Boot or Android boot receiver is added; a new boot requires the
normal operator-initiated init. If runit prerequisites are absent, the
guarded manual launch path is used without starting a competing daemon.

Firefox/DNS execution reports from 2026-12-28 are preserved in
`notes/dns-resolver-doh-hardening-20261228.md` and Issue #2
(REPORT-023 through REPORT-025). They record successful DoH, hosts filtering,
PRoot fallback, HTTPS, and browser reload/dwell tests on the cellular route.
Those are historical device observations. Current PR-branch source changes
have not yet been deployed or re-tested on the device; Wi-Fi and post-reboot
persistence remain `NOT_PROVEN`. Firefox profiles, sandbox flags, CA
certificates, the approved hosts file, and rootfs contents are not changed by
this source integration.

The DoH launcher also inspects an already-listening process on port 5354 before
reusing it. It requires both DoH endpoint arguments, parallel mode, and the
configured CA-bundle environment. An old DoT or wrong-CA listener is left
running and reported as a mismatch (exit 78); the script does not kill it or
silently treat it as healthy. A dedicated fake-proc regression test covers
valid DoH reuse, stale DoT rejection, and wrong-CA rejection.

The manual dnsmasq launcher also detects an existing port-5353 listener
before starting. It reuses only a listener whose process command line points
at the approved `$HOME/broccoli-dns/dnsmasq.conf`. Unknown owners and
listeners using another config fail closed with exit 78; no existing daemon
is killed or replaced. This covers an already-running runit service that
does not maintain the manual launcher's PID file. A fake-proc regression
test covers valid reuse, wrong-config rejection, and unknown-owner rejection.

The port-5353 owner check also validates the executable path. It accepts only
the Android system dnsmasq used by the manual launcher or the Termux dnsmasq
used by the optional runit service, and verifies the expected Broccoli config.
Termux dnsmasq 2.51 is never reused because the existing runit installer
rejects that known-busy-loop release. Unknown executables/configurations fail
closed without being killed or replaced; the regression test covers both
approved binaries and the rejection cases.

For port-5353 reuse, the launcher now also reads the live process executable
link at `/proc/<pid>/exe` and compares it with the canonical approved system
or Termux binary path. The Termux version check is run only after the live
executable matches that path; an unreadable link, replaced/deleted binary,
or unverified version is rejected without touching the process.

Both the DoH proxy and dnsmasq listener PID lookup use the shared
`scripts/find-udp-listener-pid.sh` helper. It maps the local UDP port to its
socket inode in `/proc/net/udp`, then finds the process holding that inode
under `/proc/<pid>/fd`, restricted to the Termux service UID. This avoids
depending on privileged `netstat -p` output. Missing or ambiguous owners fail
closed; the launchers do not start a competing daemon.

The dnsmasq PID file is now paired with
`$HOME/broccoli-dns/run/dnsmasq.boot_id`. Both are written atomically after
the listener is verified. PID state from a previous kernel boot or a dead
process is discarded without signaling anything; a same-boot live PID that
does not match the approved listener is not treated as healthy. Listener
reuse requires exactly three NUL-separated argv entries
(`dnsmasq --no-daemon --conf-file=<approved config>`) and a live
`/proc/<pid>/exe` inode matching the approved system or Termux binary.
The stop helpers apply the same process-identity checks, refuse runit-owned
processes, and send only SIGTERM after ownership validation; they never
escalate to SIGKILL.


### Android foreground / Home / Recents forensic audit — 2026-12-30

Root-enabled runtime follow-up (2026-12-30): KSU UID 0 / `u:r:ksu:s0` and the live LKM are verified. User-approved `setenforce 0` was applied. `~/init` mounted `/vendor`, `/system_ext`, and `/product` OverlayFS, applied the approved hosts bind, started DISU and the DNS services; its final DNS functional test timed out once, but three immediate independent IPv4/IPv6 DNS probes passed. Clean `~/init` exit 0 remains pending a rerun. App/desktop OOM guards are active (Termux -900; Commander -250; VNC/RustDesk/Firefox -200). `~/krdnh` completed with `KRDNH_STATUS=READY`; Firefox's PRoot/X11 URL-entry defect was fixed at 25 ms and a browser-rendered Example Domain check passed. Added `scripts/termux/npx-commander-guard.sh` and changed `scripts/rdc` so repeating the exact `npx @wonderwhy-er/desktop-commander@latest remote` command reuses any existing Commander process without restarting it or replacing the Termux shell; if no client exists, runit recovery is requested. GitHub Actions KRDNH safety run 61 passed both startup safety and the new npx reuse tests (`SHELL_CONTINUED=YES`). The new helper is committed but not yet installed/sourced on-device because RDC command dispatch stopped responding while the registry retained a stale Online status. No extra soak was run, per user instruction. See [the full forensic report](docs/ANDROID-FOREGROUND-FOCUS-FORENSICS-20261230.md) and the [KRDNH startup-safety workflow](.github/workflows/test-krdnh-startup-safety.yml).


## RDC idempotent session reattachment — 2026-12-30

The exact interactive Termux command

```bash
npx @wonderwhy-er/desktop-commander@latest remote
```

is routed by `~/npx-commander-guard.sh` (sourced from `~/.bashrc`) to the executable `~/rdc ensure`. The wrapper calls the helper as a child process, not with `exec`, so Termux's shell remains available. If a Commander client already exists, `~/rdc ensure` reports `RDC_SESSION=REUSED_ACTIVE` and does not restart runit, kill a process, or launch another npx client. If no client exists, it requests recovery from the existing runit Commander service and waits for the client. Unrelated npx commands continue to use Termux's real npx.

**On-device verification — 2026-12-30:** installed the guard and executable helper; backed up the previous `.bashrc`; a fresh login shell resolved `npx` as a function; the exact rerun returned `RDC_SESSION=REUSED_ACTIVE`, printed `SHELL_CONTINUED=YES`, and then successfully ran `npx --version` (11.20.0). A separate post-run status check found the Commander service active and the same six pre-existing matching wrapper/Node processes. The on-device RDC reuse BIST passed, including the no-client runit recovery fixture and unrelated-npx delegation. No existing Commander process or service was restarted or killed, and no additional soak was run.

The installation and live evidence are recorded in [the RDC / foreground forensics report](docs/ANDROID-FOREGROUND-FOCUS-FORENSICS-20261230.md). 

**Existing-shell note:** a Termux shell that was already open before this installation has the old command table in memory; run `source ~/.bashrc` once in that shell. Newly opened login shells load the guard automatically.

Physical reboot persistence is not claimed.

## KRDNH rootless fallback (2026-12-30)

When KSU is not attached but Shizuku is enabled and Termux is authorized, KRDNH can use the staged rootless PRoot path. The Kali guest runs as emulated UID 0 while the Android process remains shell UID 2000. RustDesk and VNC listeners are loopback-only. Rootless mode requires the protected runtime and identity files to have been staged during a previous KSU-enabled run; missing assets fail closed. Shizuku rish enters the shell-owned runtime without granting Android root. The rootless implementation, live smoke evidence, and remaining client-acceptance limits are in docs/KRDNH-ROOTLESS-ROOTFUL-STABILITY-PLAN-2026-12-30.md.
