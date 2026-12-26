# RustDesk engineering checkpoint — 2026-12-26

**Repository:** `onnxscibroccoli/kit4initA145g`  
**Branch:** `feat/nethunter-rustdesk-local`  
**Branch head before this checkpoint:** `9643bed845eac77616ccecb161b73f4237f45b0d`  
**Status:** `NOT_PROVEN` — Android first-frame delivery is not yet verified. No patched library has been deployed.

## Confirmed root cause

The failure is in the Linux X11 capture backend, not the rendezvous/relay transport. On the SM-A146U Android 15 kernel, SysV `shmget` returns `ENOSYS` (errno 38), and `/proc/sysvipc/shm` is absent. The existing RustDesk 1.5.5 X11 capturer requires SysV shared memory and exits during `Capturer::new`, producing `Failed to create capturer`. The X11 display itself is healthy: X.Org/XCB queries succeed, MIT-SHM is advertised by X11, and `xwd -root` captures a non-empty framebuffer. Local hbbs/hbbr rendezvous and relay activity was observed.

The existing minimal implementation is the XCB core-protocol `GetImage` fallback in `patches/rustdesk-1.5.5-android-no-sysv-shm.patch`. It avoids SysV IPC for the fallback path and retains the original MIT-SHM fast path when available. Grok's source review also classifies the empty active-UID debug message as non-fatal for root-owned IPC peers in this PRoot/chroot arrangement. Hardware codec and AV1 tests are disabled; software VP8 was negotiated, so the failure occurs before encoder initialization.

## CI state — checked 2026-12-26

| Workflow | Run | State | Detail |
|---|---:|---|---|
| Fast ARM64 build from `c89b419` | `52001396327` | `in_progress` | All setup, pinned source checkout, bridge download, patch application, dependencies, and Rust setup completed; native build step still running; artifact upload pending. |
| Full ARM64 build from `c89b419` | `52001396332` | `in_progress` | Bridge artifact generation succeeded; ARM64 native build still running; artifact upload pending. |
| Corrected fast build from `6e64547` | `52001936055` | `pending` | Queued; no build job yet. |
| Corrected full build from `6e64547` | `52001936056` | `pending` | Queued; no build job yet. |
| Corrected static validation | `52001941262` | `success` | Static validation passed. |

The two earlier runs associated with merge commit `0332ee5` (`52001832979`, `52001833050`) are **cancelled**, not queued. The corrected build-trigger commit is `6e645470c20ab2ec0703b535ac61be78d94b7e82`; the branch documentation at `9643bed` records the current queue. The older `c89b419` pair remains active and has not yet uploaded an artifact. Do not treat a successful static check as proof of a native build.

## Corrections to prior orchestration mistakes

1. **Repository identity:** An earlier request incorrectly referred to a separate GitHub repository named `kit4initA145g-rustdesk`. Grok correctly identified that as the *local checkout directory*, not a GitHub repository. The canonical remote is `onnxscibroccoli/kit4initA145g`. Future GitHub reads/writes must use that canonical repository and the `feat/nethunter-rustdesk-local` branch.
2. **Workflow state:** An earlier status update described the `0332ee5` runs as queued/running. The authoritative GitHub run lookup shows they were cancelled. The actual corrected pair is `6e64547` runs `52001936055` and `52001936056`, both pending at this checkpoint. Future updates must derive run state from the run ID and its job/step state, not from an older README snapshot.
3. **RDC retry handling:** Several device-side RDC calls returned `Timeout - no response from device`. I then issued additional calls while the earlier remote calls were still pending. That was incorrect: it increased outstanding requests without restoring the endpoint. The pending call IDs must be polled with Desktop Commander `get_tool_result`; do not reissue the original operation while pending. Resume device-side work only after the phone endpoint responds again. The device's last verified state is not equivalent to its current state while RDC is unreachable.
4. **Verification boundary:** The RustDesk host ID was read locally, but it is intentionally omitted from this repository checkpoint. The Android RustDesk app was installed but not foregrounded at the last successful probe. The first frame, Android client foreground connection, keyboard/mouse round-trip, reconnect, and reboot persistence remain `NOT_PROVEN`.

## Safe deployment gate

Do not replace the live library until a CI artifact exists and all of these pass:

- Verify artifact SHA-256 against the workflow artifact manifest.
- Verify ELF is AArch64.
- Verify the undefined XCB symbols used by the fallback are present in the dynamic symbol table.
- Verify `DT_NEEDED` and resolve every dependency inside the Kali rootfs (not merely on the Ubuntu build runner).
- Preserve and re-verify the stock library backup SHA-256.
- Deploy only `/usr/share/rustdesk/lib/librustdesk.so` through `scripts/install-rustdesk-no-sysv-library.sh` with the explicit replacement guard.
- Require server, main IPC, and GUI health after restart; automatically restore the stock library on any failed health gate.
- Foreground the Android RustDesk app, connect to the saved Kali peer, and verify a visible first frame before declaring success.

No rootfs, XFCE, VNC, supervisor, rendezvous/relay, credentials, or stock library changes are authorized by this checkpoint. Keep PR #10 in draft until first-frame and input tests pass.
