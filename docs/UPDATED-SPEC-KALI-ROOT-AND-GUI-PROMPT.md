# Updated Production Specification: Kali Full Root Access & Real-Time GUI Superuser Prompts

**Status:** Proposed / Theorized Test Implementation on branch `feat/kali-root-gui-prompt-spec-resolution`  
**Supersedes conflicting clauses in:**
- `docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md` §5 (GUI superuser request flow & grant duration limits)
- `disu/README.md` (TTL-only grant restriction & passive-only pending queue)
- `docs/TERMUX-CLI-REBOOT-BUSYBOX-NETHUNTER.md` §2, §3, §6 (DNS path mismatch, missing broker reconciliation, and Kali full-root bind/grant prohibitions)

**Preserves unchanged (mandatory invariants):**
- Manual DirtyInit relay prerequisite (`uid=0`, `u:r:init:s0`); Termux:Boot never creates privilege.
- Mandatory default-on approved `/system/etc/hosts` file-level bind + Broccoli DNS (DoT upstream, IPv4 REDIRECT, no `--disable-hosts`, no stock fallback).
- DISU 12-byte wire protocol (`0x44495355`, v1, opcodes `0x01`–`0x0C`, XTE3 extension).
- Kernel `SO_PEERCRED` peer credential verification; never trust caller-supplied package strings.
- Default-deny policy when Manager is unavailable, unregistered, dismissed, or times out.
- Atomic `policy.json` persistence (temp sibling + fsync + rename) and append-only root-owned JSONL audit log.
- Inert module package store until provider/rollback acceptance gates pass.

---

## 1. Superuser Grant Policy: Allow Once, Allow Always, Bounded TTL, and Deny

### 1.1 Grant Semantics
DISU supports four explicit authorization outcomes for any requesting UID verified via kernel `SO_PEERCRED`:

| Action | Wire / RPC Representation | Persistence | Scope & Revocation |
|---|---|---|---|
| **Allow Once** | `op="request_decide", decision="allow_once"` | Ephemeral (single waiting `EXEC_REQ`) | Resumes only the waiting request; creates no stored grant. |
| **Allow Always** | `op="request_decide", decision="allow_always"` or `op="grant", uid=U, permanent=true` (or `ttl=0`) | Persisted in `policy.json` with `"expires_at": 0` | Applies to future `EXEC_REQ` from UID `U` across broker restarts until explicitly revoked via `deny --uid U` or Manager UI. |
| **Allow Bounded** | `op="request_decide", decision="grant", ttl=T` or `op="grant", uid=U, ttl=T` (`1..31,536,000` s) | Persisted in `policy.json` with `"expires_at": now + T` | Automatically pruned on expiry; revocable anytime via `deny`. |
| **Deny / Revoke** | `op="request_decide", decision="deny"` or `op="deny", uid=U` | Removes any existing grant for UID `U` and saves `policy.json` atomically | Immediately denies waiting/future requests; default-deny remains active. |

### 1.2 Policy Persistence & Audit Requirements
- `policy.json` schema remains v1 backward-compatible: `{"uid": <int>, "expires_at": 0}` denotes an **Allow Always** grant.
- `list` control RPC reports `uid=<U> expires_at=0 permanent=true active=true` for permanent grants and `permanent=false` for time-bounded grants.
- Every `allow_once`, `allow_always`, bounded `grant`, `deny`, timeout, and execution outcome is written to the append-only JSONL audit log.
- `allow_all_cli` remains `false` by default and is never required for Kali or Manager operation.

---

## 2. Real-Time GUI Superuser Pop-Up Flow (Android 15 / SDK 35)

### 2.1 End-to-End Request Flow
1. Caller (e.g. Termux, Kali launcher, or an Android app) invokes DISU `su` (`EXEC_REQ`).
2. Broker extracts peer `(uid, gid, pid)` from kernel `SO_PEERCRED`.
3. If `hasGrant(policy, peer.uid)` is true (permanent `expires_at == 0` or unexpired `expires_at > now`), broker proceeds directly to execution.
4. Otherwise, broker creates a bounded in-memory `PendingRequest` (redacting secret-like CLI tokens) and audits `exec_pending`.
5. **Real-time GUI Pop-Up Trigger:** If `policy.managerUid > 0`, broker asynchronously launches DISU Manager's dedicated prompt Activity via `/system/bin/am start`:
   - Action: `com.onnxscibroccoli.disumanager.ACTION_SU_PROMPT`
   - Component: `com.onnxscibroccoli.disumanager/.SuPromptActivity`
   - Extras: `request_id`, `uid`, `gid`, `pid`, `command` (redacted summary), `created_at`.
   - Test hook: `DISU_PROMPT_CMD` environment override allows deterministic host/CI verification without requiring Android `am`; `DISU_DISABLE_PROMPT_TRIGGER=1` disables spawning in non-UI tests.
6. **Manager Verification & Display (`SuPromptActivity`):**
   - Renders as a translucent dialog Activity (`Theme.Material.Light.Dialog.Alert`, `excludeFromRecents="true"`) immediately over the current task.
   - Re-queries the live broker via authenticated `CTL_REQ` (`op="request_list"`) to verify the pending request exists and matches the broker's kernel-verified `uid`, `gid`, `pid`, and command summary. Intent extras are never trusted as authorization.
   - Resolves verified package name(s) for `uid` via `PackageManager.getPackagesForUid(uid)`.
   - Displays verified app/package identity, UID, PID, command summary, and three explicit buttons: **Allow Once**, **Allow Always**, and **Deny**.
7. **Authenticated Decision & Execution:**
   - Tapping a button sends `CTL_REQ` (`op="request_decide"`, `id`, `decision`) over the Unix domain socket. Broker verifies `SO_PEERCRED` matches `policy.managerUid` (or admin/root).
   - Broker wakes the waiting `EXEC_REQ` thread:
     - `allow_once`: resumes this request only.
     - `allow_always`: atomically writes `expires_at: 0` grant to `policy.json` and resumes.
     - `deny`: returns `EACCES` (13) / exit 126.
8. **Fail-Closed Guarantee:** If `am start` fails, Manager is unregistered/uninstalled, the user dismisses the dialog, or the 45-second timeout expires, the broker removes the pending request and returns `EACCES` (default-deny).

### 2.2 Android 15 Readiness Notes
- `AndroidManifest.xml` declares `SYSTEM_ALERT_WINDOW` as an optional capability for reliable background-to-foreground prompt presentation on Android 15 (SDK 35). Even without overlay permission granted, `am start` from the root/init-context broker launches `SuPromptActivity` directly.
- Active grants view in `MainActivity` clearly labels `expires_at=0` grants as **Always (persistent)** and provides one-tap **Revoke** (`op="deny"`).

---

## 3. Kali NetHunter Full Root Access Architecture

### 3.1 Operating Modes
The `scripts/kit-nethunter` CLI supports two distinct modes:

1. **`--mode root` (Full Root Access via DISU):**
   - Executes through DISU `su -u 0 -g 0` so Kali runs with **real UID 0 / GID 0** inside the Android init/root context.
   - On first run (without a grant), triggers the real-time DISU Manager GUI pop-up so the operator can tap **Allow Once** or **Allow Always** for their Termux UID.
   - Mounts core virtual filesystems inside the Kali rootfs:
     - `/proc` (`proc`), `/sys` (`sysfs`), `/dev` (`--bind`), `/dev/pts` (`devpts`), `/dev/shm` (`tmpfs`).
   - Mounts Android storage & system paths for full root interoperability:
     - `/sdcard` -> `<rootfs>/sdcard`
     - `/data` -> `<rootfs>/android/data`
     - `/system` -> `<rootfs>/android/system`
     - `/vendor` -> `<rootfs>/android/vendor`
     - Full Android root `/` -> `<rootfs>/android` when `--android-root` is enabled (default-on for `--mode root`, disableable via `--no-android-root`).
   - Writes/verifies `<rootfs>/etc/resolv.conf` pointing to Broccoli DNS (`nameserver 127.0.0.1`) so Kali inherits mandatory DoT + ad/tracker/malware filtering.
   - Never modifies or unmounts host `/dev/.overlay` or `/system/etc/hosts`.

2. **`--mode user` (Unprivileged Termux / proot Mode):**
   - Runs without DISU root or Android root bind mounts (uses `proot` if installed). Useful when DirtyInit relay is not active.

### 3.2 CLI Surface (`scripts/kit-nethunter`)
```bash
kit-nethunter status [--rootfs PATH]
kit-nethunter check [--rootfs PATH]
kit-nethunter mounts [--rootfs PATH]
kit-nethunter start --mode root [--rootfs PATH] [--android-root|--no-android-root] [--bind SRC:DST]... [--dry-run] [-- COMMAND...]
kit-nethunter start --mode user [--rootfs PATH] [--dry-run] [-- COMMAND...]
kit-nethunter stop [--rootfs PATH] [--dry-run]
```

### 3.3 Cleanup & Reversibility
- `kit-nethunter stop` unmounts chroot mount points in strict reverse depth order (`/dev/pts`, `/dev/shm`, `/dev`, `/proc`, `/sys`, custom/Android binds) and verifies no chroot mount under `<rootfs>` remains.
- Never formats, deletes, or overwrites the Kali rootfs or archive.

---

## 4. Bootstrap (`init`) Reconciliation Fixes

1. **DNS Startup Path Resolution:**
   - `init` honors an explicit `BROCCOLI_DNS_START` environment variable if set.
   - Otherwise, it automatically selects `$(dirname "$0")/scripts/start-broccoli-dns.sh`, then `$HOME/kit4initA145g/scripts/start-broccoli-dns.sh`, then `$HOME/broccoli-dns/start.sh`.
   - Mandatory hosts bind, approved SHA-256 verification, Broccoli DNS verification, and regression checks remain strictly enforced.

2. **Idempotent DISU Broker Reconciliation:**
   - After DNS functional queries pass, `init` runs `reconcile_disu_broker`:
     - If `disu-ctl status` succeeds against `DISU_SOCKET`, log `STATUS:already-healthy` and do **not** kill or restart the running broker.
     - Else if `DISU_STAGE_DIR` contains `SHA256SUMS` and staged DEX/JNI artifacts, verify SHA-256 digests and launch detached `app_process` broker via `$DIRTYINIT`, then poll `disu-ctl status` to confirm readiness.
     - Else log `STATUS:skipped` (artifacts not yet staged) without failing the OverlayFS/hosts/DNS bootstrap.

---

## 5. Verification Boundary (Host vs Device)

- **Verified by host execution / CI:**
  - Protocol static assertions and C builds (`disu_shim`, `disu-ctl`, `dirtyinit-sud`).
  - Broker unit tests for `allow_once`, `allow_always` persistence/reload/revocation, timeout default-deny, and `DISU_PROMPT_CMD` pop-up trigger.
  - `kit-nethunter` CLI, preflight, mount-plan, and reverse-unmount dry-run tests.
  - `init` DNS path resolution, mandatory filtering regression (`scripts/test-filtering-defaults.sh`), and idempotent broker checks.
  - Android Manager APK compilation and lint (via GitHub Actions `disu-native.yml` / `build-disu-manager.yml`).
- **`THEORIZED` / `NOT_PROVEN` on physical SM-A146U (Android 15 / SDK 35):**
  - Live `am start` pop-up latency and window focus under One UI / Android 15 background activity launch rules.
  - Real on-device Kali NetHunter rootfs chroot mount/exec/cleanup with live DirtyInit relay and DISU broker.
  - Full reboot-and-restore acceptance of `init` with staged DISU artifacts on device.
