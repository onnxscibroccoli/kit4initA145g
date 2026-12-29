# Manual post-reboot NetHunter + RustDesk initialization

## Operator contract

The Android root stack and the RustDesk/Kali desktop remain **manual**. Do not install this entrypoint in Termux:Boot, Android boot receivers, or an automatic service launcher.

After the operator has completed SamsungRootKit and manually launched DirtyInit, open Termux and run:

```bash
install -m 700 "$HOME/kit4initA145g-rustdesk/scripts/initrdknh" "$HOME/initrdknh"
"$HOME/initrdknh" check
"$HOME/initrdknh"
```

### Recovery profile for an already-initialized post-reboot stack

If SamsungRootKit and DirtyInit have already completed and the remaining task is to reattach/verify KSU and start Kali/RustDesk, use the explicit recovery profile:

```bash
BROCCOLI_INIT_PROFILE=ksu-only "$HOME/initrdknh" start
```

This is the path used for the current recovery. It still requires a manual invocation after authentication. It avoids reapplying optional hosts, DNS, OverlayFS, and DISU changes. Use the default `~/initrdknh start` when the full canonical `~/init` profile is required.

The command performs two ordered operations:

1. Runs the existing idempotent `~/init` entrypoint, retaining its existing KSU/DirtyInit, OverlayFS, hosts/DNS, DISU and Kali prerequisites and all existing fail-closed checks.
2. Runs the existing `~/rust-init start` supervisor. That helper records the current Android boot ID in `authorized_boot_id` and starts the RustDesk desktop runit service only after this explicit manual invocation.

The runit service may supervise/recover the desktop for the remainder of the authorized boot. After a reboot the boot ID changes, so an old authorization marker does not start RustDesk. The operator must invoke `~/initrdknh` again after authentication.

## Desktop readiness and GUI policy

The host supervisor no longer treats an open X11 socket as sufficient. Before launching the RustDesk host or GUI, it waits for the selected desktop profile to be ready:

- `full`: `xfce4-session`, `xfwm4`, `xfsettingsd`, `xfce4-panel`, and `xfdesktop` processes, plus mapped panel/desktop windows.
- `lean` or `minimal`: the window manager (`xfwm4` or `twm`).

A healthy full desktop reports `RUSTDESK_DESKTOP=READY profile=full`; the RustDesk GUI reports `RUSTDESK_GUI=RUNNING`.

The supervisor is headless by default. To request the GUI, set the rootfs policy file to `1`:

```bash
ROOTFS="${KIT_NH_ROOTFS:-/data/local/tmp/kali/rootfs}"
mkdir -p "$ROOTFS/root/.config"
printf '1\\n' > "$ROOTFS/root/.config/rustdesk-spawn-gui"
chmod 600 "$ROOTFS/root/.config/rustdesk-spawn-gui"
```

`RUSTDESK_LOW_MEM=1` overrides this policy and forces headless mode. The GUI policy only affects what happens after an explicit manual start; it does not install a boot hook or start RustDesk before authentication. The current handset uses the `full` profile and GUI policy `1`.

## Commands

- `~/initrdknh check`: verify script prerequisites; starts nothing.
- `~/initrdknh status`: inspect the RustDesk desktop supervisor; starts nothing.
- `~/initrdknh stop`: stop RustDesk desktop/server only; leaves KSU, OverlayFS, hosts/DNS and DISU untouched.
- `~/initrdknh` or `~/initrdknh start`: run core init, then authorize/start RustDesk for the current boot.

The wrapper never changes SELinux mode. If the existing `~/init` policy requires an explicit SELinux mode opt-in, the operator must make that decision separately; this wrapper does not silently set Permissive.

## Runtime boundaries

- Kali desktop: PRoot + TigerVNC/XFCE.
- RustDesk host: existing KernelSU-authorized chroot supervisor.
- Direct chroot desktop: unsupported on this Samsung firmware due DEFEX SafePlace; do not bypass it.
- RustDesk Android client: keep Use WebSocket OFF for the verified local direct-TCP path.
- No credentials, private keys, server identity, peer IDs or password data are stored by this wrapper.

## Acceptance gates

A successful shell exit is not sufficient. After manual start, verify:

```bash
"$HOME/rust-init" status
"$HOME/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-start.sh" status
```

Then confirm the Android RustDesk client receives a live XFCE frame and input works. Reboot acceptance requires verifying that the service stays inactive until `~/initrdknh` is manually run again.
