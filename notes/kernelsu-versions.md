# Proper KernelSU Versions (SamsungRootKit)

From SamsungRootKit v1.0.0 (the version used in the confirmed SM-A146U working procedure on XDA).

## KernelSU v3.3.0
- Manager: `KernelSU_Manager_v3.3.0_32601.apk`
- ksud: `ksud-samsung-multi-kdp` (unified multi-KMI binary embedding kernelsu.ko for multiple Android/KMI levels including android16-6.12)
- Package: `me.weishu.kernelsu`
- Root helpers: series-specific (`root-samsung-android13-5.15`, `android14-6.1`, `android15-6.6`, `android16-6.12`)

## KernelSU-Next v3.4.0
- Manager: `KernelSU_Next_v3.4.0_33294.apk`
- ksud: `ksud-samsung-multi-kdp-next`
- Package: `com.rifsxd.ksunext`
- Root helpers: series-specific with `-next` suffix

## Notes
- These are the versions embedded in SamsungRootKit for late-load after the DF or SRK chains.
- For the DirtyInit path on SM-A146U, the primary recommendation from the thread is user-space OverlayFS leveraging the temporary u:r:init:s0 root (not direct kernel modification / KernelSU).
- Running SamsungRootKit first improved stability on this firmware (no ~1-minute reboot).

See the forked SamsungRootKit for the full asset list and SHA-256SUMS.
