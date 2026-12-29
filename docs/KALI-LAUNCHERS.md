# Kali launchers: Termux Kali shell, Kali Terminal, Android Root Terminal

Branch base: `feat/nethunter-rustdesk-local`. Nothing here has been run on the phone yet.

## 1. How Termux enters the Kali shell

`scripts/nh-disu` is the supported entrypoint (installed on the phone as `~/bin/nh-disu`):

| Line | What it does |
|---|---|
| `scripts/nh-disu:4` | Uses `$HOME/kit4initA145g/scripts/kit-nethunter` |
| `scripts/nh-disu:5` | Rootfs `${KIT_NH_ROOTFS:-/data/local/tmp/kali/rootfs}` |
| `scripts/nh-disu:6` | Fail-closed: missing kit-nethunter exits 69 |
| `scripts/nh-disu:7` | Fail-closed: `$ROOTFS/bin/bash` not executable exits 69 |
| `scripts/nh-disu:9-11` | With no arguments, runs `/bin/bash --login` |
| `scripts/nh-disu:12` | `exec bash "$KIT" start --mode proot -- "$@"` |

So the exact invocation is:

```
nh-disu                      # = kit-nethunter start --mode proot -- /bin/bash --login
nh-disu COMMAND [ARG...]     # runs COMMAND inside the Kali PRoot guest
```

`nh-disu` always selects PRoot mode. It never selects root mode.

### disu-proot vs disu-root

`scripts/kit-nethunter:163` accepts `proot`/`disu-proot` and `root`/`disu-root`.

- **proot / disu-proot** (`scripts/kit-nethunter:168-193`): runs the pinned PRoot with `-0` (guest UID 0 is emulated), binds `/:/android`, and puts `/android/data/local/tmp/disu/bin` first on the guest PATH (`scripts/kit-nethunter:25-26,171-176`). Host-root operations use direct KernelSU root when the caller is UID 0 in `u:r:ksu:s0`; otherwise they use the DISU `su` shim (`scripts/kit-nethunter:83-89`).
- **root / disu-root** (`scripts/kit-nethunter:200-214`): checks the DISU broker, runs the root chroot preflight, then `exec`s `disu su -u 0 -g 0` to run `scripts/kit-nethunter-root-helper`, which mounts proc/sys/dev/devpts and chroots into Kali as real UID/GID 0. `scripts/kit-nethunter:104` documents that Samsung DEFEX SafePlace can SIGKILL the chroot child from toolbox context and tells the caller to use `--mode proot`. The desktop therefore runs in PRoot.

### Fail-closed gates in kit-nethunter

- Unsafe, relative, or symlinked rootfs, missing rootfs, missing `/etc`, or no shell: exit 64/77/69 (`scripts/kit-nethunter:45-57`).
- Missing root helper: exit 69 (`scripts/kit-nethunter` `cmd_start`).
- PRoot mode: PRoot binary or pinned libtalloc missing (69), SHA-256 mismatch of either (77) (`scripts/kit-nethunter:74-81`).
- DISU broker, when needed: `su` shim not executable, socket missing, `disu-ctl` unavailable, health helper missing, or health/default-deny check failed: exit 69 (`scripts/kit-nethunter:64-72`).
- Root mode: DISU did not deliver UID/GID 0, capability mask unreadable, missing CAP_SYS_CHROOT, DEFEX SafePlace kill, or failed chroot probe: exit 77 (`scripts/kit-nethunter:96-107`).

## 2. Termux wrapper: `scripts/kali-shell`

Install in Termux:

```
install -m 700 scripts/kali-shell ~/kali-shell
~/kali-shell --check     # preflight only
~/kali-shell             # interactive Kali login shell
~/kali-shell COMMAND     # run COMMAND in Kali
```

It prints `[n/4]` step labels with elapsed seconds: terminal check, locate `nh-disu`, the same kit/rootfs gates as `nh-disu`, and `kit-nethunter check --mode proot`. Each step has a watchdog (`KALI_SHELL_TIMEOUT`, default 20 s) and prints `TIMEOUT` if it hangs. It then runs `nh-disu`, so all existing gates still apply.

Terminal handling: detects whether stdin/stdout are TTYs and refuses an interactive start without a TTY (exit 2); replaces empty/`dumb`/`unknown` `TERM` with `xterm-256color`; saves `stty -g` and restores it on exit. It does not `exec`, so it can restore the terminal and report the Kali exit code.

## 3. Desktop launcher 1: Kali Terminal (dock default)

The XFCE desktop runs inside the PRoot guest started by `kit-nethunter start --mode proot` (`scripts/krdnh` starts Xvnc through that path). A terminal opened there is already in Kali, so the launcher runs the same shell `nh-disu` starts, `/bin/bash --login`, through `/root/.local/bin/kali-terminal`. It refuses to run in Termux or outside Kali instead of opening another shell.

Terminal emulator: `xfce4-terminal`. It is the only full terminal documented rendering on this desktop (README "xfce4-terminal smoke window"); `xterm` is only the xstartup fallback (`scripts/nethunter-rustdesk-xstartup.sh:121-123,166-169`). The installer uses `xterm -e` only if `xfce4-terminal` is absent.

Files: `desktop/kali-terminal.desktop`, `desktop/kali-terminal`.

## 4. Desktop launcher 2: Android Root Terminal

Path used: the DISU `su` shim `/data/local/tmp/disu/bin/su` and socket `/data/local/tmp/disu/su.sock` (`docs/XDA-QUICKSTART.md:150-151`). Inside the guest they are `/android/data/local/tmp/disu/bin/su` and `/android/...` because PRoot binds `/:/android` (`scripts/kit-nethunter:173`). `disu-ctl` is a policy/status client, not a shell launcher; the launcher calls `disu-ctl status` only as a health check when it is present.

`desktop/android-root-terminal` checks the shim and socket, requires a TTY, sets `DISU_FORCE_PTY=1` (DISU allocates a PTY only with that variable and TTY stdin/stdout, `disu/disu_shim.c:157-159`), and runs `su -u 0 -g 0`, whose default shell is `/system/bin/sh` (`disu/disu_shim.c:115`), i.e. an Android root shell. If anything is missing or DISU denies, it prints the reason, says it is not opening a root shell, and exits. It never falls back to a non-root shell.

It is labeled "Android Root Terminal" with the `security-high` icon, distinct from "Kali Terminal" with `utilities-terminal`.

Note: `kit-nethunter-root-helper` is the chroot path and is not used here, because root-mode chroot is subject to the DEFEX gate above and the desktop is PRoot.

## 5. Install (inside Kali, or from Termux with --rootfs)

```
# from Termux, writing into the rootfs:
sh ~/kit4initA145g/scripts/install-kali-desktop-launchers --rootfs /data/local/tmp/kali/rootfs --dry-run
sh ~/kit4initA145g/scripts/install-kali-desktop-launchers --rootfs /data/local/tmp/kali/rootfs

# or inside the Kali desktop terminal:
sh /android/data/data/com.termux/files/home/kit4initA145g/scripts/install-kali-desktop-launchers
```

The installer is idempotent and backs up every existing file it changes to `/root/.local/state/kali-launchers/backup-<timestamp>/`. It installs:

- `/root/.local/bin/kali-terminal`, `/root/.local/bin/android-root-terminal`
- `/root/.local/share/applications/` and `/root/Desktop/` copies of both `.desktop` files
- `TerminalEmulator=xfce4-terminal` in `/root/.config/xfce4/helpers.rc`
- the panel launcher: Kali Terminal first, Android Root Terminal second, existing items kept after them; the launcher plugin is moved to the first position of its panel. With no panel config it creates a minimal one with a single launcher.

By default it edits `/root/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml`, which the panel reads at its next start. `--live` (inside the desktop only) uses `xfconf-query` instead, and only if the session bus socket is inside this session's `XDG_RUNTIME_DIR`.

Check with `--status`.

### Dock visibility depends on the desktop profile

`scripts/nethunter-rustdesk-xstartup.sh:24-27` defaults to profile `lean`, and only profile `full` starts `xfce4-panel` (`:84,105`). In `lean`/`minimal` there is no panel/dock, so the launchers appear on the desktop and in the applications menu only. The installer does not change the profile; it prints a note instead.

## 6. Tests

```
bash tests/kali-launchers-static.sh
```

## 7. Needs on-device testing

- Whether `/android/data/local/tmp/disu/bin/su` is executable from inside the PRoot desktop and DISU authorizes the PRoot caller.
- Whether `DISU_FORCE_PTY=1` gives a working interactive root shell in xfce4-terminal.
- Which desktop profile the phone currently uses, and the phone's actual panel layout.
- Whether `python3` exists in the Kali rootfs (panel step is skipped with a message if not).
