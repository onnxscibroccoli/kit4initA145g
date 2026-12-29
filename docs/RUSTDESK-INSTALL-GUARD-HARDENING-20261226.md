# RustDesk installer and rollback hardening — 2026-12-26

**Branch:** `feat/nethunter-rustdesk-local`  
**Status:** Code changes committed; static workflow #52004018541 passed. No device deployment performed.

## Changes

The existing library-only installer has been hardened without changing the RustDesk capture patch or the desktop/relay architecture:

1. Before replacement, it verifies AArch64 ELF, resolves `libxcb.so.1` inside the Kali rootfs using the chroot's `ldd`, and requires undefined dynamic references to all four XCB GetImage symbols:
   - `xcb_get_image`
   - `xcb_get_image_reply`
   - `xcb_get_image_data`
   - `xcb_get_image_data_length`
2. It refuses to swap the library unless the RustDesk supervisor can stop cleanly. This prevents a still-running process with the old mapped library from being mistaken for a newly loaded candidate.
3. If the candidate hash is already installed, it now checks full supervisor health before returning an idempotent success.
4. After replacement and restart, it requires server RUNNING, main IPC READY, GUI RUNNING, X11 display READY, and AppIndicator READY. Any missing health marker enters automatic stock rollback.
5. Automatic rollback now stops RustDesk before restoring the backup, atomically restores the stock library, verifies the exact stock SHA-256, then restarts the supervisor. Failures are explicit.
6. Added `scripts/rollback-rustdesk-stock-library.sh` for a deliberate, explicit-opt-in manual restore if the candidate passes service checks but fails the Android first-frame test. It requires a clean stop, verifies the backup hash, restores atomically, and checks post-restore service health.
7. Added static checks and a dedicated `.github/workflows/rustdesk-install-guard-static.yml` workflow.

## Corrections caught before deployment

Two generated shell-string mistakes were found by inspecting the committed source before any device-side use:
- The first libxcb match used an over-escaped ERE. It was replaced with the simpler exact fixed-string test `grep -Fq 'libxcb.so.1 => '`.
- The first status `printf` format had an over-escaped newline. It was corrected to the normal `printf '%s\n' "$status"`.

The installer was further tightened after that inspection: clean-stop gates, same-hash health verification, and verified automatic rollback were added. The first static workflow attempt (#52003926503) caught a real shell syntax error: five continuation lines in the idempotency health loop had two backslashes instead of one. I corrected all five in commit `ad6e807`, then reran the workflow. Run #52004018541 passed both `bash -n` and the full static acceptance script, including XCB, health, clean-stop, idempotency, and rollback checks. These mistakes were caught before deployment; neither the installer nor rollback script has been run on the phone.

## Commits

- `2527292` — XCB symbol, libxcb resolution, and complete health checks.
- `ba39235` — explicit stock rollback script.
- `b7b5c0a` — static assertions for installer and rollback.
- `7d620f4` — dedicated shell-static workflow.
- `a3f9e0d` — literal libxcb resolution check.
- `d78a85c` — clean-stop and idempotency health gate.
- `fe5554c` — status printf correction.
- `5bde008` — clean-stop gate in manual rollback.
- `d214ae5` — stop/idempotency static assertions.
- `007274a` — verify stock hash during automatic rollback.
- `b78c65b` — static assertions for automatic rollback integrity.
- `ad6e807` — fix the five shell continuation characters identified by the first static workflow failure.
- `b167386` — record the failed first attempt and successful static rerun.

## Validation and deployment boundary

- Dedicated static workflow #52003926503 was queued after the final static-test changes. Its actual conclusion must be checked before treating shell validation as passed.
- The c89 fast artifact is not deployment-approved because its older ZIP lacks `ldd.txt`; see `docs/RUSTDESK-CI-ARTIFACT-AUDIT-20261226.md`.
- Corrected ARM64 builds #52001936055/#52001936056 remain the preferred candidate lineage. Target-rootfs dependency checks still must run on the phone.
- The phone RDC endpoint is offline. Do not attempt to install, rollback, or alter the device until the endpoint is online and the artifact passes the target-rootfs checks.
- First frame, input, reconnect, and reboot persistence remain `NOT_PROVEN`.
