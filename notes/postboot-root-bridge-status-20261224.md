# Post-boot root bridge and KernelSU availability — 2026-12-24

**Device:** Samsung SM-A146U, Android 15 / SDK 35  
**Evidence:** live RDC + Shizuku shell probes  
**Status:** root unavailable through Termux; KernelSU backend NOT_PROVEN in this post-boot snapshot.

## Live facts

- RDC device localhost reconnected and accepted read-only commands.
- Android reports sys.boot_completed=1.
- Current boot ID: 7532bdb6-d94d-4f6a-b350-fc6a887a346f.
- Current process IDs: zygote 836, zygote64 837, system_server 1492.
- Kernel: 6.6.127-android15-8-abA146USQUKEZJ3-4k.
- SELinux: Enforcing.
- Termux UID: 10347 (untrusted_app context).
- Termux's packaged $PREFIX/bin/su exists, but its wrapper searches /debug_ramdisk/su, /sbin/su, /system/sbin/su, /system/bin/su, /system/xbin/su, /su/bin/su and /magisk/.core/bin/su; none was executable. Running su -c id therefore returned the wrapper's "No su program found on this device" message.
- Shizuku rish succeeds as UID 2000 (shell), context u:r:shell:s0. This is not root.
- /proc/modules had no line matching kernelsu or zygisk in this snapshot.
- KernelSU manager packages com.rifsxd.ksunext and me.weishu.kernelsu are installed. Package presence does not prove the kernel backend is loaded.
- Shizuku rish wrapper resolves to the Broccoli-local Shizuku bridge. Sui's own Binder/rish path was not exercised; Sui acceptance remains NOT_PROVEN.
- Shizuku shell cannot traverse /data/adb, so it cannot inspect ksud or active module files without root.

## Relation to prior activation record

The prior session recorded successful KernelSU late-load promotion of NeoZygisk v2.4-301, replacement monitor arming, and a service-stage request to restart Android userspace/Zygote. This snapshot has a different kernel boot ID from the earlier recorded session. The cause of the boot-ID change is not established from the current evidence.

Do not carry forward the earlier loaded-KernelSU state as current. The present snapshot does not prove that the KernelSU LKM or NeoZygisk injection survived or reinitialized after the new boot.

## Safe next acceptance sequence

1. Inspect KernelSU Next manager status and confirm whether the kernel backend reports installed/active. Do not treat the installed APK as proof.
2. Restore the documented init/LKM activation path only through an already authorized boot/init context; do not attempt ksud commands from UID 2000 or Termux UID 10347.
3. Once the manager exposes the backend, verify a fresh Termux su -c id returns uid=0 and record the SELinux context.
4. Verify ksud feature get kernel_umount returns 0 after feature load; the saved feature config SHA from the previous session was 9039e65533bdf00f2bd2f7ea831023be993bc2d78c49fd9529ece7745e792df5.
5. Verify NeoZygisk v2.4-301 version/status and active Zygote/SystemServer mappings.
6. Verify Sui supervisor, Sui Binder/rish identity and permission allow/deny round trip.
7. Only then mark post-boot root, Zygisk and Sui persistence VERIFIED_BY_EXECUTION.

No root escalation, SELinux weakening, module mutation or boot-image change was attempted during this read-only probe.
