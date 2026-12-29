# Kali Terminal, Android Root Terminal, and the Termux Kali shell

Device: Samsung SM-A146U, Android 15, Termux user `u0_a347`, Kali rootfs
`/data/local/tmp/kali/rootfs`.

**Status: host-tested only. On-device behavior is NOT_PROVEN.** Nothing here has
been run on the phone yet.

## Branch base

This work is on `feat/kali-terminal-launchers`, branched from
`feat/nethunter-rustdesk-local` (PR #10). That is the only branch that contains
the XFCE/Xvnc desktop scripts (`scripts/nethunter-rustdesk-xstartup.sh`,
`scripts/nethunter-rustdesk-start.sh`). `scripts/nh-disu` is byte-identical on
`main`, PR #7, PR #6 and PR #10. `scripts/kit-nethunter` differs: PR #10 adds the
KSU direct-root bridge for PRoot (`check_proot`), and PR #7 adds
`prepare_proot_home`. The new files call those scripts and do not modify them,
so they work with either version. They do not depend on PR #7 or PR #6.

## 1. Termux Kali shell: `scripts/kali-shell`

What the existing entrypoint does:

- `scripts/nh-disu` lines 4-12: requires `$HOME/kit4initA145g/scripts/kit-nethunter`
  and `$ROOTFS/bin/bash`, defaults the guest command to `/bin/bash --login`, then
  `exec bash "$KIT" start --mode proot -- "$@"`.
- `scripts/kit-nethunter` `start --mode proot` (lines 169-198) runs pinned PRoot
  with `-0`, binds Android `/` at `/android`, and puts the DISU `su` shim first on
  the guest PATH. `check_proot` (lines 74-91) verifies the PRoot and libtalloc
  SHA-256 pins, then accepts KSU direct root only when uid is 0 and the context is
  `u:r:ksu:s0`; otherwise it requires a healthy DISU broker (`check_broker`,
  lines 64-72: shim present, socket present, `disu-ctl` present, health and
  default-deny check).
- `--mode root` / `disu-root` is the real chroot. `check_root_chroot`
  (lines 94-109) detects the Samsung DEFEX SafePlace SIGKILL and exits 77 before
  creating mounts. See `docs/BLOCKER-RESOLUTION-IMPLEMENTATION.md` line 81.
  The repo has no override for this, and `kali-shell` adds none.

`kali-shell` prints five timestamped steps, each preflight bounded by
`KALI_SHELL_STEP_TIMEOUT` seconds (default 20):

```text
[16:53:51] [1/5] locating repo ... ok (/data/data/com.termux/files/home/kit4initA145g)
[16:53:51] [2/5] checking rootfs ... ok (/data/local/tmp/kali/rootfs)
[16:53:51] [3/5] checking entrypoint ... ok (nh-disu -> kit-nethunter start --mode proot)
[16:53:51] [4/5] PRoot preflight ... ok (KSU direct root (uid 0, u:r:ksu:s0))
[16:53:51] [5/5] checking terminal ... ok (TTY ok, TERM=xterm-256color)
```

If a step stops printing, that step is where it is stuck. A step that exceeds the
timeout stops with `TIMED OUT` and exit 124.

Behavior:

- Repo path: `KIT_HOME` (default `$HOME/kit4initA145g`). If `KIT_HOME` is not set
  and `$HOME/kit4initA145g/scripts/kit-nethunter` is missing, it falls back to
  `$HOME/kit4initA145g-rustdesk` and says so. `nh-disu` hardcodes
  `$HOME/kit4initA145g`, so when the checkout is elsewhere `kali-shell` calls that
  checkout's `kit-nethunter start --mode proot` directly with the same arguments.
- Step 4 runs `kit-nethunter check --mode proot`, the same preflight `start` runs.
- TTY: if stdin or stdout is not a terminal, it re-runs itself once under
  `script -qefc` (util-linux) so the Kali shell gets a PTY. If `script` is missing
  or `KALI_SHELL_NO_PTY_WRAP=1`, it stops with exit 74. `TERM` defaults to
  `xterm-256color` when unset or `dumb`. `stty sane` runs on exit.
- `--check` runs steps 1-5 only and never starts Kali.
- `--mode root`, `root`, `disu-root`: refused with the DEFEX message, exit 77.
- Arguments after `--` replace `/bin/bash --login` inside Kali.

Install and use in Termux:

```bash
cd ~/kit4initA145g-rustdesk        # or the checkout that has this branch
KIT_HOME="$PWD" bash scripts/kali-shell --check
bash scripts/kali-shell
```

Optional Termux:Widget shortcuts (Termux:Widget reads `~/.shortcuts/`):

```bash
bash scripts/setup-xfce-kali-launchers.sh --dry-run --termux-shortcuts
bash scripts/setup-xfce-kali-launchers.sh --termux-shortcuts
```

This installs `desktop/termux-shortcuts/kali-shell` and
`desktop/termux-shortcuts/android-root-terminal` into `~/.shortcuts/`.

## 2. Kali Terminal (desktop launcher, dock default)

The XFCE desktop on Xvnc `:1` runs **inside** the Kali PRoot guest
(`scripts/nethunter-rustdesk-start.sh` lines 23 and 133 start `vncserver :1`
through `kit-nethunter start --mode proot`). A launcher there must not call
Termux's `nh-disu`: the session is already inside Kali, and `nh-disu` is a
Termux-side script whose job is to start PRoot from Termux.

`desktop/applications/kali-terminal.desktop` therefore runs
`/root/.local/bin/kali-terminal-launch` with `Terminal=false`, so the desktop
never hands the command to an unspecified shell. `kali-terminal-launch` picks
the first available of `xfce4-terminal`, `qterminal`, `x-terminal-emulator`,
`xterm` and opens it with `/bin/bash --login`. `xfce4-terminal` rendered on
display `:1` on 2026-12-26 (`docs/KALI-XFCE-RUSTDESK-DESKTOP-20261226.md`
line 89). If no emulator exists it stops with exit 69 instead of running a shell
without a window.

Guest UID 0 in PRoot is emulated. This is a Kali shell, not Android root.

## 3. Android Root Terminal (distinct from Kali)

`desktop/applications/android-root-terminal.desktop` runs
`/root/.local/bin/android-root-terminal`. Its name is
"Android Root Terminal (not Kali)", its icon is `dialog-warning`, the window
title is "ANDROID ROOT - not Kali", and the shell prints
`*** ANDROID ROOT - not Kali ***` plus the broker used and `id`.

How it reaches root:

- **Inside the Kali PRoot desktop:** `kit-nethunter` binds Android `/` at
  `/android` and exposes the DISU shim under `/android/data/local/tmp/disu`
  (`scripts/kit-nethunter` lines 172-179;
  `docs/BLOCKER-RESOLUTION-IMPLEMENTATION.md` line 83 records `su -c id` from
  inside the guest returning real host UID 0 through DISU). The helper probes
  `/android/data/local/tmp/disu/bin/su -u 0 -g 0 -c id` and continues only if the
  output contains `uid=0(root)`. No KernelSU path from inside PRoot is verified
  in the repo, so none is tried there.
- **In Termux** (including the Termux:Widget shortcut): first KernelSU `su -M`,
  using the candidate list and acceptance test from `scripts/ksuinit`
  (`resolve_ksu_su`: uid 0 and `u:r:ksu:s0`). `su -M` from Termux returned root
  on 2026-12-26 (`docs/ANDROID-MEMORY-RDC-INVESTIGATION-20261226.md` lines 12,
  26-28). If that fails, DISU `su -u 0 -g 0`, accepted only for `uid=0(root)`.
  DISU from Termux has failed before: after a KernelSU late-load that switched
  SELinux to Enforcing, `/data/local/tmp/disu/bin/su` returned
  `Permission denied` (exit 126) (`README.md` line 89), and on 2026-12-26 the
  RustDesk server manager reported the DISU root bridge unavailable while direct
  KSU checks passed (`docs/ANDROID-RUSTDESK-FOLLOWUP-20261226.md` line 202).

If no broker proves root, it prints `STOP: ...`, says it never falls back to an
unprivileged shell, waits (Enter, or 20 seconds without a TTY), and exits 77.
`android-root-terminal --check` probes only.

The interactive DISU shell relies on the shim starting `/system/bin/sh` when no
`-c` is given (`disu/disu_shim.c` lines 147-159). Whether the production broker
grants an interactive request from the desktop session is NOT_PROVEN.

## 4. XFCE setup

```bash
bash scripts/setup-xfce-kali-launchers.sh --dry-run
bash scripts/setup-xfce-kali-launchers.sh
```

Run it from the checkout. It writes into `/data/local/tmp/kali/rootfs/root`
(or `/root` when run inside the Kali desktop). If that directory is not writable
(unprivileged Termux can be denied by SELinux,
`docs/ANDROID-RUSTDESK-FOLLOWUP-20261226.md` line 128), it stops and suggests
running it inside the Kali desktop or via `su -M -c`.

It installs, idempotently, backing up replaced files to
`/root/.local/state/kali-launchers-backup/<timestamp>/`:

| Source | Destination in Kali |
|---|---|
| `desktop/bin/kali-terminal-launch` | `/root/.local/bin/kali-terminal-launch` |
| `desktop/bin/android-root-terminal` | `/root/.local/bin/android-root-terminal` |
| `desktop/applications/kali-terminal.desktop` | `/root/.local/share/applications/kali-terminal.desktop` and `/root/Desktop/Kali-Terminal.desktop` |
| `desktop/applications/android-root-terminal.desktop` | `/root/.local/share/applications/android-root-terminal.desktop` and `/root/Desktop/Android-Root-Terminal.desktop` |
| generated XFCE helper | `/root/.local/share/xfce4/helpers/kali-terminal.desktop` |

It also sets `TerminalEmulator=kali-terminal` in `/root/.config/xfce4/helpers.rc`,
and edits `/root/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml` so the
launcher plugin's items start with `kali-terminal.desktop`, then
`android-root-terminal.desktop`, keeping existing items after them. It writes
matching copies into `/root/.config/xfce4/panel/launcher-N/`. If there is no
launcher plugin, it adds one at the start of panel 1. If the panel XML does not
exist yet, it leaves the panel alone and says to start the full desktop once.

The panel XML is edited directly rather than through `xfconf-query`, so it also
works from Termux while the desktop is stopped. A running `xfce4-panel` can write
its in-memory config back on exit, so reload or restart the panel afterwards.

### lean vs full profile

`scripts/nethunter-rustdesk-xstartup.sh` lines 5-10: the profile comes from
`/root/.config/kali-desktop-profile` and defaults to `lean`. `lean`/`minimal`
start only `xfwm4` (lines 130-161): no `xfce4-panel`, no `xfdesktop`, so no dock
and no desktop icons. Only `full` starts `xfce4-panel` and `xfdesktop`
(lines 84-116). The launchers are installed either way, but they are only visible
in `full`.

### Manual pinning

1. Switch to the full profile and restart the desktop:
   `echo full > /root/.config/kali-desktop-profile`, then restart with the
   existing `scripts/nethunter-rustdesk-start.sh` flow.
2. Right-click the panel, choose **Panel > Add New Items... > Launcher**, and add it.
3. Right-click the new launcher, choose **Properties**, click **+**, and add
   **Kali Terminal** and **Android Root Terminal (not Kali)**.
4. Select **Kali Terminal** and use the up arrow until it is first.
5. Preferred terminal: **Settings > Preferred Applications > Utilities >
   Terminal Emulator > Kali Terminal**.

## Known gaps

- On-device behavior of every file here is NOT_PROVEN.
- `scripts/nethunter-rustdesk-start.sh` lines 6-8 use
  `$HOME/kit4initA145g-rustdesk`, while `nh-disu` uses `$HOME/kit4initA145g`.
  `kali-shell` handles both, but the underlying mismatch is unchanged.
- The PTY repair (`/dev/ptmx`, devpts) recorded on 2026-12-26 is not
  startup-persistent (`README.md` line 736). If PTYs are missing, terminal
  windows in the desktop may fail to open.
- The custom XFCE helper entry for "Kali Terminal" follows the documented
  `X-XFCE-Helper` format but has not been checked on the phone.
