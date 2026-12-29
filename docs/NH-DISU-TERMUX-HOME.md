# Termux `~/nh-disu` launcher

## Status

The supported Kali launcher is `scripts/nh-disu`. The services initializer now installs identical executable copies at both `$HOME/nh-disu` and `$HOME/bin/nh-disu`. This makes the exact direct-home command `~/nh-disu` work without relying on Termux PATH configuration.

## Install / repair

After SamsungRootKit and DirtyInit prerequisites are active, run the normal manual baseline initializer:

```sh
~/init
```

The guarded KSU services initializer verifies KSU, SELinux and the disabled-module policy before launching the integrated services path. As part of that run it installs both launcher paths. If an existing launcher differs, it is preserved as a timestamped `.pre-ksu-hosts-dns-kali-*` backup before replacement.

## Verify

```sh
ls -l ~/nh-disu ~/bin/nh-disu
cmp -s ~/nh-disu ~/bin/nh-disu && echo LAUNCHERS_IDENTICAL
sha256sum ~/nh-disu ~/bin/nh-disu
~/nh-disu status
```

To enter Kali:

```sh
~/nh-disu
```

To run a single guest command:

```sh
~/nh-disu /bin/bash -lc 'id; command -v su; su -c id'
```

Guest UID 0 is PRoot-emulated. Host-root operations still require the DISU-authorized `su -c` shim; this launcher does not grant the PRoot process host UID 0 or unrestricted kernel capabilities.

## Failure handling

If `~/nh-disu` reports a missing repository launcher or Kali rootfs shell, verify the repository checkout and `/data/local/tmp/kali/rootfs/bin/bash`. If preflight reports a missing DISU socket or unhealthy broker, complete the approved `~/init`/DISU setup first. Do not bypass the broker or change grants to make the launcher start.
