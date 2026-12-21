# Specification Conflict and Blocker Audit — `kit4initA145g`

**Audit date:** 2026-12-20  
**Base branch audited:** `feat/dirtyinit-sud-shim` (`ca689c36fd732af6ace6e81bee8967b617b36cce`) and `feature/kali-nethunter` (`aa439e70b0e40783f05453c8bb00f289292cc69a`)  
**Target branch:** `feat/kali-root-gui-prompt-spec-resolution`  
**Evidence boundary:** Static audit of committed specifications, Java/C/Kotlin/Bash source code, and CI workflows. No live device inspection was performed.

---

## Executive Summary

Across the production specifications and codebase, **six concrete specification clauses and cross-document conflicts** actively block two primary operator goals:
1. **Kali NetHunter full root access** (real UID 0 / GID 0, full rootfs + authorized Android filesystem access, integrated bootstrap & launcher).
2. **Real-time GUI superuser pop-up** at request time allowing the operator to **Allow Once**, **Allow Always** (persistent, revocable), or **Deny**.

Crucially, none of these blockers are required by the hardware or kernel. Several are direct internal contradictions between the written spec and latent capabilities already present in `DisuBroker.java`.

---

## Detailed Blocker & Conflict Inventory

### Blocker 1 — Prohibition on Permanent ("Allow Always") Superuser Grants
- **Where it blocks:**
  - `docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md` §5 ("GUI superuser request flow"): requires grants to be *"UID-scoped/time-limited"* and only lists *"deny/allow-once/bounded-grant choices"*.
  - `disu/README.md`: restricts grant TTL to `1..31,536,000` seconds.
  - `disu/runtime/DisuBroker.java` lines 413–415 (`grant` op rejects `ttl < 1 || ttl > 31536000L`) and lines 527–530 (`request_decide` rejects `ttl < 60L || ttl > 31536000L` and only accepts `allow_once`, `grant`, or `deny`).
  - `disu/disu-ctl.c` line 74: rejects `!ttl || ttl > 31536000`.
  - `companion/.../MainActivity.kt` lines 325–329 & 344–350: pending approval dialog only offers *"Allow once"*, *"Grant 1 hour"*, and *"Deny"*; UID policy menu caps at *"Allow 365 days"*.
- **Internal contradiction:**
  - `DisuBroker.java` lines 1828 & 1839 (`pruneExpiredGrants` and `hasGrant`) **already treat `expiresAt == 0` as a permanent, non-expiring grant** (`g.expiresAt == 0 || g.expiresAt > now`). Similarly, `list` (line 471) checks `g.expiresAt == 0 || g.expiresAt > nowSeconds()`, and `loadPolicy` (line 1604) allows `expires >= 0`.
- **Impact:** The operator cannot grant persistent ("Allow Always") superuser access to Termux, Kali NetHunter, or trusted tools from a pop-up or CLI; every grant expires and causes repeat lockouts.
- **Resolution:** Formalize `expires_at: 0` as an explicit, revocable **Allow Always** (`permanent=true` / `decision="allow_always"`) grant in the spec, `DisuBroker.java`, `disu-ctl.c`, and DISU Manager UI. Retain full `SO_PEERCRED` verification, atomic `policy.json` persistence, append-only audit logging, and one-tap revocation via Manager UI or `disu-ctl deny --uid UID`.

### Blocker 2 — Passive Pull-Only Request Queue Instead of Real-Time GUI Pop-Up
- **Where it blocks:**
  - `docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md` §5 & `disu/README.md`: the broker records an ungranted `EXEC_REQ` in an in-memory `PENDING_REQUESTS` map and waits 45 seconds, expecting the user to manually open DISU Manager and tap "Pending requests".
  - `disu/runtime/DisuBroker.java` lines 1041–1056: `handleExec()` creates a `PendingRequest` and immediately blocks in `awaitPendingDecision()` without notifying or launching DISU Manager.
  - `companion/app/src/main/AndroidManifest.xml`: only registers `MainActivity` (launcher activity); there is no translucent dialog prompt Activity (`SuPromptActivity`) and no `SYSTEM_ALERT_WINDOW` permission declaration for Android 15 background-start / overlay readiness.
- **Impact:** When an app or Termux/Kali invokes `su` without an existing grant, no GUI pop-up appears. The caller silently hangs for 45 seconds and fails with `EACCES` (exit 126) unless the user races to open Manager manually.
- **Resolution:**
  - Add a non-blocking, fail-closed broker trigger (`triggerManagerPrompt`) when a `PendingRequest` is created and `policy.managerUid > 0`, invoking `/system/bin/am start` targeting `com.onnxscibroccoli.disumanager/.SuPromptActivity` with the request ID and redacted summary.
  - Add `SuPromptActivity` (translucent dialog theme) in DISU Manager that re-verifies the live request against the broker via `request_list` (never trusting Intent extras for authorization), resolves verified package names via `PackageManager.getPackagesForUid()`, and offers **Allow Once**, **Allow Always**, and **Deny**.
  - Fail closed: if `am start` fails, Manager is unregistered, or the user dismisses/times out, the broker still enforces default-deny (`EACCES`).

### Blocker 3 — Prohibitive Kali NetHunter Rootfs & Android Mount Rules + Unshipped Launcher
- **Where it blocks:**
  - `docs/TERMUX-CLI-REBOOT-BUSYBOX-NETHUNTER.md` §6 (sitting unmerged on `feature/kali-nethunter`):
    - Prohibits full Android root visibility: *"never bind all Android `/` by default"* and *"do not equate chroot UID 0 with unrestricted Android root"*.
    - Specifies a non-existent CLI contract (`kit-nethunter start --mode disu-root --grant-id <explicit-grant>`) even though neither `DisuBroker` nor `disu-ctl` has a `grant-id` concept (grants are UID-indexed).
    - Ships zero implementation (`scripts/kit-nethunter` does not exist on either branch).
- **Impact:** Development of Kali NetHunter full root access is blocked by both a missing launcher and a spec that forbids exposing full Android root/storage inside an explicitly DISU-authorized Kali root chroot.
- **Resolution:**
  - Update the spec to distinguish **unprivileged mode** (`--mode user`, no root, no Android root binds) from **DISU-authorized full-root mode** (`--mode root`, authenticated via DISU `su -u 0 -g 0` with `SO_PEERCRED` + GUI Allow Once / Allow Always approval).
  - In authorized `--mode root`, allow real UID 0 / GID 0 chroot execution with `/proc`, `/sys`, `/dev`, `/dev/pts`, Broccoli DNS resolution (`127.0.0.1`), standard Android binds (`/sdcard`, `/data`, `/system`, `/vendor`), and full Android root bind at `/android` (`--android-root`, default-on for `--mode root` or explicit flag, with clean reverse-order unmount on `stop`).
  - Ship `scripts/kit-nethunter` with `status`, `check`, `mounts`, `start --mode root|user`, and `stop`, plus host-runnable dry-run tests.

### Blocker 4 — Bootstrap (`init`) DNS Startup Path Mismatch
- **Where it blocks:**
  - `init` line 5: `DNS_START="${BROCCOLI_DNS_START:-$HOME/broccoli-dns/start.sh}"`
  - Repository layout: ships `scripts/start-broccoli-dns.sh`, not `$HOME/broccoli-dns/start.sh`.
  - Noted as an unresolved blocker in `docs/TERMUX-CLI-REBOOT-BUSYBOX-NETHUNTER.md` §2 and the second-pass audit.
- **Impact:** Running `./init` out of the repository fails on line 24 (`DNS orchestrator missing/not executable`) unless the operator manually exports `BROCCOLI_DNS_START`.
- **Resolution:** Resolve `DNS_START` automatically in `init`: honor explicit `BROCCOLI_DNS_START` first, then prefer repo-local `$(dirname "$0")/scripts/start-broccoli-dns.sh` and `$HOME/kit4initA145g/scripts/start-broccoli-dns.sh`, falling back to `$HOME/broccoli-dns/start.sh`. Preserves all mandatory hosts/Broccoli DNS invariants and passes `scripts/test-filtering-defaults.sh`.

### Blocker 5 — Bootstrap (`init`) Missing Idempotent DISU Broker Start & Health-Check
- **Where it blocks:**
  - `README.md` and `docs/TERMUX-CLI-REBOOT-BUSYBOX-NETHUNTER.md` §1/§3 document that `init` reconciles OverlayFS, hosts, and DNS, but does **not** health-check or start the detached DISU broker.
- **Impact:** After reboot and manual DirtyInit relay activation, running `~/init` leaves DISU down, breaking both Kali root launch and GUI superuser prompts until manual `app_process` commands are run.
- **Resolution:** Add an idempotent `reconcile_disu_broker` step in `init` after mandatory DNS verification:
  - Check if a healthy broker is already responding on `DISU_SOCKET` via `disu-ctl status`; if healthy, report `already-healthy` and **never** restart it.
  - Otherwise, if persistent staged artifacts + `SHA256SUMS` manifest exist in `DISU_STAGE_DIR`, verify SHA-256 checksums and start the detached `app_process` broker via `$DIRTYINIT`, then verify `disu-ctl status`.
  - If staged artifacts are not yet deployed, report `STATUS:skipped` cleanly without breaking OverlayFS/hosts/DNS bootstrap or weakening default-deny.

### Blocker 6 — Cross-Branch Spec Fragmentation & CI Branch Filter
- **Where it blocks:**
  - `docs/TERMUX-CLI-REBOOT-BUSYBOX-NETHUNTER.md` exists only on `feature/kali-nethunter`, disconnected from `feat/dirtyinit-sud-shim`.
  - `.github/workflows/disu-native.yml` and `build-disu-manager.yml` only trigger `on: push` for `feat/dirtyinit-sud-shim`, preventing automatic CI verification of feature branches.
- **Resolution:** Consolidate the updated specification on `feat/kali-root-gui-prompt-spec-resolution` and extend workflow `push.branches` on this branch so GitHub Actions builds and verifies native AArch64 binaries, Java broker/tests, and Manager APK/lint automatically.

---

## Summary Table

| # | Blocker / Conflict | Affected Files | Resolution Status (Host / Branch) | Device Status (SM-A146U Android 15) |
|---|---|---|---|---|
| 1 | No permanent ("Allow Always") grant | `CORE-DEFAULTS`, `DisuBroker.java`, `disu-ctl.c`, `MainActivity.kt` | Resolved in spec + code + tests | `THEORIZED` / `NOT_PROVEN` |
| 2 | Passive queue, no real-time GUI pop-up | `DisuBroker.java`, `AndroidManifest.xml`, `SuPromptActivity.kt` | Resolved in spec + code + tests | `THEORIZED` / `NOT_PROVEN` |
| 3 | Kali NetHunter full-root prohibition & missing launcher | `TERMUX-CLI-...`, `scripts/kit-nethunter` | Resolved in spec + launcher + tests | `THEORIZED` / `NOT_PROVEN` |
| 4 | `init` DNS path mismatch | `init` | Resolved + tested | `THEORIZED` / `NOT_PROVEN` |
| 5 | `init` missing idempotent DISU broker check/start | `init` | Resolved + tested | `THEORIZED` / `NOT_PROVEN` |
| 6 | Cross-branch spec drift & CI branch trigger | `docs/*`, `.github/workflows/*` | Resolved on branch | N/A (CI/repo) |
