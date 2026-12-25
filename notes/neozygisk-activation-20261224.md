# NeoZygisk late-load activation and persistence record — 2026-12-24

**Device:** Samsung SM-A146U, Android 15 / SDK 35, arm64-v8a  
**Branch:** `feat/kernelsu-lkm-a146u`  
**Evidence class:** command outputs and artifact hashes recorded from the authorized device session; post-userspace-restart runtime acceptance remains `NOT_PROVEN`.

## Verified actions

1. Pinned NeoZygisk upstream source commit: `cc0bbba7c2e0215b0f3fe1fb27e2ee88ade9e688`.
2. Candidate release ZIP: `NeoZygisk-v2.4-301-cc0bbba-release.zip`; SHA-256 `35897810c6f221ca6a687dcc9aeea82c5e7a2782aae3b2a67d45e494a8de5011`.
3. Candidate was initially staged by KernelSU under `/data/adb/modules_update/zygisksu`. `su -c 'ksud late-load'` completed and promoted it to `/data/adb/modules/zygisksu`; registry reported version 301 and `update=false`; staged update directory was absent afterwards.
4. The old monitor (PID 26945) still had its executable mapped as `(deleted)` and was tracing PID 1. Its own control socket accepted `/proc/26945/exe ctl exit`; afterwards the PID was absent and `/proc/1/status` reported `TracerPid:0`.
5. Re-running `/data/adb/modules/zygisksu/hotinstall.sh` succeeded and reported: `the new monitor is armed; zygote keeps the running injector until it restarts`.
6. Running the module service stage with `KSU=true` reported that the current zygote carried the library without hooks and requested a zygote restart via Android `/system/bin/stop` then `/system/bin/start`. This is an Android userspace restart request, not a device reboot command.

## KernelSU feature persistence correction

A runtime-only `ksud feature set kernel_umount 0` did not persist. KernelSU late-load reloaded the saved feature configuration and re-enabled it. The correction was:

```sh
ksud feature set kernel_umount 0
ksud feature save
ksud feature load
ksud feature get kernel_umount
```

Readback confirmed `kernel_umount` disabled. Saved `/data/adb/ksu/.feature_config` SHA-256:

`9039e65533bdf00f2bd2f7ea831023be993bc2d78c49fd9529ece7745e792df5`

Future late-load acceptance must explicitly verify `kernel_umount=0` after the feature configuration has been loaded; do not assume a transient runtime setting survives a stage transition.

## Current acceptance boundary

After the service-stage restart request, the RDC connection became unavailable. The previously started status requests expired without a retrievable result; the device list reports `localhost` OFFLINE. Therefore the following are not established for the post-restart state:

- new Zygote / Zygote64 / SystemServer PIDs and `sys.boot_completed`;
- new NeoZygisk monitor ownership and active library mappings;
- Sui supervisor startup, Binder availability and `rish -c id`;
- final `kernel_umount` readback after the userspace restart;
- any full device reboot or reboot-survival test.

Do not claim Sui activation or reboot persistence until those checks are collected from a fresh live session. The device-specific test order is documented in `docs/ZYGISK-RUNTIME-ACCEPTANCE.md`.

## Artifact preservation

The candidate ZIP, Actions artifact, prior v2.4-289 module backup and checksums were copied to external SD under:

`/storage/3639-6563/Broccoli/Kit4initA145g/NeoZygisk-candidates/2026-12-24`

Prior module backup SHA-256:

`9ea73fd2fb9f3b4352b93658f062b4fda9932fc0c847dff2b6c91bedc2c1c3c3`

The new module release was built by GitHub Actions run `51690210139`; the KernelSU build/test run `51690252206` completed 4/4 jobs. These CI results validate their respective build/test workflows, not live device activation.
