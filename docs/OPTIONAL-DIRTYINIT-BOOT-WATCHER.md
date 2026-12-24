# Optional DirtyInit boot watcher

scripts/dirtyinit-watchdog.sh is an opt-in Termux-side watcher for boots where
SamsungRootKit/DirtyInit become available after Termux starts.

## Behavior

- Polls ~/dirtyinit id every 30 seconds by default.
- Accepts the relay only when the command returns UID 0 and
  context=u:r:init:s0; file existence or executable mode is not enough.
- Waits for executable ~/init and the ~/ksuinit entrypoint.
- Writes a boot-ID-scoped attempt marker before dispatching ~/ksuinit.
  It invokes the entrypoint at most once per boot, even if that attempt fails.
- Logs the result to ~/dirtyinit-watch.<boot-id>.log.
- Uses a single-instance lock. It never kills another process, alters SELinux,
  changes module state, or requests a reboot/soft reboot.
- Does not replace the existing manual SamsungRootKit/DirtyInit flow.

## Install (opt-in only)

Install Termux:Boot from its trusted distribution and grant its normal startup
permission. Then, after this repository is present under ~/kit4initA145g:

    bash ~/kit4initA145g/scripts/dirtyinit-watchdog.sh --install

This writes ~/.termux/boot/20-dirtyinit-watchdog; it does not start the
watcher immediately. Termux:Boot must be enabled by the device owner. To remove
the launcher:

    bash ~/kit4initA145g/scripts/dirtyinit-watchdog.sh --uninstall

Run a one-shot readiness check without installing the boot launcher:

    bash ~/kit4initA145g/scripts/dirtyinit-watchdog.sh --once

Default interval is 30 seconds. A test can override it with
DIRTYINIT_WATCH_INTERVAL_SECONDS (5..300). Override the binary or state
directory only for controlled tests using DIRTYINIT_WATCH_BIN and
DIRTYINIT_WATCH_STATE_DIR.

## Recovery semantics

The watcher does not initialize DirtyInit itself. It waits for the externally
managed relay to become live. If it dispatches ksuinit and that fails, it
stops for the boot and leaves the log/attempt marker for inspection; an
operator can rerun ~/ksuinit manually. This avoids a 30-second loop repeatedly
re-entering the full overlay/DISU/DNS/KSU initialization chain.

## Validation

    bash -n scripts/dirtyinit-watchdog.sh
    bash tests/dirtyinit-watchdog.test.sh

A passing host test is not proof that Termux:Boot is installed or that the
watcher has been installed/launched on the phone.
