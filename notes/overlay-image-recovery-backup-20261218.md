# Overlay scratch image recovery and periodic backup — 2026-12-18

Device: Samsung Galaxy A14 5G (SM-A146U), Android 15, firmware A146USQUKEZJ3.
Repository: onnxscibroccoli/kit4initA145g, branch feat/dirtyinit-sud-shim,
starting HEAD ee627caae1339da335831cd3f4b424082186480e.

## Recovery result

The scratch image was **not overwritten by reboot**. The original
/sdcard/overlay_scratch.img was present at 268,435,456 bytes and matched the
previously recorded SHA-256:

640e08f9ebed8657677e956f0e77711fa898b36900be72d0a48e69094c73547a

A byte-for-byte copy was saved to:

/storage/3639-6563/overlay-backups/overlay_scratch.img.20261218-144736

The copy matched the original SHA-256. Read-only e2fsck -fn reported stale
free-block/free-inode summary counters and orphan_present (orphan file clean).
No repair was attempted on the original.

A separate recovery candidate was made from the verified backup and repaired
with e2fsck -fy. The repair replayed the ext4 journal and corrected the
summary counters. A second e2fsck -fn returned 0 and reported a clean
filesystem. The candidate SHA-256 is:

750fd891561438d7e6f0bea4c31391411cf64ba1076bb16a3fb5736082927ee2

The original was retained on internal storage as
/sdcard/overlay_scratch.img.pre-repair-20261218 and was not overwritten.
The clean recovery candidate was atomically installed as
/sdcard/overlay_scratch.img; a post-install e2fsck -fn returned 0.

The ext4 image contains the expected directory skeleton for vendor,
system_ext, product, and system, plus the staged file
/system_bind/etc/hosts. The staged hosts file SHA-256 is
127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954.
It remains staged only; it was not activated.

## Root cause of the scratch mount failure

LOOP_CTL_GET_FREE returned loop index 101. The kernel reports the block
device as major 7, minor 808 (/sys/block/loop101/dev = 7:808), because
Linux loop devices use minor = index << 3. The previous DirtyInit code
constructed major 7, minor 101. It left or encountered a stale
/dev/block/loop101 node with the wrong device number; opening it returned
ENXIO even though LOOP_CTL_GET_FREE succeeded.

The source patch corrects the device-number calculation, replaces only a
stale node whose rdev is wrong after the kernel has returned that loop index
as free, and scans the wider loop range while skipping mounted devices.
No unrelated loop devices were detached.

The patch also:
- checks /dev/.overlay before attempting orphan-loop cleanup;
- fails closed if mount-table inspection fails;
- never shrinks or unlinks the scratch image on resize/magic-check failure;
- extends only smaller valid images and retains larger images;
- resizes ext4 to the actual backing-image size;
- adds a relay-native fsfreeze --freeze|--unfreeze command;
- propagates command failure to the DirtyInit CLI exit status.

The source patch is relative to the local DirtyInit source worktree snapshot
taken after the pre-existing DEXEC stability edits, so it does not include or
overwrite those earlier DEXEC changes. See
patches/dirtyinit-overlay-image-safety-20261218.patch.

## Live verification

The rebuilt AArch64 DirtyInit CLI was installed at $HOME/dirtyinit; its
SHA-256 is
8b2251acd164265221e358c277cd4500e0a69bf624807dcb994ea93605a545ae.
The previous binary is preserved at
$HOME/dirtyinit.pre-overlay-safety-20261218 (SHA-256
86969ed607e122f79edee3417663f27096fb77e2b016c48d2049ce7d754b00b2).

Observed successful setup:
- /dev/.overlay: ext4 RW from /dev/block/loop101 (major 7, minor 808)
- /vendor: OverlayFS RW, upper/work under /dev/.overlay/vendor
- /system_ext: OverlayFS RW, upper/work under /dev/.overlay/system_ext
- /product: OverlayFS RW, upper/work under /dev/.overlay/product

The invalid-partition command returned status 1, and a scratch setup failure
also returned status 1 rather than the previous misleading 0.

The relay-native freeze/thaw self-test succeeded on /dev/.overlay.
A consistent snapshot taken after all three overlays were mounted is:

/storage/3639-6563/overlay-backups/overlay_scratch.img.20261218-145543

Snapshot SHA-256:

10db22ec832a00c627bc26dba954264ad2655b86920034aab4183263070cfe18

e2fsck -fn on that snapshot returned 0 and reported a clean filesystem.
The active source image may acquire new ext4 journal metadata after thaw, so
its later SHA-256 is not expected to remain identical to an earlier snapshot.

## Periodic backup

Installed on-device:
- $HOME/bin/overlay-image-backup
- $PREFIX/var/service/overlay-image-backup/run
- $HOME/.termux/boot/20-overlay-image-backup

The runsv service takes a snapshot every 30 minutes. The Termux:Boot hook
starts runsvdir if needed, requests the service, and also attempts an initial
snapshot after boot. While
/dev/.overlay is mounted, the script runs sync, freezes the ext4 filesystem
through the init relay, copies the image to the external SD, verifies SHA-256
and ext4 consistency, then thaws the filesystem. A 120-second watchdog
provides a best-effort thaw if the backup shell is terminated. When the image
is unmounted, it copies only after confirming no loop device still references
the image. It keeps the newest 24 timestamped snapshots and preserves the
separately named recovery/original files.

The first successful frozen snapshot was logged at 14:55:16; the second,
after all three overlays were active, was logged at 14:55:51. Additional
snapshots at 14:57:43 and 14:59:50 passed both SHA-256 and e2fsck validation.
The latest snapshot is
/storage/3639-6563/overlay-backups/overlay_scratch.img.20261218-150317
with SHA-256
ec4d623ad0c7d2d7f56fffcb0be5e8dad0938ab3c658e3c99ea8800e3fd061c4.
The service was observed running under runsv. Termux:Boot package
com.termux.boot is installed. A full reboot/automatic-start validation has
not yet been run. The boot hook was invoked in the current session: it detected
the existing runsvdir (no duplicate supervisor), left the service active, and
completed another frozen, checksum-verified, e2fsck-clean snapshot at 15:03:25.

A fail-closed restore helper is installed at $HOME/bin/overlay-image-restore
and tracked as scripts/overlay-image-restore. It requires the explicit token
--confirm I_ACCEPT_OVERLAY_RESTORE, verifies the snapshot manifest and ext4
filesystem, refuses to run while /dev/.overlay is mounted or while a loop
device still references the scratch image, preserves the current image, then
atomically installs the selected snapshot. Its safety guard was tested with
the explicit token while the live overlay was mounted; it returned 1 and made
no changes.

Restore procedure (only while /dev/.overlay is unmounted and no loop device
references the image):
1. Verify the selected snapshot against its .sha256 manifest.
2. Copy it to /sdcard/overlay_scratch.img.restore.tmp.
3. Run e2fsck -fn on the temporary copy and require exit 0.
4. Preserve the current image under a timestamped name.
5. Atomically rename the verified temporary copy to
   /sdcard/overlay_scratch.img.
6. Re-run the three overlay setup commands after SamsungRootKit and the
   DirtyInit relay are active.

Do not restore over a mounted image and do not run mkfs on the recovery
image.

## Hosts approval state

/system/etc/hosts remains stock with SHA-256
425c3e713d5bae19b031bc8639c20c6a23e311a54647ba1824cbf45969a11ff4.
No /system/etc/hosts bind mount is active. Both Termux bootstrap scripts
were changed so hosts activation is disabled by default and requires the
explicit arguments --enable-hosts --confirm-hosts I_ACCEPT_HOSTS_CHANGE.
No such approval was supplied. DNS configuration was not changed.
