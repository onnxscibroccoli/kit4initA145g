# DISU single-pass runtime differential — 2026-12-18

## Scope and preservation

- Repository: `onnxscibroccoli/kit4initA145g`
- Branch: `feat/dirtyinit-sud-shim`
- Starting HEAD: `f9938fe5c473d8013fcc878919daddc80670270f`
- Device: Samsung Galaxy A14 5G SM-A146U, Android 15 / SDK 35.
- RDC device: `localhost`, ID `566d623e-df45-4b16-b2be-4cbd08567a49`.
- No protected asset was modified: `~/dirtyinit`, `~/dirtyinit-stable-v2`, `~/dexec-safe.sh`, `~/init`, DNS/TLS, hosts, OverlayFS, and backing partitions were not changed.
- The existing DISU staged binaries were rebuilt and copied to the already-authorized `/data/local/tmp/disu/bin`; temporary probe binaries and JAR were removed after testing. No PATH hook or startup change was made.

## Correct DEXEC entrypoint

The original `~/dirtyinit` binary is not the DEXEC runtime currently used by `~/init`. Invoking its DEXEC command caused the relay client itself to segfault after the transition banner:

```
$HOME/dirtyinit dexec -d toolbox /system/bin/id
[*] dexec: /system/bin/id -> u:r:toolbox:s0
CLIENT_RC=139
```

A separate non-DEXEC `dirtyinit id` check returned UID 0 / `u:r:init:s0`, so the relay remained available. Use the already-installed `~/dirtyinit-stable-v2` for DEXEC tests; it was not modified.

Stable-v2 baseline proof:

```
$HOME/dirtyinit-stable-v2 dexec -d toolbox /system/bin/id
[*] dexec: /system/bin/id -> u:r:toolbox:s0
[19961] /system/bin/id [toolbox]
[19961] exited 0
CLIENT_RC=0
```

Exit-status proof:

```
$HOME/dirtyinit-stable-v2 dexec -d toolbox /system/bin/sh -c 'exit 23'
[*] dexec: /system/bin/sh -> u:r:toolbox:s0
[19981] /system/bin/sh [toolbox]
[19981] exited 23
CLIENT_RC=23
```

The DEXEC command path is therefore functional through stable-v2 for system entrypoints. The earlier exit-139 observations are attributable to using the stale `~/dirtyinit` executable, not evidence that stable-v2 itself crashes.

## Controlled custom-ELF differential matrix

Termux clang reports:

```
clang version 21.1.8
Target: aarch64-unknown-linux-android24
```

Built and staged the broker with:

```
clang -O2 -Wall -Wextra -Werror -std=c11 -fPIE -pie
```

The staged broker is AArch64 ELF64 ET_DYN with interpreter `/system/bin/linker64`. Its staged SELinux label is `u:object_r:shell_data_file:s0`.

Tested three distinct executable layouts via stable-v2 DEXEC in `u:r:toolbox:s0`:

| Probe | ELF layout | Observed child status |
|---|---|---:|
| Termux clang default | dynamically linked AArch64 ELF | 137 / SIGKILL |
| Termux clang explicit `-fPIE -pie` | dynamically linked AArch64 ELF, same program-header output as default | 137 / SIGKILL |
| AArch64 `-nostdlib -static` syscall-only `_start` | ELF64 ET_EXEC, no PT_INTERP / no dynamic section | 137 / SIGKILL |

The dynamic probe was a minimal C program that writes `PROBE_OK`, sleeps one second, then exits 0. The static probe performs only the AArch64 `exit(0)` syscall. The system binary `/system/bin/toybox true` returned 0 in the same shell.

Direct broker launch:

```
$HOME/dirtyinit-stable-v2 dexec -d toolbox /data/local/tmp/disu/bin/dirtyinit-sud --daemon
[*] dexec: /data/local/tmp/disu/bin/dirtyinit-sud -> u:r:toolbox:s0
[23105] /data/local/tmp/disu/bin/dirtyinit-sud [toolbox]
[23105] killed by signal 9
BROKER_DEXEC_RC=137
```

### Root-cause conclusion

This is not explained by PIE, the Android dynamic linker, or Bionic startup alone: the static no-interpreter ELF is also killed. It is an execution-boundary failure affecting custom ELF files launched from the staged data-file location under the toolbox DEXEC context, while system-labelled executables work.

The exact kernel enforcement source is **not yet proven**. The current logcat query returned no matching AVC or process-kill record. A direct `dmesg` attempt is itself blocked by the caller's seccomp filter (logcat records `Fatal signal 31 (SIGSYS), code 1 (SYS_SECCOMP), syscall 116` for the `dmesg` process); that SIGSYS is not evidence about the broker. Do not claim a confirmed SELinux AVC, Bionic defect, or DEXEC reaper defect from this data.

## Final live state

A root-toolbox readback after the failed launch and cleanup reported:

```
MISSING /data/local/tmp/disu/dirtyinit-sud.pid
MISSING /data/local/tmp/disu/su.sock
MISSING /data/local/tmp/disu/policy.json
MISSING /data/local/tmp/disu/audit.log
```

No `dirtyinit-sud` process remained. The parent directory remains root-owned mode 0711; `bin` remains root-owned mode 0755. Staged files are:

- `dirtyinit-sud` — 41096 bytes, root:root, mode 0755, `shell_data_file`.
- `disu-ctl` — 11120 bytes, root:root, mode 0755, `shell_data_file`.
- `su` — 13272 bytes, root:root, mode 0755, `shell_data_file`.

The temporary `probe-default`, `probe-pie`, `probe-static`, and `probe.jar` files were removed from the staging directory. The broker socket, PID, policy, and audit file are absent.

## Shim-only checks

- `disu_shim --help`: exit 0; usage printed.
- `disu_shim -V`: exit 0; prints `DISU su 0.2.0`.
- `disu_shim -M -c id`: parser proceeds to broker connection and returns 125 with `ENOENT (2)` because no socket exists. This does **not** verify the broker's required `EOPNOTSUPP (95)` response for namespace flags.

## Phase / Gate status

| Gate | Result | Evidence |
|---|---|---|
| DEXEC system-binary launch | PASS | `/system/bin/id` exit 0 under stable-v2 |
| DEXEC exit-status propagation | PASS | `exit 23` returned 23 |
| Custom ELF execution | FAIL | Dynamic, explicit PIE, and static probes all 137 |
| Broker daemon / socket | FAIL | Broker killed 9; socket and PID absent |
| Protocol 0x01–0x08 live stream | NOT VERIFIED | No broker process |
| Control RPC 0x09–0x0A / policy | NOT VERIFIED | No socket, policy or audit file |
| Module RPC 0x0B–0x0C | NOT IMPLEMENTED | Existing code reserves opcodes only |
| Shim parsing | PARTIAL | Help/version pass; broker-backed flags cannot be tested |
| Manager live RPC / module lifecycle | NOT VERIFIED / NOT IMPLEMENTED | Client-side UI only; no privileged backend |
| Phase 1–6 / Gate 2 overall | NOT PASSED | Runtime broker launch prerequisite remains unmet |

## Next viable architectural investigation

The custom-ELF tests eliminate linker-flag changes as a responsible fix. The next alternative to test is a system-entrypoint runtime (for example `/system/bin/app_process`) loading DEX code from a staged JAR/APK, with Android's `LocalSocket`/native `Os` APIs used to bind the filesystem socket and enforce peer credentials. This is only a design candidate: the brief app_process smoke test did not produce proof that the Java main class ran, so it is not claimed as a working broker. A proper implementation must prove class loading, UID/context, socket bind, `SO_PEERCRED`, persistent lifecycle, and end-to-end frames before any phase is marked passed.

No blind retry loop, SELinux policy weakening, PATH integration, or production authorization was performed.
