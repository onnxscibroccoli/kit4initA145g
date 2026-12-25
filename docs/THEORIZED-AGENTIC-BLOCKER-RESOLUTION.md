# Theorized Agentic Blocker Resolution

**Status:** THEORIZED / TEST IMPLEMENTATION / NOT YET DEVICE-VERIFIED
**Branch:** feat/agentic-blocker-resolution
**Base:** feat/dirtyinit-sud-shim @ ca689c36fd732af6ace6e81bee8967b617b36cce
**Date:** 2026-12-20
**Goal:** Resolve prohibitive production specifications blocking continued development, while preserving safety contracts (default-deny, SO_PEERCRED, audit, fail-closed).

## Identified Prohibitive Constraints

1. **Gate 6 UI incomplete:** Manager uses standard Activity; no floating overlay / SYSTEM_ALERT_WINDOW for timely GUI pop-up on superuser requests. Pending queue is in-memory, 45s default-deny.
2. **No "Allow always" path without heavy confirmation:** Grants are time-bounded; persistent allow requires explicit `I_ACCEPT_ROOT_RISK` and admin identity. Blocks fluid Kali/dev workflows.
3. **Kali NetHunter partially integrated:** the DISU-backed PRoot hybrid mode and CLI wrapper are device-verified; true chroot and unrestricted kernel capabilities remain unimplemented.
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

The true `disu-root` chroot path remains read-only and fails closed with exit 78 because scoped bind-mount setup, mount-namespace isolation, ownership tracking, and reverse-order cleanup are not implemented. A separate `disu-proot` mode now runs PRoot under the Termux UID with emulated guest UID 0, binds Android `/` at `/android`, and exposes the DISU `su` shim for explicit host-root commands. The `--grant-id` value remains an audit reference only; it is not a broker-issued credential.


## Current device discovery — 2026-12-21

The device contains Kali GNU/Linux Rolling 2025.4 at `/data/local/tmp/kali/rootfs` and PRoot at `/data/local/tmp/kali/bin/proot`. The legacy `~/bin/nh` wrapper still provides rish-based PRoot with emulated UID 0. The new `~/bin/nh-disu` wrapper runs PRoot under Termux with `LD_PRELOAD` unset, maps Android `/` at `/android`, and exposes the DISU `su` shim. Device verification inside Kali showed emulated UID 0 and `su -c id` returning actual UID 0 in `u:r:toolbox:s0`. The PRoot process itself remains Termux UID; explicit `su -c` is required for actual Android-root operations. Direct chroot was killed and PRoot under DISU root returned 137, so true chroot and unrestricted kernel capabilities remain unavailable.

The requested true-root chroot design still requires DISU authorization and a private mount namespace. Android `/` access should be an explicit, separately confirmed bind into the chroot at `/android`; it must not be mounted by default. No such true-root bind or chroot launch is implemented yet, and `--execute` remains blocked.

A source-built Termux `disu-ctl` successfully queried the current broker: admin UID 10347, Manager UID 10411, `allow_all_cli=false`, and three active UID grants for 0, 10411, and 10347. The Termux UID 10347 already has an active grant. No grant was added or changed. The persistent-grant sidecar could not be inspected through the unprivileged filesystem view.


## DISU root and Kali execution probes — 2026-12-21

The Termux `su` shim is present at `/data/local/tmp/disu/bin/su` (SHA-256 `c90507b5b53db27415a1fa6e39378defdbe0c4401866fab83e5b50e162e4839b`). A read-only `su -c id` probe returned `uid=0(root) gid=0(root)` in `u:r:toolbox:s0`. Broker status/list report `allow_all_cli=false`, three active UID grants (0, 10411, 10347), and an active grant for Termux UID 10347 expiring 2027-12-20T19:49:14Z. No new grant was created.

Kali hybrid execution is now device-verified: PRoot runs under Termux with emulated UID 0, Android `/` at `/android`, and explicit DISU `su -c` returning real UID 0. Do not describe this as unrestricted root inside Kali: the PRoot process remains Termux UID and raw kernel capabilities are not inherited. True chroot remains unresolved.


## Implementation update — 2026-12-20: Kali DISU PRoot bridge

The earlier direct-Termux PRoot failure (Function not implemented) was resolved by unsetting Termux LD_PRELOAD and copying the matching libtalloc.so.2 into Termux-private storage. scripts/kit-nethunter now has a device-tested disu-proot mode and scripts/nh-disu is installed as ~/bin/nh-disu. The mode runs PRoot under the Termux UID, emulates guest UID 0, binds Android / at /android, and exposes the DISU su shim with DISU_SOCKET configured. Device verification: Kali id reports emulated UID 0; su -c id returns actual UID 0 in u:r:toolbox:s0. This is a hybrid root bridge, not unrestricted root inside the PRoot process: host permissions remain Termux UID unless an explicit su -c command is issued, and raw kernel capabilities/mount namespaces are not inherited. The true disu-root chroot path remains fail-closed because direct chroot was killed and PRoot under DISU root returned 137.
