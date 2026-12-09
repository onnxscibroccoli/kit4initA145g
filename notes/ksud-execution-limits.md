# ksud Execution Limits in DirtyInit (u:r:init:s0)

**Date**: 2026-12-09  
**Device**: SM-A146U (A146USQUKEZJ3)  
**DirtyInit**: CVE-2026-43284, init relay

## Summary

Direct execution of arbitrary binaries (including pre-built `ksud-aarch64-linux-android` from diabl0w samsung-v2.2) from the DirtyInit init relay fails due to SELinux policy constraints documented by Combeng_6.

## Key Quote from Upstream README

> DirtyInit does *NOT* get a true shell as init, and init cannot execute **ANY BINARIES ITSELF**. It has ZERO `execute_no_trans` selinux file permissions. You cannot place your own custom busybox somewhere and have init execute it in its namespace.
>
> So what happens if you do try to execute something as init? Init immediately does a type_transition to whatever the selinux domain is of what you're trying to execute. It loses all the power that comes from its namespace, *and it can never transition back to init*.
>
> `dexec` is experimental: "clunky, ugly, and 60% of the time it works... every time. Use at your own risk."

Source: https://github.com/combeng6th/DirtyInit

## Observed Behavior

- `init_su` succeeds and grants all 41 capabilities.
- `dexec` / `vendor_init` on `ksud`:
  - `setexeccon` fails with "Invalid argument" for many domains.
  - Other domains (including `u:r:init:s0`, `u:r:su:s0`, `u:r:untrusted_app:s0`, `vendor_init`) cause immediate segmentation fault of the DirtyInit shell.
- File bind of a non-existent target (`/system/bin/ksud`) fails because the destination must already exist.
- Directory binds (e.g. `/system/etc`) and OverlayFS on `/vendor`, `/system_ext`, `/product` continue to work.

## Current Workarounds That Stay Safe

1. Use only the built-in relay commands (file ops, mounts, overlays, `chcon`, etc.).
2. Stage files in `/data/local/tmp` or overlay upper directories without executing them from the relay.
3. For KernelSU late-load, prefer tools designed for the handoff (DFRoot / DirtyFrag + diabl0w KernelSU manager) rather than executing `ksud` inside the init relay.

## Possible Future Paths

- Improved domain-transition handling in DirtyInit (upstream).
- Pure syscall / page-cache injection without `execve`.
- Successful labeling + module load path that avoids userspace `ksud` exec from init.

**Status**: Execution of foreign binaries from the init relay is currently unreliable by design. Overlay and bind-mount techniques remain viable for system modifications that do not require executing new binaries.
