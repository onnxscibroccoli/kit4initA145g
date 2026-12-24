# KernelSU after SamsungRootKit + DirtyInit

**Target:** Samsung Galaxy A14 5G SM-A146U, Android 15 / SDK 35
**Kernel:** `6.6.127-android15-8-abA146USQUKEZJ3-4k`
**Required execution order:** SamsungRootKit → DirtyInit relay (`uid=0`, `u:r:init:s0`) → Termux `~/init` → KernelSU LKM reconcile.
**Not used:** TWRP, recovery boot, early init/preinit, Termux:Boot, boot-image patching, partition writes.

## Correct architecture

The earlier Termux:Boot/independent-`su` preflight was the wrong execution model for this device workflow. SamsungRootKit and DirtyInit are intentionally run first. The KernelSU loader then runs from the already-established DirtyInit privilege context.

`~/init` is the post-reboot reattachment entrypoint and follows this order:

1. **After every Android reboot, run SamsungRootKit first.** This is the external prerequisite; Termux:Boot cannot create this privilege context or replace the SamsungRootKit step.
2. **Run DirtyInit next** and initialize its relay for the current boot. The relay must return `uid=0(root)` and `context=u:r:init:s0`.
3. Open Termux and run `~/init`. It verifies the DirtyInit CLI and stable DEXEC binary, then restores the DirtyInit-dependent overlay, approved hosts, Broccoli DNS and DISU state in the repository's prescribed order.
4. **KernelSU reconciliation runs last**, after the DirtyInit-dependent work. `~/init` invokes `scripts/kernelsu-preflight.sh --ensure`.
5. The preflight invokes `scripts/kernelsu-a146u-load.sh`. The loader performs the firmware-specific gates and launches the stock `/system/bin/app_process` JNI loader through `dirtyinit-stable-v2 dexec -d toolbox`.
6. Verify the KSU root handoff through `rish` (UID 0, `u:r:ksu:s0`, live LKM, `ksud`/KMI, and PID 1 mount namespace). The bootstrap must emit `KSU:VERIFIED` before the run is considered successful.

Do not run the KernelSU loader before SamsungRootKit and DirtyInit. Do not treat a surviving file, socket pathname, or old log as proof that the current boot has either privilege context.

No Termux `su` provider is assumed. No standalone `ksud` binary is executed through the DirtyInit init domain. No raw `insmod` is used.

## KernelSU terminology

KernelSU is a kernel-resident LKM and userspace service; it is **loaded**, not mounted as a filesystem. The command `su --mount-master -c ...` is a separate namespace operation that enters PID 1's mount namespace. It does not load or mount the KernelSU driver.

The custom JNI loader confirms the kernel interface through `ksuinit::has_kernelsu()`. The standalone KSU `su` executable was not present at the latest inspection, but the Shizuku `rish` client now runs as UID 0 in `u:r:ksu:s0` and its mount namespace matches PID 1. That verifies the effective KSU root handoff and global namespace access. The conventional `su --mount-master` command itself has not been re-tested in this post-load session.

## Repository implementation

- `scripts/kernelsu-preflight.sh`: post-DirtyInit orchestration and relay identity checks.
- `scripts/kernelsu-a146u-load.sh`: Gate A/B/C loader.
- `scripts/kernelsu-a146u-stage.sh`: read-only vermagic and module-layout CRC check.
- `scripts/verify-kernelsu-ko-a146u.py`: ELF, ABI, vermagic, known CRC, kCFI, and SCS verification.
- `scripts/kernelsu-a146u-gate-b.sh`: privileged kallsyms read under DEXEC, with guaranteed `kptr_restrict` restoration.
- `scripts/verify-kernelsu-kallsyms.py`: verifies every undefined symbol resolves to a non-zero live address.
- `scripts/kernelsu-a146u-capture.sh`: captures app_process output and exit status to files readable after DEXEC returns.
- `scripts/launch-kernelsu-a146u-loader.sh`: DEFEX-safe stock `app_process` launcher.
- `tests/kernelsu-preflight.test.sh`: regression tests for KSU handoff, check-only/no-insert behavior, and fail-closed PID 1 namespace mismatch.
- `kernelsu/loader/src/org/onnxscibroccoli/kernelsu/KsuA146uLoader.java` and `kernelsu/libksud/src/lib.rs`: JNI front-end and `ksuinit::load_module` bridge.

## Exact artifact compatibility gates

Current staged artifact set is `~/ksu-a146u-stage-51462036715`.

| Artifact / property | Verified value |
|---|---|
| Kernel release | `6.6.127-android15-8-abA146USQUKEZJ3-4k` |
| Module vermagic | Exact match to running kernel |
| Module SHA-256 | `da409cc9a96850163067e9e3f337c3714f8bd8260a9775d7d1588392218abb4d` |
| `libksud.so` SHA-256 | `7ede3909a40498ff470414325ac36e09ca10b16999a6d26db7346acf5b29391c` |
| Loader JAR SHA-256 | `d1e4d9f3c7543599fb20fec367a5f6b2434543628d87959493a3e952ac42de2b` |
| `module_layout` CRC | `0x93b4d7ac` |
| Undefined kernel symbols | 235 |
| kCFI symbols | 0 |
| Shadow Call Stack instructions | 0 |

## Latest live execution evidence — 2026-12-24

### Gate A — PASS

The full static verifier passed against the current staged `kernelsu-a146u.ko`: exact vermagic, ARM64 relocatable ELF, module-layout CRC, zero kCFI symbols, and zero SCS instructions. The independent stage helper also passed.

### DirtyInit DEXEC path — PASS

A non-mutating DEXEC context probe returned:

```text
uid=0(root) gid=0(root) groups=0(root),3009(readproc) context=u:r:toolbox:s0
```

A read-only kallsyms resolution test then set `kptr_restrict=1` temporarily, read `/proc/kallsyms`, and restored the original value:

```text
KPTR_ORIGINAL=2
KPTR_AFTER=2
RESTORE_RC=0
GATE_B_RESULT needed=235 found=235 nonzero=235 missing=0
GATE_B_READONLY_COMPATIBILITY_PASS
```

### Gate C — native loader reported PASS; post-load relay health FAILED

The DEFEX-safe `/system/bin/app_process` invocation wrote this result to `/data/local/tmp/ksu-a146u/load.log`:

```text
LIBKSUD_VERSION=libksud-a146u-samsung-v2.2-jni
KSUD_INIT_BEFORE=1
HAS_KSU_BEFORE=0
LOAD_RC=0
HAS_KSU_AFTER=1
```

The DEXEC wrapper reported that its `/system/bin/sh` child exited `0`. The expected separate capture RC file was absent, so the exact app_process process exit status was not independently captured. The JNI output is nevertheless `VERIFIED_BY_EXECUTION` evidence that the loader returned `LOAD_RC=0` and `ksuinit::has_kernelsu()` returned true afterward.

Immediately afterward, the untrusted Termux app-domain invocation of `~/dirtyinit id` returned:

```text
relay: connect(@dfi_init): Permission denied
```

Follow-up inspection through the KSU `rish` context showed that the abstract `@dfi_init` socket was still present in `/proc/net/unix`. Running `rish -c "$HOME/dirtyinit id"` returned `uid=0(root) ... context=u:r:init:s0`, and `rish -c "$HOME/dirtyinit mount"` returned the init-context mount table. Therefore the relay was **not lost**; direct access from the untrusted Termux app domain was denied, while the KSU root domain could still reach the same DirtyInit relay.

The current handoff state is:

- Direct `~/dirtyinit` calls from the untrusted Termux domain receive `connect(@dfi_init): Permission denied` after the KSU transition.
- The `@dfi_init` abstract socket remains present, and the same DirtyInit client succeeds when invoked through KSU `rish`, returning UID 0 and `u:r:init:s0`. The relay is therefore still available; only the caller domain changed.
- KSU root handoff is VERIFIED_BY_EXECUTION through Shizuku `rish`: UID 0, SELinux `u:r:ksu:s0`.
- `/proc/modules` through that KSU context contains `kernelsu 167936 0 - Live`.
- `/data/adb/ksud -V` reports `ksud samsung-v2.2 (uapi: 5)`; current KMI is `android15-6.6`.
- The `rish` mount namespace is `mnt:[4026533401]`, matching PID 1's namespace. This verifies effective global namespace access; the conventional `su --mount-master` command itself was not invoked.
- `rish -c '$HOME/dirtyinit overlay status'` reports `No overlay mounts found`; this is expected before the updated bootstrap has restored OverlayFS.
- The live and tracked `init` files now place KernelSU reconciliation after all DirtyInit-dependent overlay, hosts, DNS, and DISU work, before the final backup/exit path. Syntax and mock handoff regressions pass. The updated full `~/init` has NOT YET been run end-to-end on this boot, and two distinct post-reboot acceptance runs remain outstanding.

## Termux:Boot correction

The previously added `~/.termux/boot/10-kernelsu-persistence-check` hook was inappropriate for this workflow: it ran before SamsungRootKit and DirtyInit, when the required privilege context does not exist. The installed hook has been removed. The obsolete tracked hook source is also removed. The existing overlay backup hook/workflow is separate and is not changed by this correction.

## Per-reboot reattachment runbook (canonical)

This is a **manual two-stage privilege reattachment**, not an autonomous boot exploit and not a persistent mount operation:

```text
Android reboot
  -> SamsungRootKit (run for this boot)
  -> DirtyInit (initialize the relay for this boot)
  -> Termux: ~/init
       -> restore OverlayFS / approved hosts / Broccoli DNS / DISU
       -> reconcile KernelSU LKM through the firmware-matched JNI loader
       -> verify KSU rish identity + PID 1 mount namespace
```

From Termux, after both external stages have completed:

```bash
cd "$HOME/kit4initA145g"
bash -n "$HOME/init" init scripts/kernelsu-preflight.sh scripts/kernelsu-a146u-load.sh
"$HOME/init"
```

The script itself performs the fail-closed DirtyInit identity check. If it reports `DirtyInit relay unavailable`, UID/SELinux-context mismatch, missing loader artifacts, or a failed Gate A/B/C check, stop; rerun the required SamsungRootKit/DirtyInit setup for the current boot. Do not bypass the gates, invoke raw `insmod`, or weaken SELinux/DEFEX.

After `KSU:VERIFIED`, capture current-boot evidence through Shizuku `rish`:

```bash
rish -c 'echo BOOT_ID=$(cat /proc/sys/kernel/random/boot_id); id; id -Z; grep -E "^kernelsu[[:space:]]" /proc/modules; /data/adb/ksud -V; /data/adb/ksud boot-info current-kmi; echo SELF_NS=$(readlink /proc/self/ns/mnt); echo PID1_NS=$(readlink /proc/1/ns/mnt)'
```

Acceptance requires all of the following in the same boot: UID 0, `u:r:ksu:s0`, a live `kernelsu` line in `/proc/modules`, `ksud samsung-v2.2 (uapi: 5)`, KMI `android15-6.6`, and identical `SELF_NS`/`PID1_NS`. Also verify the full bootstrap's overlay, hosts, DNS and DISU checks; KSU alone is not full-system acceptance.

Record the boot ID and result for each acceptance run. A second pass counts only if its boot ID differs from the first. **Do not remove the SamsungRootKit/DirtyInit recovery path until two distinct post-reboot runs pass the complete checks.** Current-boot KSU connectivity is not proof of cross-reboot persistence.

### Current live connection evidence — 2026-12-24

`VERIFIED_BY_EXECUTION` on the connected SM-A146U at boot ID `5de89621-363a-4a6d-9ecd-feebc27b5a8a`:

- `rish` returned UID 0 and SELinux context `u:r:ksu:s0`.
- `/proc/modules` contained `kernelsu 167936 1 - Live`.
- `/data/adb/ksud -V` returned `ksud samsung-v2.2 (uapi: 5)`.
- KSU `rish` mount namespace and PID 1 both returned `mnt:[4026533401]`.

This confirms KernelSU is connected and its global mount namespace is reachable **in the recorded current boot**. It does not count as a post-reboot acceptance pass by itself; the two-distinct-boot requirement remains open.

## Reboot acceptance test

The intended repeatable sequence is **not** “load KernelSU during boot”:

1. Reboot Android.
2. Run SamsungRootKit as in the established procedure.
3. Run DirtyInit and initialize the Termux relay.
4. Run `~/init`.
5. Confirm that `KSU:VERIFIED` is emitted with UID 0, `u:r:ksu:s0`, a live `kernelsu` module, and the KSU mount namespace equal to PID 1.
6. Confirm OverlayFS, approved hosts, Broccoli DNS, and DISU have already reconciled before the KSU handoff.

Repeat on two distinct boot IDs. Do not remove the existing working SamsungRootKit/DirtyInit recovery path until both post-DirtyInit runs pass, including the KSU root handoff, PID 1 namespace, and full bootstrap checks. The DirtyInit relay may be handed off after KSU becomes active.

## Upstream reference

KernelSU describes late-load as a userspace-triggered load path, distinct from early preinit/initrc integration:
- https://kernelsu.org/guide/module.html#late-load-mode
- https://github.com/tiann/KernelSU/blob/main/userspace/ksud/src/late_load.rs

## Termux `~/ksuinit` self-check / recovery

Install the tracked script at `$HOME/ksuinit` (the deployed copy is maintained alongside `scripts/ksuinit`). Run it only after the SamsungRootKit and DirtyInit stages for the current boot:

```bash
bash -n ~/ksuinit
~/ksuinit
```

The entrypoint first checks the complete KSU handoff through `rish`: UID 0, SELinux context `u:r:ksu:s0`, live `kernelsu` module, `ksud samsung-v2.2 (uapi: 5)`, KMI `android15-6.6`, and the same mount namespace as PID 1. A healthy result is idempotent and exits without loading or mounting anything.

If the KSU handoff is incomplete, it checks the current-boot DirtyInit relay for UID 0 and `u:r:init:s0`, then invokes the canonical `~/init` to reconcile DISU, OverlayFS, approved hosts, Broccoli DNS, and KernelSU in the established order. It verifies KSU again after that bootstrap. If the relay is absent or inaccessible, it fails closed and instructs the operator to run SamsungRootKit followed by DirtyInit for this boot. It does not bypass DEFEX/SELinux or write boot partitions.

A healthy KSU transition can make direct Termux-domain access to `@dfi_init` return permission denied. Therefore the healthy-KSU fast path is deliberately checked before attempting DirtyInit. Do not interpret a direct relay denial as evidence that the already-verified KSU root handoff is broken.
