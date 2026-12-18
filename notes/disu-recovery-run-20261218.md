# DISU recovery-run diagnostics — 2026-12-18

## Result

This run re-opened the device relay and repeated the Gate 2 checks. The init relay is reachable through the abstract Unix socket `@dfi_init`, but its executable payload/server source is not present in the available checkout. The existing DEXEC client still launches commands and returns exit status while discarding child stdio. No safe, testable path exists to turn the current Phase 1 daemon into an init-domain broker from the current Termux UID without introducing a new privileged launch mechanism.

No protected runtime assets were modified: `~/dirtyinit`, `dirtyinit-stable-v2`, `dexec-safe.sh`, `~/init`, DNS/TLS, hosts, OverlayFS, and backing partitions remain untouched.

## Device state and relay discovery

- Device: Samsung SM-A146U, Android 15 / SDK 35.
- RDC device: `566d623e-df45-4b16-b2be-4cbd08567a49`.
- Current Termux process: UID/GID 10347, SELinux context `u:r:untrusted_app_27:s0:c91,c257,c512,c768`.
- `/proc/net/unix` contains `@dfi_init` (kernel state field `00010000`).
- An AF_UNIX connect to abstract address `@dfi_init` succeeded.
- `/data/local/tmp/disu/su.sock` is absent; a connect attempt returned `ENOENT (2)`.
- No `dirtyinit-sud` or DISU daemon process was found.
- A controlled DEXEC probe then demonstrated that `dirtyinit-stable-v2 dexec -d toolbox /system/bin/sh -c ...` can launch a child as `uid=0(root) gid=0(root) context=u:r:toolbox:s0`. This is a viable privileged launch primitive for a daemon prototype; it does not itself provide child stdio or prove daemon persistence/SELinux access to all required resources. The temporary identity marker was removed through DEXEC and verified absent.
- The checkout's `native/` contains `dirtyinit.c`, `dfi_exploit.c`, and a pre-stable source backup. No `relay_payload.S`, payload binary, init-side receiver source, `sendmsg`/ `recvmsg`/ `SCM_RIGHTS` implementation, or v2/v3 stdio server was found in the source inventory.
- The client source defines `FLAG_X0_DATA` through `FLAG_X4_DATA`; the exec request at lines around 5566–5571 packs `execve(path, argv, NULL)` and sets only `FLAG_X0_DATA | FLAG_X1_DATA`.

The live abstract socket confirms an init-side endpoint is present, but not that it supports descriptor passing or an extensible stream protocol. Its receiver is embedded in the injected payload and is not editable in the available source tree.

## Repeated Gate 2 checks

Test directory: `$HOME/disu-gate2-recovery-1797566171`.

| Check | Observed result | Gate |
|---|---|---|
| `dexec ... toybox id` | wrapper exit 0; child stdout not returned | Partial |
| `dexec ... toybox echo ok` | exit 0; captured output contains DEXEC metadata only, not `ok` | Fail |
| `dexec ... sh -c 'exit 23'` | exact exit 23 | Pass |
| spaced argument | exit 0; child output not returned | Partial |
| stdout/stderr separation | exit 0; stdout contains DEXEC metadata only; stderr empty | Fail |
| stdin round-trip | exit 0; no round-trip payload | Fail |
| SIGINT | wrapper remained blocked on `sleep 20` after SIGINT was sent to the wrapper PID; wrapper was then explicitly terminated with SIGTERM | Fail / no forwarding |
| disconnect cleanup | not run; stream/signal transport absent | Blocked |
| SELinux exec-context readback/clear | source contains exact readback comparison and entry/cleanup clear path; this run did not obtain a privileged live readback transcript | Source-only |

Representative hashes from the repeated run:

- `id.out`: `81b8a5d5a97c9a9fafc7532b3d3aa0a88259afa02c6f60b2b3d049772bdd759d`
- `echo.out`: `401f84a66fade44c1847aecdaed8e20be18ab53bb5b08bf77fcea390e30a73c6`
- `exit23.out`: `c6eeb81c8ae67822b1fa96112db9f3a23cba39749a23df597517f2e3f6b72084`
- `spaced.out`: `8f57ca7c42fc45ea0e94cd2dfb1d5fb461e28c5fef45e1721fa49db304f5f312`
- `streams.out`: `1eae05d2e5e72c6a3f1db0f1ca34c1b676304d520d162c15c27e426deae63a41`
- `streams.err`: empty SHA-256 `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`
- `stdin.out`: `684e12d5509df4a1fe504e9ed54ee0f83f2e46d60ad06eb01cfb30042a56e2b3`

### errno interpretation

- The missing DISU socket is a concrete `ENOENT (2)`.
- The missing child streams are not accompanied by a kernel/SELinux syscall failure: DEXEC returns success and an exit status while the client capture contains only its own metadata. No meaningful errno is exposed by this path; assigning `EACCES`, `EPERM`, or an SELinux AVC would be speculative.
- `getenforce` is not installed in the Termux environment (`command not found`, shell status 127); this is not a kernel errno.
- Abstract relay connect succeeds, so there is no connect errno for `@dfi_init`.

## Why Branch B cannot be safely completed here

The requested brokered stdio architecture requires `dirtyinit-sud` itself to execute in a privileged context, create child processes, own their stdin/stdout/stderr pipes or PTY, and multiplex DISU frame types 0x03–0x07. The current Phase 1 daemon is still a Termux-UID framing/credential-validation process and deliberately returns `EOPNOTSUPP`. The DEXEC probe proves that a new child can run as UID 0 in `u:r:toolbox:s0`, so a broker can plausibly be launched as a separate privileged process without modifying the protected relay binary. This run did not yet implement or validate that daemon launch/persistence path.

A userspace daemon can broker stdio without kernel `SCM_RIGHTS` once running in the privileged execution context: it can create pipes/PTY locally and forward bytes over its own DISU socket. Kernel-level descriptor passing into the init relay is not required for that design. The missing init-side receiver source still prevents a coordinated DEXEC v3 protocol, but it does not preclude a separate root-toolbox broker. Therefore the actual remaining work is to implement and validate the broker's privileged lifecycle, socket ownership, child process streams, PTY, signals, environment/cwd, and policy; then integrate the shim, policy RPC, and Manager. No shim, PATH hook, policy grant, module installer, or companion RPC was activated in this run.

## Phase matrix

- Phase 1 protocol/credential/audit skeleton: complete (prior evidence).
- Phase 2 relay/stdio/PTY/env/cwd/signal gate: failed; exact sub-checks above.
- Phase 3 `su` shim: not started; backend cannot satisfy its execution contract.
- Phase 4 PATH/staging integration: not started; no shell bootstrap changed.
- Phase 5 policy RPC and CLI: not started; Phase 1 daemon remains `EOPNOTSUPP`.
- Phase 6 companion live RPC/module manager: not started; current Android app remains a socket reachability scaffold. Existing CI debug APK is not evidence of live RPC.

## Required engineering input

Next engineering step: implement a separate broker daemon and launch it as a DEXEC `toolbox` child (UID 0), then prove daemon persistence, socket access, SO_PEERCRED, policy enforcement, pipe-based stdin/stdout/stderr, PTY resize, signals, and teardown. The injected init relay payload source is only required if pursuing DEXEC v3/SCM_RIGHTS into the relay itself. Do not expose a `su` frontend until the broker tests pass.

