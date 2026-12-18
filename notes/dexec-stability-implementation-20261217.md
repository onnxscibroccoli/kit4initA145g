# DirtyInit DEXEC stability implementation — 2026-12-17

## Source and build

- Source repository: `$HOME/DirtyInit-source`
- Source HEAD before patch: `0b00e38ae18842910a79c4156ee9bda07b8abaf5`
- Modified file: `native/dirtyinit.c`
- Source worktree: modified, not yet committed; original source snapshot is preserved as `native/dirtyinit.c.pre-stable-20261217`.
- Exact unified diff: `patches/dirtyinit-dexec-stability-20261217.patch`
- Patch length: 283 lines.
- Patch SHA-256: `02c9c815f56fd786cee86df4ba26a000b9ecfcbfe90b8fe1db994cec6e5ca182`
- Patch application scripts:
  - `patches/patch-dexec-stability.py` SHA-256 `e57389e4960897d1c7c251c5042caca052331ce48c180b271f3de2515303a25c`
  - `patches/patch-dexec-main-status.py` SHA-256 `0ebf38879b97fd7fcaea64c9a7c14e711677f9331a1895fed2253a054b11b662`

A separate binary was built as `$HOME/dirtyinit-stable-v2`. The original installed `$HOME/dirtyinit` and the earlier source-build binary were not overwritten.

Stable-v2 SHA-256:
`e2e43325bc77d21e06cfc106bfb6af11e2afc0a630b8ad325c5af8cd3f1c1205`

## Changes

1. Exec-context readback is mandatory for non-empty target contexts. Mismatch, empty readback, or readback failure aborts execution.
2. A stale exec context must be cleared successfully before a new DEXEC operation.
3. execve request/response send and receive failures are checked.
4. The child wait path propagates real exit codes and signals. Timeout returns 124; unrecognized wait status returns 125.
5. Direct DEXEC and absolute-path shorthand preserve argv boundaries rather than joining and reparsing strings.
6. Main command/raw/file modes propagate dispatch status; file mode returns the last nonzero command result.
7. Cleanup attempts to clear exec context and reports failure rather than silently claiming success.

## Verification

- Explicit netd-domain shell: UID 0, context `u:r:netd:s0`, exit 0.
- Child exit 23: reported as 23 and propagated to Termux as 23.
- Successful netd invocation immediately after exit 23: passed.
- Auto-label execution of `/system/bin/id`: transitioned to toolbox and exited 0.
- `dexec-safe.sh`: exit-0, exit-23, and argument-with-spaces tests passed.
- `~/bin/dexec`: wrapper invocation passed.
- The wrapper has a strict maximum of 12 attempts, logs each attempt, retries only failures before a child starts, and does not retry after child start, signal termination, or timeout. This avoids duplicate side effects.

## SELinux execution boundary

This implementation does not make every arbitrary binary executable in every domain. The kernel still requires a valid SELinux entrypoint and the target domain must have the required permissions/capabilities.

A custom C helper in `/data/local/tmp` was killed by SIGKILL when launched via DEXEC in netd and init domains, including after temporary file-label tests. The wrapper correctly reports the signal and does not retry. No SELinux bypass or alternate injection mechanism was installed.

The supported path remains:
- use system binaries with valid entrypoint labels;
- use explicit `-d <domain>` when the selected domain is known;
- use auto-label mode for system entrypoints;
- use file-driven shell scripts when the shell entrypoint is permitted;
- verify child exit status and a remote marker.

## Shell integration

- `$HOME/bin/dexec` calls `$HOME/dexec-safe.sh`.
- `~/init` exports `BROCCOLI_DEXEC_BIN=$HOME/dirtyinit-stable-v2` and prepends `$HOME/bin` to PATH.
- `~/init --dns` optionally invokes the resolver start orchestrator.
- `~/init` and the wrapper scripts passed `bash -n`.
- The original relay binary remains the OverlayFS/bootstrap CLI; DEXEC-specific commands use stable-v2.

