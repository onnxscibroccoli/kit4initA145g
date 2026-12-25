# Deprecated DirtyInit boot watcher — automatic install disabled

`scripts/dirtyinit-watchdog.sh` is retained for one-shot diagnostics and
historical reference. The baseline-alpha workflow is manual: complete
SamsungRootKit, start DirtyInit, then run `~/init`. Automatic KSU/DirtyInit
reattachment is not part of the supported design.

The `--install` mode is now disabled: it returns exit code 64 and never creates
a Termux:Boot launcher. The previously installed
`~/.termux/boot/20-dirtyinit-watchdog` launcher was removed from the SM-A146U.

## Behavior

- Polls ~/dirtyinit id every 30 seconds by default.
- Accepts the relay only when the command returns UID 0 and
  context=u:r:init:s0; file existence or executable mode is not enough.
- Historical behavior: waited for readable `~/init` and `~/ksuinit`, then invoked `~/ksuinit` at most once per boot.
- This automatic dispatch behavior is deprecated and must not be installed for the baseline alpha.
- Logs the result to ~/dirtyinit-watch.<boot-id>.log.
- Uses a single-instance lock. It never kills another process, alters SELinux,
  changes module state, or requests a reboot/soft reboot.
- Does not replace the existing manual SamsungRootKit/DirtyInit flow.

## Current supported use

The automatic `--install` command is intentionally disabled:

```bash
bash ~/kit4initA145g/scripts/dirtyinit-watchdog.sh --install
# exits 64 with AUTO_REATTACH_DISABLED; no boot launcher is created
```

Remove an old launcher, if present:

```bash
bash ~/kit4initA145g/scripts/dirtyinit-watchdog.sh --uninstall
```

A one-shot readiness diagnostic remains available without installing a boot
launcher:

```bash
bash ~/kit4initA145g/scripts/dirtyinit-watchdog.sh --once
```

The supported initialization is always manual:

```bash
~/init
```

## Recovery semantics

The watcher does not initialize DirtyInit itself. It waits for the externally
managed relay to become live. If it dispatches ksuinit and that fails, it
stops for the boot and leaves the log/attempt marker for inspection; an
operator can rerun ~/ksuinit manually. This avoids a 30-second loop repeatedly
re-entering the full overlay/DISU/DNS/KSU initialization chain.

## Validation

    bash -n scripts/dirtyinit-watchdog.sh
    bash tests/dirtyinit-watchdog.test.sh

The test verifies identity gating, readable init readiness, one-shot marker behavior, idempotency, and that `--install` is disabled while `--uninstall` removes a legacy launcher. On the SM-A146U, `20-dirtyinit-watchdog` was removed using the supported `--uninstall` command; no watcher process remains. The unrelated overlay-image-backup and Core Automation boot entries were left untouched. No reboot was performed.
