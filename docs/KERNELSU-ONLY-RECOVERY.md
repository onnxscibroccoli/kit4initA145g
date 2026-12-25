# KSU-only recovery profile — 2026-12-25

## Default behavior

The Termux init entrypoint now defaults to BROCCOLI_INIT_PROFILE=ksu-only.
After reboot, it first uses an already-verified KernelSU root provider; the
DirtyInit relay is required only for the pre-LKM fallback. It:

1. First probes the real KernelSU su provider and accepts it only when it
   returns UID 0 and u:r:ksu:s0. This is the normal path after the LKM loads.
2. If KSU su is not yet available, verifies DirtyInit UID 0 / u:r:init:s0 and
   selects the stable-v2 DEXEC client as the bootstrap fallback.
3. Runs scripts/kernelsu-preflight.sh --ensure.
4. Stops. It does not reconcile OverlayFS, bind the hosts file, start DISU,
   start Broccoli DNS, probe or invoke Sui, or enable any KernelSU module.

The interactive ksuinit wrapper follows the same KSU-only default, skips the
Sui/rish probe, and uses PID plus boot-ID lock metadata. It reclaims an old
lock only after confirming that no other ksuinit process is active; the
previous empty lock left by an interrupted run was safely reclaimed.

The preflight may load the firmware-matched KernelSU LKM through the existing
hash-checked JNI/DEXEC path when the DirtyInit fallback is available, or run
KernelSU's supported late-load lifecycle through an already-verified KSU su
provider. This temporary recovery profile does not unmount or rewrite existing
OverlayFS/hosts state; it simply skips their startup/reconciliation. Temporary su output is captured to files so daemonized helpers cannot
hold a shell command-substitution pipe open.
KernelSU's module disable markers remain authoritative; disabled modules are
not enabled by this profile.

## Module state and future installs

The current device checkpoint has disable markers for both zygisksu
(NeoZygisk) and zygisk-sui (Sui). Their module payloads remain installed and
untouched. The profile does not delete modules, change markers, or disable
KernelSU's module manager. New modules can still be installed and explicitly
enabled later through KernelSU Manager or its supported CLI.

Do not remove a disable marker manually. Use KernelSU Manager to enable a
module when intentionally testing it.

## Opt-in full integration

The previous full bootstrap remains in init and is selected explicitly, but its
DirtyInit-dependent path is not revalidated on the current SELinux-Enforcing KSU
boot:

    BROCCOLI_INIT_PROFILE=full bash "$HOME/init"

That path reconciles OverlayFS, approved hosts, DISU, Broccoli DNS, then
KernelSU. It is not the recovery default.

## Rollback

The pre-change device entrypoint is preserved at
$HOME/init.full-pre-ksu-only-20261225 with a SHA-256 sidecar. The tracked Git
parent commit also retains the original full bootstrap. To restore the
previous default, revert the KSU-only profile change in init and redeploy it;
do not alter /data/adb/modules to roll back the bootstrap.

## Validation

    bash -n init tests/init-order.test.sh tests/init-ksu-only.test.sh
    bash tests/init-ksu-only.test.sh
    bash tests/init-order.test.sh
    bash tests/ksuinit.test.sh
    bash tests/kernelsu-preflight.test.sh

## Device acceptance — 2026-12-25

VERIFIED_BY_EXECUTION:

- The firmware-matched LKM loader reported LOAD_RC=0 and HAS_KSU_AFTER=1.
- /system/bin/su -M returned UID 0 and u:r:ksu:s0; PID 1 and the KSU shell shared the mount namespace.
- ksud reported samsung-v2.2 (uapi: 5), KMI android15-6.6, lkm=true, and runtime_mode=late-load.
- ksud late-load --allow-shell --kmi android15-6.6 completed and the current-boot marker was written.
- The KernelSU module list reports enabled=false for both zygisksu (NeoZygisk) and zygisk-sui (Sui). Both disable markers remain present; modules_update is empty.
- No sui_supervisor, zygiskd64, or zygisk-ptrace64 process was present in the final check.
- kernel_umount was reported disabled. No explicit ksud feature-set command was issued during this recovery.
- The second ~/init run used the verified KSU root path and did not require DirtyInit.
- The deployed ~/ksuinit run recovered the stale empty lock, verified KSU root, skipped the Sui probe, and released its lock on exit.

NOT_PROVEN:

- Installing and explicitly enabling a new module was not exercised in this recovery. KernelSU's module manager remains present; no module store or payload was removed.
- Sui Binder/API, SystemServer/SystemUI injection, permission prompts, and module reactivation remain untested while Sui is intentionally disabled.
- The full OverlayFS/hosts/DISU/DNS profile was not run.

### Log diagnosis

The persisted Sui supervisor log repeatedly reported that it was waiting for Zygisk injection into the current SystemServer; those entries are warnings, not fatal exceptions. The captured Java FATAL EXCEPTION entries were from com.gardockt.termuxterminalwidget and its foreground-service start restriction, not from Sui. The KSU-only path therefore leaves Sui disabled without attributing the widget crash to Sui.

After the LKM load, both DirtyInit clients returned connect(@dfi_init): Permission denied. SELinux observations differed by caller context: the Shizuku shell earlier reported Enforcing, while the final KSU root context reported Permissive. The cause of the relay denial is therefore NOT_PROVEN; the repaired init now prefers verified KernelSU su -M after LKM activation and uses DirtyInit only as the pre-LKM fallback.

The final built-in KernelSU feature list showed su_compat, sulog, adb_root, and selinux_hide enabled, with kernel_umount disabled. These are KernelSU features, not installed modules; no explicit feature-set command was issued during this recovery.
