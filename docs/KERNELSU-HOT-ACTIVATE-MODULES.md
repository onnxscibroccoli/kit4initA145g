# KernelSU hot activation of enabled modules without a device reboot

**Target:** Samsung Galaxy A14 5G SM-A146U, Android 15 / SDK 35  
**Kernel:** `6.6.127-android15-8-abA146USQUKEZJ3-4k`  
**KernelSU:** `samsung-v2.2 (uapi: 5)`, KMI `android15-6.6`  
**Evidence class:** `VERIFIED_BY_EXECUTION`, 2026-12-25 current boot.

## Purpose

This runbook covers applying already-enabled modules whose payloads are staged in
`/data/adb/modules_update/<id>` while KernelSU is already live. It does not
require a device reboot on the tested Samsung KernelSU build.

The tested sequence is the KernelSU event interface:

```sh
su -M -c '/data/adb/ksud post-fs-data'
su -M -c '/data/adb/ksud services'
```

Do not substitute manual directory moves, marker deletion, or direct execution
of staged module scripts.

## Preconditions

1. Verify the actual KernelSU root provider:
   ```sh
   su -M -c 'id -u; id -Z; getprop sys.boot_completed'
   ```
   Require UID 0, `u:r:ksu:s0`, and boot-complete.
2. Verify `/data/adb/ksud` is the expected Samsung KSU CLI and the live KMI
   matches the device.
3. Inspect `ksud module list`. Review every module that is enabled: the
   `post-fs-data` and `services` events can execute lifecycle scripts for
   all enabled modules, not only the target module.
4. Confirm target modules are intentionally enabled and not marked for removal.
   Do not remove `disable` markers manually.
5. Preserve the existing state of unrelated modules. In particular, this
   device's `zygisk-sui` and `zygisksu` modules must remain disabled during
   the current rollback baseline.
6. For Big Brother, confirm kernel BTF exists at
   `/sys/kernel/btf/vmlinux` and run its non-daemon probe acceptance check
   against the staged binary:
   `/data/adb/modules_update/big_brother/bin/bbd selftest`.

## Apply staged updates in the current boot

Run the KernelSU lifecycle events through the root provider:

```sh
su -M -c '/data/adb/ksud post-fs-data'
su -M -c '/data/adb/ksud module list'
su -M -c '/data/adb/ksud services'
```

Then verify the target entries report `enabled=true` and `update=false`,
and that the complete payloads now exist under `/data/adb/modules/<id>`.

Why this order:

- `post-fs-data` invokes KernelSU's post-fs-data lifecycle and applies staged
  module updates using KernelSU's own update handling.
- `services` invokes the late-start service lifecycle for enabled modules.
- Do not manually run a staged `post-fs-data.sh` or `service.sh`; doing so
  bypasses KernelSU's lifecycle and ordering.
- Do not manually move or rename anything under `modules_update`.
- Do not run `ksud late-load` merely to refresh ordinary module scripts when
  KSU is already active and its late-load stage was already completed. The
  late-load path also reloads saved KernelSU feature configuration. Use the
  repository's guarded preflight/`ksuinit` path when KSU itself still needs
  late-load initialization.

This event sequence affects every enabled module. Do not use it until the
enabled-module list and pending updates have been reviewed.

## Big Brother and Bye Blur acceptance — 2026-12-25

Before activation, both modules were enabled in the KernelSU registry but had
`update=true`; their complete payloads were staged under
`/data/adb/modules_update`. Their active directories contained only
`module.prop` and the KernelSU `update` marker.

Pre-activation Big Brother check:

- `/sys/kernel/btf/vmlinux` existed.
- Staged `bbd 0.7.6 selftest`: **PASS** — 5/5 features fired and 5/5
  additional programs verified on kernel 6.6.127.

Execution:

- KernelSU `post-fs-data`: exit 0.
- KernelSU `services`: exit 0.
- No device reboot, soft reboot, or framework restart was requested.

Post-activation:

| Module | KernelSU state | Runtime evidence |
|---|---|---|
| Big Brother (`big_brother`, v0.7.6 / versionCode 24) | `enabled=true`, `update=false` | Active `bin/bbd`; daemon PID 5567; supervisor, control socket, database and log created |
| Bye Blur (`ByeBlur`, v9 / versionCode 9) | `enabled=true`, `update=false` | `ro.surface_flinger.supports_background_blur=0`; `persist.sys.samsung.blur.disable=1`; global `disable_window_blurs=1` |

Big Brother `bbd stats` reported `daemon_running=true`, all reported
coverage flags set to 1, 10,822 events seen, zero dropped events, zero missed
returns, and no storage pause. The daemon's own startup self-check reported
5/5 features firing.

The Bye Blur post-fs-data script printed
`resetprop: debug.renderengine.blur_algorithm not found`; the KernelSU event
still returned 0 and the remaining blur properties were applied. The service
stage returned 0 and the expected Samsung blur-disable property/settings
readbacks were verified.

Safety state remained unchanged:

- `zygisk-sui` and `zygisksu` still have their `disable` markers and registry
  state `enabled=false`.
- KernelSU global `kernel_umount` remained disabled (value 0).
- The kernel boot ID before and after the operation was identical:
  `f8522752-719e-4fdd-8301-137e3fb38652`.

## Big Brother app UI status

The Big Brother daemon/module is running, but the Android app package
`li.mercury.bigbrother` was not installed. The official v0.7.6 APK was
downloaded and its published SHA-256 verified
(`e544389e9c931d2e2fda7e8409cd51ceda73a99ba27ce17d331648e31f918c7f)).
Package Manager rejected installation because the allowed internal volume had
no room; the device reported 48 GB total, 100% used, and approximately 277 MB
available. The downloaded APK was removed after the failed install. No user
files were deleted and no storage cleanup was attempted.

Therefore:

- Big Brother's root daemon and kernel probes are `VERIFIED_BY_EXECUTION`.
- Big Brother's app UI installation and user-facing permissions remain
  `NOT_PROVEN` / pending sufficient internal storage.
- Do not clear user data or remove unrelated files to make room without a
  separately approved storage review.

## Rollback / disable

Use KernelSU Manager or the supported CLI to disable a module intentionally.
Do not hand-edit the `disable`, `remove`, or `update` markers. For Bye Blur,
restoring the original visual settings is a separate operation; disabling the
module alone does not necessarily undo properties already applied in the
current boot.

## Related implementation

- `scripts/kernelsu-preflight.sh` — guarded post-fs-data then late-load
  orchestration for the case where KSU itself needs late-load initialization.
- `scripts/ksu-services-init.sh` — KSU-aware services reattachment.
- `docs/KERNELSU-AUTO-ENABLE-MODULES.md` — next-boot staged-module policy;
  distinct from this current-boot hot-activation procedure.
- `docs/KERNELSU-POST-DIRTYINIT.md` — SamsungRootKit / DirtyInit / KSU
  initialization and lifecycle safety rules.
