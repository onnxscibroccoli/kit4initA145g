# Theorized Agentic Blocker Resolution

**Status:** THEORIZED / TEST IMPLEMENTATION / NOT YET DEVICE-VERIFIED
**Branch:** feat/agentic-blocker-resolution
**Base:** feat/dirtyinit-sud-shim @ ca689c36fd732af6ace6e81bee8967b617b36cce
**Date:** 2026-12-20
**Goal:** Resolve prohibitive production specifications blocking continued development, while preserving safety contracts (default-deny, SO_PEERCRED, audit, fail-closed).

## Identified Prohibitive Constraints

1. **Gate 6 UI incomplete:** Manager uses standard Activity; no floating overlay / SYSTEM_ALERT_WINDOW for timely GUI pop-up on superuser requests. Pending queue is in-memory, 45s default-deny.
2. **No "Allow always" path without heavy confirmation:** Grants are time-bounded; persistent allow requires explicit `I_ACCEPT_ROOT_RISK` and admin identity. Blocks fluid Kali/dev workflows.
3. **Kali NetHunter not integrated:** Historical artifacts exist; no launcher, no scoped full-root path under DISU. Docs mark NOT YET INTEGRATED.
4. **Broker not restored by `~/init`:** Manual post-reboot start required; one-command restoration incomplete.
5. **Inert package store / no safe module activation:** Blocks real Magisk/KernelSU or DISU-native modules.
6. **Full `/system` OverlayFS prohibited** by MS_PRIVATE failure; only file-level hosts bind.
7. **External IPv6 DNS interception open** (kernel NAT absent).
8. **BusyBox proposed only.**
9. **Reboot lifecycle and artifact staging unproven.**

## Theorized Resolutions (Agentic Test Implementation)

### 1. GUI Superuser Pop-up (Allow once / Allow always / Deny)

- Add `SYSTEM_ALERT_WINDOW` permission to Manager manifest (theorized).
- On pending request (via control RPC or local broadcast from broker), Manager shows a floating dialog overlay with:
  - App identity, UID, command summary, risk warning.
  - Buttons: **Allow once** (TTL ~60s), **Allow always** (persistent or 1-year TTL grant, requires confirmation dialog with `I_ACCEPT_PERSISTENT_ROOT_RISK`), **Deny**.
- Approval flows through authenticated Manager control RPC (0x09). Broker rechecks policy before spawn.
- Queue remains default-deny on timeout/unavailability.
- Audit every decision.

**Safety preserved:** UI is not authorization; only registered Manager UID can approve. No silent grants.

### 2. Kali Full Root Access (Controlled)

- New `scripts/kit-nethunter` (stub):
  - `status` / `check`: read-only preflight (rootfs hash, mounts, DISU broker health).
  - `start --mode user`: unprivileged chroot where possible.
  - `start --mode disu-root --grant-id <id>`: requires explicit pre-granted or on-request GUI approval; enters chroot with UID 0, scoped binds (not full `/`), DNS, and cleanup on stop.
- Full root inside chroot under DISU grant; does not imply unrestricted Android root outside chroot.
- Integration with GUI pop-up for first-time or elevated commands.

**Status:** Blueprint + stub script. Historical rootfs artifacts must still be recovered and hashed.

### 3. Idempotent Broker Restoration in `~/init`

- After relay + overlay + hosts + DNS reconciliation:
  - Check staged artifact manifest (SHA-256).
  - If no healthy broker listening on socket, start detached `app_process` broker.
  - Health-check: `disu-ctl status`, socket ownership, policy default-deny.
  - Never restart a healthy broker.
- Document as required acceptance gate.

### 4. Spec Relaxations for Development Continuity

- Update CORE-DEFAULTS to note that persistent grants are allowed under explicit Manager confirmation and audit.
- Module matrix: mark theorized DISU-native backend path for no-op fixtures first.
- Progress ledger entry for this branch.
- Explicit labels: all changes here are THEORIZED until device acceptance.

### 5. Remaining Open (Not Resolved Here)

- Full `/system` OverlayFS (kernel/mount propagation).
- External IPv6 DNS (kernel CONFIG_IP6_NF_NAT).
- Real provider (Magisk/KernelSU) installation on device.
- Reboot acceptance run.

## Next Steps

1. Implement Manager overlay dialog and permission.
2. Add broker start logic to `init` with tests.
3. Flesh out `kit-nethunter` preflight and reversible launch.
4. Device test under manual DirtyInit relay.
5. Update ledger and CI.

All implementation in this branch is for testing the resolution path. Do not deploy to production without independent review and acceptance.


## Implementation boundary update — 2026-12-21

The current `scripts/kit-nethunter` is a read-only preflight and dry-run planner. Its `--execute` option fails closed with exit 78 because scoped bind-mount setup, mount-namespace isolation, ownership tracking, and reverse-order cleanup are not implemented. The `--grant-id` value is an audit reference only; it is not a broker-issued credential. No Kali chroot launch or Android-wide root bind is currently available through this script.


## Current device discovery — 2026-12-21

The device already contains a Kali GNU/Linux Rolling 2025.4 rootfs at `/data/local/tmp/kali/rootfs` and a PRoot binary at `/data/local/tmp/kali/bin/proot`. The existing `~/bin/nh` wrapper runs PRoot `-0` through `rish` and binds Android `/` at `/android`; PRoot UID 0 is emulated, and host access follows the Shizuku shell identity. The `kit-nethunter` preflight now prefers this existing rootfs as a candidate. A direct chroot smoke test was killed; PRoot under DISU root returned 137; direct PRoot under Termux returned Function not implemented. The PRoot rootfs therefore is not yet running with true Android root privileges.

The requested true-root chroot design still requires DISU authorization and a private mount namespace. Android `/` access should be an explicit, separately confirmed bind into the chroot at `/android`; it must not be mounted by default. No such true-root bind or chroot launch is implemented yet, and `--execute` remains blocked.

A source-built Termux `disu-ctl` successfully queried the current broker: admin UID 10347, Manager UID 10411, `allow_all_cli=false`, and three active UID grants for 0, 10411, and 10347. The Termux UID 10347 already has an active grant. No grant was added or changed. The persistent-grant sidecar could not be inspected through the unprivileged filesystem view.


## DISU root and Kali execution probes — 2026-12-21

The Termux `su` shim is present at `/data/local/tmp/disu/bin/su` (SHA-256 `c90507b5b53db27415a1fa6e39378defdbe0c4401866fab83e5b50e162e4839b`). A read-only `su -c id` probe returned `uid=0(root) gid=0(root)` in `u:r:toolbox:s0`. Broker status/list report `allow_all_cli=false`, three active UID grants (0, 10411, 10347), and an active grant for Termux UID 10347 expiring 2027-12-20T19:49:14Z. No new grant was created.

Kali execution remains unresolved: a direct chroot smoke test was killed; PRoot launched through DISU root returned 137; PRoot launched directly as Termux returned `Function not implemented`. The legacy rish/PRoot wrapper does start and displays emulated UID 0 plus an `/android` view, but it is not true Android root. Do not describe this as a full-root Kali environment.
