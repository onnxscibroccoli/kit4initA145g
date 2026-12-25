[Reading 95 lines from start (total: 95 lines, 0 remaining)]

# DISU single-pass gate report — 2026-12-17

## Executive result

The autonomous sequence stopped at Phase 2 Gate 2, as required by the hard-gate rule. The existing DEXEC v2 path passes simple command launch and exit-status checks but fails the required bidirectional I/O checks. No Phase 3–6 execution hooks or production policy controls were installed or represented as complete.

## Baseline and preservation

- Repository: `onnxscibroccoli/kit4initA145g`
- Branch: `feat/dirtyinit-sud-shim`
- Starting HEAD: `453e87c3bd1ec5e0eff29e59566b711790b20152`
- Device: Samsung SM-A146U, Android SDK 35.
- Device source: `$HOME/DirtyInit-source/native/dirtyinit.c`
- Source SHA-256: `f4ce14d3135b2ba17953d9c3e8c4ec34942ac86bcaf34441af733b60acf0a04b`
- Existing `dirtyinit-stable-v2` SHA-256: `e2e43325bc77d21e06cfc106bfb6af11e2afc0a630b8ad325c5af8cd3f1c1205`
- Device client context: UID 10347, `u:r:untrusted_app_27:s0:c91,c257,c512,c768`.
- `~/dirtyinit`, `dirtyinit-stable-v2`, `dexec-safe.sh`, `~/init`, DNS/TLS settings, hosts, OverlayFS, and backing partitions were not modified.
- No system PATH/namespace hook, production socket, root daemon, or `su` shim was installed.

## Phase 2 Gate 2 results

Commands were run against the existing `dirtyinit-stable-v2 dexec -d toolbox` path. The wrapper test used `BROCCOLI_DEXEC_TRIES=1`, so no post-start retry occurred.

| Check | Observed exit | Result |
|---|---:|---|
| `/system/bin/toybox id` | 0 | PASS — process launched and wait status returned |
| `/system/bin/toybox echo ok` | 0 | PROCESS PASS; I/O ASSERTION FAIL — `ok` absent from captured client output |
| `/system/bin/sh -c 'exit 23'` | 23 | PASS — exact child exit propagated |
| `/system/bin/echo 'argument with spaces'` | 0 | PROCESS PASS; output assertion not satisfied — child output not returned |
| `printf OUT; printf ERR >&2` | 0 | FAIL — neither child stream is forwarded; wrapper's stdout contains only DEXEC metadata |
| `printf 'stdin probe\n' | /system/bin/cat` | 0 | FAIL — child receives no usable stdin and no round-trip data is returned |
| SIGINT forwarding | not run | BLOCKED by missing stream/control transport |
| disconnect cleanup | not run | BLOCKED by missing stream/control transport |
| SELinux exec-context verification | static + successful transition evidence | PASS for tested toolbox transition; exact readback is mandatory in source |

The explicit I/O assertion harness exited **1** and printed:

- `FAIL .echo.out missing 'ok'`
- `FAIL .streams.out missing 'OUT'`
- `FAIL .streams.err missing 'ERR'`
- `FAIL .stdin.out missing 'stdin probe'`
- `PHASE2_IO_GATE_FAIL`

Representative outputs and SHA-256:

- `.id.out`: `f739a53818c0f65a236e50988283b9eb0d7f7677fd7b0d4c3d7060b0da625440`
- `.echo.out`: `2c0a1e58e925dabda215df08b94ad25f4cbae4738c930de148e978d36e25c538`
- `.exit23.out`: `52a27cc705c1bb97ac0b9282eac40519eb3f29756d9a5712d0c6b2ef89846fbd`
- `.spaced.out`: `2fdb1a049fe0260eee3af0a1f80a391c156b481008b13955bb38f0651959bfb2`
- `.streams.out`: `0de8302eb63a87408173b9b6fabeb3b8cea7e7b4416d39832bb2a0cab9a22a57`
- `.streams.err`: empty (SHA-256 `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`)
- `.stdin.out`: `6323990ea1a5a2cc4a71601c84f48f081f3b202c53f0b7fea7abed2335aec1aa`

## Exact root cause

The inspected `cmd_dexec` implementation constructs the remote execve request with:

- `pack_u64(page + 24, 0)` — `envp = NULL`.
- `pack_u32(page + 56, FLAG_X0_DATA | FLAG_X1_DATA)` — only filename and argv are transported in the data page.
- No `SCM_RIGHTS`, `sendmsg`/ancillary-FD path, remote `dup2` mapping, PTY allocation, window-size transport, signal-forward opcode, or bidirectional child stream pump.
- No cwd handoff is part of the DEXEC request; the client-side wrapper only preserves argv boundaries and exit status.

The local DirtyInit source is the client for the init relay. The relay endpoint is the injected init-side process created by the DirtyFrag payload; the tracked `cmd_dexec` client source does not contain a corresponding extensible server-side FD-transfer handler. The existing protocol is a syscall request/response transport, not an interactive process-I/O transport.

The source does preserve the required SELinux hygiene: it clears stale `/proc/self/attr/exec` at entry, requires exact non-empty context readback, aborts on readback mismatch, and clears the exec context during cleanup. The successful `toolbox` launch plus this code path establishes that the tested context transition passed. This does not repair the missing process-I/O transport.

## Why no minimal code patch was applied

Adding only `SCM_RIGHTS` to the client would not work: the init-side relay must receive ancillary descriptors, validate/map them into the forked child, and preserve the relay's existing syscall framing. That receiver is not present as editable source in the current branch. Implementing the complete contract therefore requires a coordinated, versioned init-relay payload/server update and a matching client protocol, not a safe local edit to `cmd_dexec` alone.

Changing the protected stable binaries or replacing the active init relay during this run would violate the preservation and no-regression invariants. A shell/FIFO spool is not an acceptable substitute for stdin/stdout/stderr/PTY semantics. Consequently there is no honest minimal patch that can make Gate 2 exit 0 while preserving the current live relay. Gate 2 remains failed; no later phase is authorized by the sequential gate design.

## Later phases

- Phase 3 shim: not started; it would otherwise expose a non-functional or insecure `su` frontend.
- Phase 4 PATH/namespace integration: not started; no hook installed.
- Phase 5 policy backend: not started; Phase 1 daemon remains echo-only and returns `EOPNOTSUPP` for recognized opcodes. CLI policy requests are not operational.
- Phase 6 Manager: native Android scaffold exists, but it is not a live policy/module manager. No app install or live RPC test was performed.

## CI and APK artifact

GitHub Actions run `50214243112` completed successfully against starting HEAD `453e87c3bd1ec5e0eff29e59566b711790b20152`.

- Workflow: `DISU Android companion`
- Result: success
- Artifact: `disu-manager-debug-apk`
- Artifact ID: `17190656973`
- Artifact digest: `sha256:0a78569d52c67ff8f2e79fa4aa56d90d84a81c5f5353377ddf9632f52e7ed488`
- Artifact download: https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/50214243112

This is a debug APK artifact only. It does not pass the requested live RPC/module Gate 6.

## Required next engineering dependency

Expose and version the init-side relay server/payload source, then implement a coordinated v3 transport contract: bounded env allowlist, cwd, FD passing with multiplex fallback, stdin/stdout/stderr, PTY resize, signal forwarding, exit status, disconnect teardown, and no post-start retries. Only after the complete device Gate 2 passes should the shim, PATH integration, policy engine, and fully interactive manager proceed.

[executed on device: localhost (566d623e-df45-4b16-b2be-4cbd08567a49)]