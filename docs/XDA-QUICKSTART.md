# DirtyInit + kit4initA145g — Human-readable self-service quickstart

**Purpose:** help a device owner understand the prerequisites, install locations, manual initialization sequence, and optional Kali/NetHunter integration without relying on someone else's patched firmware.

> **Read this first.** This is a development guide, not a universal rooting recipe. The tested reference is the Samsung Galaxy A14 5G **SM-A146U**, Android 15, firmware **A146USQUKEZJ3**, kernel **6.6.127-android15-8-abA146USQUKEZJ3-4k**. Other models/builds must be independently checked. A matching product name or kernel version is not proof of compatibility.

## 1. What you need

| Component | Required? | Official/source documentation |
|---|---:|---|
| Termux | Yes | [Termux installation](https://github.com/termux/termux-app#installation) |
| Shizuku | For the documented SamsungRootKit workflow | [Shizuku setup guide](https://shizuku.rikka.app/guide/setup/) |
| SamsungRootKit | Yes for the tested bootstrap order | [Upstream SamsungRootKit](https://github.com/shangu2003/SamsungRootKit) · [project fork](https://github.com/onnxscibroccoli/SamsungRootKit) |
| DirtyInit | Yes | [Upstream DirtyInit](https://github.com/combeng6th/DirtyInit) · [project fork](https://github.com/onnxscibroccoli/DirtyInit) |
| kit4initA145g | Yes | [Repository](https://github.com/onnxscibroccoli/kit4initA145g) |
| Kali NetHunter Rootless | Optional; only needed for Kali commands | [Official Kali Rootless install guide](https://www.kali.org/docs/nethunter/nethunter-rootless/) |
| NetHunter KeX client / Hacker's Keyboard | Optional; GUI/keyboard convenience | [NetHunter Store](https://store.nethunter.com/) |

**NetHunter terminology:** this project uses Kali's Rootless userspace with a project-specific PRoot + DISU bridge. It does not install a NetHunter custom kernel, and it does not turn PRoot's emulated UID 0 into unrestricted Android root.

## 2. Install Termux and prepare its home directory

Install Termux from the official Termux project or its F-Droid distribution. Avoid mixing Termux APKs and add-ons from different signing sources.

Open Termux and run:

```bash
pkg update && pkg upgrade
pkg install -y git coreutils findutils curl wget proot
termux-setup-storage
```

Important paths:

| Purpose | Path |
|---|---|
| Termux home (`$HOME`) | `/data/data/com.termux/files/home` |
| Termux prefix (`$PREFIX`) | `/data/data/com.termux/files/usr` |
| Termux packages/binaries | `$PREFIX/bin` |
| Project checkout | `$HOME/kit4initA145g` |
| DirtyInit CLI | `$HOME/dirtyinit` |
| Main manual entrypoint | `$HOME/init` |
| Optional KSU environment | `$HOME/.ksu-env.sh` |
| DISU Kali launcher | `$HOME/bin/nh-disu` |

Clone the project:

```bash
cd "$HOME"
git clone https://github.com/onnxscibroccoli/kit4initA145g.git
cd "$HOME/kit4initA145g"
```

If the repository is already present, use `git -C "$HOME/kit4initA145g" pull --ff-only` only after checking that you do not have local edits you need to preserve.

## 3. Prepare Shizuku, SamsungRootKit, and DirtyInit

1. Install and start Shizuku using its [official setup guide](https://shizuku.rikka.app/guide/setup/). Complete the device-specific pairing/authorization steps shown by Shizuku.
2. Install and open SamsungRootKit from its upstream project. Follow its own current instructions and complete its initialization first.
3. Open DirtyInit and follow the upstream instructions for the device. When the app offers **Extract CLI**, extract the CLI.
4. Place the extracted executable in Termux home as `$HOME/dirtyinit`. If it was extracted to shared Downloads, inspect the actual filename/location first, then copy it. Do not assume the export filename.
5. In Termux, set its executable bit:

```bash
chmod 700 "$HOME/dirtyinit"
```

Run the CLI from Termux, not from an unrelated shell:

```bash
"$HOME/dirtyinit"
```

The documented reference identity is UID 0 with SELinux context `u:r:init:s0`. If the DirtyInit app or CLI reports an error, stop and use its upstream troubleshooting thread. Do not continue to KernelSU or services on the assumption that root succeeded.

**The DirtyInit relay is temporary.** It is runtime state, not a persistent root installation. A reboot clears it and the associated runtime mounts/services.

## 4. Initialize the kit4initA145g baseline

After SamsungRootKit has been initialized and the DirtyInit relay is live, run this single manual command in Termux:

```bash
"$HOME/init"
```

The current baseline-alpha workflow is intentionally manual. There is no supported Termux:Boot hook that automatically reattaches DirtyInit or KernelSU.

The integrated entrypoint checks/initializes KernelSU, then reconciles the existing OverlayFS, approved hosts file, Broccoli DNS, DISU broker, and Kali launcher. Healthy services are checked instead of needlessly restarted.

For the tested SM-A146U profile:

- KernelSU LKM and service state are device/kernel-specific.
- Sui and NeoZygisk remain disabled in the rollback baseline.
- The approved hosts file is SHA-256 pinned.
- SELinux Enforcing fails closed. The script does not silently switch SELinux to Permissive.
- If you intentionally accept the security tradeoff on the tested configuration, the documented explicit opt-in is:

```bash
BROCCOLI_SETENFORCE_PERMISSIVE=1 "$HOME/init"
```

Do not use that setting as a generic fix for another device. Read the [baseline-alpha runbook](BASELINE-ALPHA-MANUAL-INIT.md) before adapting the profile.

KSU-only diagnostic mode (does not start/reconcile the integrated services) is:

```bash
BROCCOLI_INIT_PROFILE=ksu-only "$HOME/init"
```

## 5. Optional: install Kali NetHunter Rootless

Skip this section if you do not need a Kali environment. NetHunter is not a prerequisite for DirtyInit or KernelSU.

Follow Kali's [official NetHunter Rootless guide](https://www.kali.org/docs/nethunter/nethunter-rootless/). The documented installer flow is:

1. Install the NetHunter Store app from [store.nethunter.com](https://store.nethunter.com/).
2. From the store, install Termux (if not already installed), NetHunter KeX client, and Hacker's Keyboard if wanted.
3. In Termux:

```bash
termux-setup-storage
pkg install wget
wget -O install-nethunter-termux https://offs.ec/2MceZWr
chmod +x install-nethunter-termux
./install-nethunter-termux
```

The official Rootless installer normally creates the Kali ARM64 rootfs at:

```text
$HOME/kali-arm64
```

Check the actual result before proceeding:

```bash
test -x "$HOME/kali-arm64/bin/bash" && echo ROOTFS_OK
```

### Project-specific DISU/PRoot paths

The current `nh-disu` wrapper defaults to the following layout:

| Item | Expected path |
|---|---|
| Kali rootfs | `/data/local/tmp/kali/rootfs` |
| PRoot executable | `/data/local/tmp/kali/bin/proot` |
| PRoot private library | `$HOME/.local/lib/kali-proot/libtalloc.so.2` |
| PRoot temporary files / resolver config | `$HOME/.cache/kali-proot` |
| DISU socket | `/data/local/tmp/disu/su.sock` |
| DISU command shim | `/data/local/tmp/disu/bin/su` |
| DISU control client | `/data/local/tmp/disu/bin/disu-ctl` |
| User launcher | `$HOME/bin/nh-disu` |
| Project PRoot orchestrator | `$HOME/kit4initA145g/scripts/kit-nethunter` |

If the official installer created `$HOME/kali-arm64`, stage a copy at the wrapper's default rootfs path (allow sufficient free space):

```bash
mkdir -p /data/local/tmp/kali/rootfs
cp -a "$HOME/kali-arm64/." /data/local/tmp/kali/rootfs/
test -x /data/local/tmp/kali/rootfs/bin/bash
```

Alternatively, keep the rootfs in Termux home and set `KIT_NH_ROOTFS="$HOME/kali-arm64"` when invoking the wrapper. Do not move or delete the only rootfs copy until the staged path has passed validation.

The project pins the PRoot executable and `libtalloc.so.2` by SHA-256 in `scripts/kit-nethunter`. The expected hashes in the current script are:

- PRoot: `f25ac0a0258e18671c699154cdc88001fbd1cbe09df75c960a1ee8dad29d88ae`
- libtalloc: `368262b345120a4e09ae961f4bda92e0cdfc18004145317f923abe403df6facf`

Install the Termux PRoot package, locate the library supplied by your package set, and stage both files:

```bash
pkg install proot
mkdir -p /data/local/tmp/kali/bin "$HOME/.local/lib/kali-proot"
cp "$PREFIX/bin/proot" /data/local/tmp/kali/bin/proot
LIB_SRC="$(find "$PREFIX" -type f -name 'libtalloc.so.2' -print -quit)"
test -n "$LIB_SRC" || { echo "libtalloc.so.2 not found under $PREFIX" >&2; exit 1; }
cp "$LIB_SRC" "$HOME/.local/lib/kali-proot/libtalloc.so.2"
chmod 755 /data/local/tmp/kali/bin/proot
chmod 644 "$HOME/.local/lib/kali-proot/libtalloc.so.2"
sha256sum /data/local/tmp/kali/bin/proot "$HOME/.local/lib/kali-proot/libtalloc.so.2"
```

Compare the two printed hashes to the exact values above. The current guide does not publish replacement binary blobs. If your package's binaries do not match, **stop**; do not override the expected hash or disable verification. Open an issue with the Termux package version and checksum so the project can document a reviewed artifact source. Do not copy an arbitrary PRoot or shared library into the pinned location just to make the launcher pass.

After the rootfs and pinned PRoot dependencies are present, run the main `~/init` workflow. It synchronizes the supported `~/bin/nh-disu` launcher. Then:

```bash
"$HOME/bin/nh-disu"
```

Inside Kali:

- `id` reports PRoot's emulated guest UID 0.
- `su -c 'id'` explicitly asks DISU for an authorized host-root operation.
- Ordinary PRoot commands remain under the Termux app's Android UID.
- A successful Kali prompt does not prove unrestricted Android root.

For one-shot verification:

```bash
"$HOME/bin/nh-disu" /bin/bash --noprofile --norc -c 'id; command -v su; su -c "id"'
```

This requires a healthy DISU broker and an existing authorized grant. DISU is default-deny; do not enable `allow_all_cli` to make a test pass.

## 6. Reboot and recovery expectations

After reboot, assume the following runtime state is gone:

- DirtyInit relay.
- KernelSU LKM/root session.
- OverlayFS mounts and loop attachment.
- `/system/etc/hosts` bind mount.
- DNS daemons and firewall redirects.
- DISU broker process/socket.

Persistent files may remain on storage, but they do not re-establish privileged runtime state by themselves.

For the current baseline, repeat the manual SamsungRootKit → DirtyInit prerequisites, then run `~/init`. Do not claim automatic restoration or persistent root. Read the [KernelSU post-DirtyInit runbook](KERNELSU-POST-DIRTYINIT.md) and [rollback/hosts/DNS/Kali runbook](KERNELSU-ROLLBACK-HOSTS-DNS-KALI.md) for detailed state and limitations.

## 7. Compatibility reports and contributions

Before reporting success, include:

- Exact model and CSC.
- Build number, baseband, Android version and security patch.
- `uname -r`, architecture and KMI.
- DirtyInit/SamsungRootKit versions.
- KernelSU manager/ksud/module version and SHA-256.
- Which stage passed: DirtyInit identity, LKM load, KSU root shell, services, DISU, Kali.
- Relevant sanitized logs and exact exit codes.

Use the repository's [contribution guide](../CONTRIBUTING.md). Do not upload private keys, tokens, personal data, full firmware packages, proprietary firmware images, or someone else's patched binaries.

## Further reading

- [Baseline-alpha manual init](BASELINE-ALPHA-MANUAL-INIT.md)
- [KernelSU post-DirtyInit procedure](KERNELSU-POST-DIRTYINIT.md)
- [Rollback, hosts, DNS and Kali runbook](KERNELSU-ROLLBACK-HOSTS-DNS-KALI.md)
- [DISU + NetHunter integration specification](BLOCKER-RESOLUTION-IMPLEMENTATION.md)
- [Machine-readable agent setup contract](AGENT-SETUP.md)
- [Contribution guidelines](../CONTRIBUTING.md)
