# Overlay scratch image recovery and periodic backup — 2026-12-18

Device: Samsung Galaxy A14 5G (SM-A146U), Android 15, firmware A146USQUKEZJ3.
Repository: onnxscibroccoli/kit4initA145g, branch feat/dirtyinit-sud-shim,
historical worktree start ee627caae1339da335831cd3f4b424082186480e; follow-on implementation started at 507f01314ff8639cea36887e3b4c5f3cf1e4b622.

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
the image. The updated backup runner now maintains one verified SD LKG image and manifest; existing dated snapshots and separately named recovery/original files are retained.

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

## Historical hosts approval state — superseded 2026-12-18

The preceding paragraph described the pre-approval state. The operator subsequently approved the staged candidate. The updated manual init verifies candidate SHA-256
127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954
and binds it to /system/etc/hosts by default. The legacy approval flags were removed; --disable-hosts is the sole opt-out.


## Follow-on implementation and live verification — 2026-12-18

Repository starting anchor: `feat/dirtyinit-sud-shim` at
`507f01314ff8639cea36887e3b4c5f3cf1e4b622`. The existing DISU working-tree
changes were excluded from the scoped overlay commit.

### Init preservation and policy

Before editing, `~/init` was copied to `~/init.back.20261218`.
Both files initially matched SHA-256
`135924c8e3782f339a7834526b44678b2a34d54baa81e209ffff89b34ff239e2`.
The new init is default-on for the approved hosts file and the complete DNS
stack. The only hosts opt-out is `--disable-hosts`; it unmounts an active hosts bind and verifies the stock hosts hash. It requires the manual
relay identity `uid=0(root)`, `context=u:r:init:s0`; no privileged boot
hook or automatic exploit path was introduced.

### Recovery implementation

`scripts/overlay-image-recover` checks mount state before running e2fsck.
It never checks or replaces a mounted image, refuses a loop-attached image
whose overlay mount is absent, verifies the LKG manifest and offline ext4
consistency, preserves a corrupt prior image, and atomically installs a
verified recovery copy. `scripts/test-overlay-image-recover` passed:
- missing-image recovery;
- corrupt-image preservation and recovery;
- mounted-image no-touch guard;
- bad-manifest fail-closed behavior.

### DNS and hosts live verification

The approved hosts candidate hash is
`127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`.
The complete existing DNS orchestrator emitted
`BROCCOLI_DNS_START_VERIFIED`. dnsmasq was confirmed on IPv4 loopback
127.0.0.1:5353 and IPv6 loopback [::1]:5353; dnsproxy was confirmed on
127.0.0.1:5354. The existing IPv4 UDP/TCP REDIRECT activation emitted
`BRCL_DNS4_ACTIVE`. Functional queries returned 0.0.0.0 for
adservice.google.com through IPv4 and IPv6 loopback, and example.com resolved
through the configured DNS-over-TLS upstream. No external IPv6 interception
or plaintext fallback is claimed.

### Single-LKG backup policy

The backup runner now writes only
`/storage/3639-6563/overlay-backups/overlay_scratch.img.LKG` and its
manifest. It freezes the mounted overlay, copies the source, compares
SHA-256, runs offline `e2fsck -fn` on the copy, thaws, replaces the LKG,
and verifies the installed manifest and filesystem. The prior dated recovery
image remains intact. A manual backup run returned exit 0 with checkpoint
SHA-256 `65dc671d6e2d4525cda058e332dc5e7e48f2063a2e53018c1efc587590236d1f`.
The final successful default-on init refreshed the LKG; its verified SHA-256
was `d3843905dc86aee5001cf25d2867d52b3ac0ddea81b682ecac32932ccf23be11` before the hosts opt-out/re-enable regression test. The final post-test LKG SHA-256 is `2702955bc79ca282daefec2b60ac9d3f25ab81f71d018b708abb86a22c1035b0`.

### Explicit remaining boundary

Termux:Boot can start the unprivileged backup supervisor only. A full
reboot-to-manual-relay lifecycle was not claimed or tested. DISU authorization,
SO_PEERCRED policy, native broker/shim, and companion work were not modified.
