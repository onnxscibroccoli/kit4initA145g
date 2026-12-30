# DISU broker entrypoint regression and recovery — 2026-12-29

## Status

- Historical UID-0 bridge: `VERIFIED_BY_EXECUTION`.
- Current device stale broker endpoint: `VERIFIED_BY_EXECUTION`.
- Recovery helper and regression tests: `VERIFIED_BY_EXECUTION` in Termux test harness.
- Live restart through the new DEXEC fallback: `NOT_PROVEN` until RDC reconnects.
- Kali `su -c id` after recovery: `NOT_PROVEN` on this boot.
- XFCE Kali Terminal launch: `NOT_PROVEN` on this boot.

## Historical proof — reuse, do not reinvent

The repository history already contains the required host-root implementation:

1. `notes/disu-recovery-run-20261218.md` records a controlled DEXEC child running as `uid=0(root) gid=0(root) context=u:r:toolbox:s0`.
2. `disu/README.md` records the production broker at PID 10531, UID/GID 0:0, context `u:r:toolbox:s0`; it also records a Kali-originated `su -c id` returning UID 0 in toolbox context after an authenticated broker grant.
3. Commit `28a9426` records the 2026-12-21 post-reboot acceptance: the manually initialized broker was healthy, a second `~/init` run was idempotent, Kali PRoot ran, and `su -c id` returned actual host UID/GID 0.
4. Commit `5ceacc5` preserved the DISU shim at the front of Kali's login PATH. That change is retained.

These are the baseline. The fix retains the existing DEX broker, JNI PTY library, `SO_PEERCRED` authorization, default-deny policy, and `su` shim.

## Regression isolated on the SM-A146U

The 2026-12-29 RDC inspection found:

- `/data/local/tmp/disu/su.sock` existed as a filesystem socket inode.
- PID file `/data/local/tmp/disu/dirtyinit-sud.pid` contained PID `10938`.
- No DISU broker process was present.
- The socket path was absent from `/proc/net/unix`, so there was no kernel listener.
- The direct KernelSU root path still worked: `su -c id` returned UID 0 in `u:r:ksu:s0`.
- SELinux was Enforcing.

Two recovery assumptions had become invalid:

### 1. DirtyInit cannot read the protected PID file

The old helper used `DIRTYINIT cat $PIDFILE`. The live PID file is root-owned and mode 0600. The DirtyInit relay returned permission denied while reading it, so the helper could not prove whether the recorded PID was dead. The old code correctly refused to unlink the endpoint, but it had no authorized read path.

**Correction:** use the already-verified `KSU_SU_BIN -M -c` path to inspect the socket inode, read the PID file, check `kill -0`, inspect `/proc/net/unix`, and remove only the proven-stale socket/PID pair. DirtyInit remains authoritative for its relay identity and process-list checks. A live PID, kernel listener, orphan broker process, malformed PID, unreadable file, or ambiguous socket still fails closed.

### 2. DEXEC now enforces SELinux entrypoint labels

The historical launch command was:

```sh
dexec -d toolbox /system/bin/sh <broker-launcher> <admin-uid>
```

That was valid in the earlier device run recorded in the December 18 note. On the current DEXEC service, the same request is rejected: `/system/bin/sh` has label `shell_exec`, which is not accepted as the `toolbox` domain entrypoint. This is a compatibility change in the current DEXEC/SELinux entrypoint enforcement, not a reason to replace the existing broker.

**Correction:** probe the historical entrypoint with a harmless `exit 0` command first. If it still works, retain the exact historical toolbox-shell launch. If and only if DEXEC returns its explicit `SELinux entrypoint check failed` diagnostic, launch the same broker main class through its valid Android `zygote_exec` entrypoint:

```sh
dexec -d zygote /system/bin/app_process \
  -Ddisu.base=/data/local/tmp/disu \
  -Ddisu.pty.library=/data/local/tmp/disu/lib/libdisu_pty.so \
  -cp /data/local/tmp/disu/disu-broker-pty.jar \
  /system/bin org.onnxscibroccoli.disu.DisuBroker --admin-uid 10347
```

`DisuBroker` and `DisuPty` now accept those Java properties when their environment variables are not present. This avoids requiring a shell interpreter in the DEXEC target domain. The broker process entrypoint is zygote in this compatibility mode; child commands such as `/system/bin/id` still use the stock `toolbox_exec` transition. Therefore the acceptance criterion is the actual Kali-originated `su -c id` result, not an assumption about the broker daemon's own SELinux domain.

The helper does not fall back on arbitrary DEXEC failures. A relay failure, unknown error, bad artifact hash, missing root wrapper, or failed health check remains a hard failure.

## SELinux mode and the manual init contract

The history identifies the configuration change that explains the boot-mode regression:

- Commit `2693e98` switched the KernelSU LKM loader to the DirtyInit DEXEC route and supplied `preserve_permissive=1`. That parameter prevents KernelSU late-load from changing an already-Permissive state; it does **not** turn an Enforcing boot into Permissive.
- Commit `58becca` made the baseline-alpha `~/init` path fail closed under SELinux Enforcing unless the operator explicitly supplies `BROCCOLI_SETENFORCE_PERMISSIVE=1`. This was an intentional security gate, but it changed the old one-command reattachment behavior if the operator runs plain `~/init`.
- The current boot was read as Enforcing. Therefore the previously proven toolbox DEXEC path was not being started under the historical SELinux mode. This is the primary boot-configuration regression; the protected PID-file read and current DEXEC entrypoint validation are the two additional recovery defects.


Commit `58becca` documents the baseline-alpha contract: the integrated profile fails closed under SELinux Enforcing unless the operator explicitly runs:

```bash
BROCCOLI_SETENFORCE_PERMISSIVE=1 ~/init
```

The current device reported Enforcing. This is why a plain `~/init` can stop before DISU reconciliation. The explicit flag is an operator opt-in already present in the repository; the helper does not silently change SELinux mode. The KernelSU loader's `preserve_permissive=1` option preserves a permissive state after KernelSU load, but does not by itself change an Enforcing boot into Permissive.

The native workflow now packages `classes.dex` as a reproducible JAR with a fixed ZIP timestamp and no generated manifest, then compares the built JAR/JNI SHA-256 values against the exact pins in `scripts/disu-broker-start`. A build cannot publish an artifact whose hashes disagree with the runtime's fail-closed pins.

## Regression coverage

`scripts/test-disu-broker-start.sh` covers:

1. healthy broker is a strict no-op;
2. current DEXEC entrypoint rejection selects app_process fallback;
3. historical toolbox-shell DEXEC remains supported when its preflight passes;
4. socket inode without PID evidence is preserved;
5. kernel-visible listener blocks cleanup;
6. reboot-stale socket plus dead numeric PID is reclaimed;
7. dead PID file without socket is reclaimed;
8. orphan broker process blocks duplicate startup;
9. live PID blocks cleanup;
10. unrelated DEXEC failure does not trigger fallback.

The test suite passed all 10 checks on the SM-A146U Termux environment. The native workflow also compiles the DEX broker and JNI PTY library from the updated source and runs the existing DISU, PRoot, init-order, policy, and broker regression tests.

The earlier native CI run `52628799695` uploaded artifact `disu-aarch64-manager-b00cde0f57e13f3f5109f5daaacb2cbf4934f0af` (artifact ID `18190925408`) with a non-deterministic JAR hash of `3fce54b3251db6b263c5e70ce28e819407b295fa1d9c2bdd080db0d0d7a98fe0`. Its `classes.dex` was inspected and contains both `disu.base` and `disu.pty.library`, confirming the Java property fallbacks. The build was then made reproducible using a fixed ZIP timestamp and no manifest. The Java 17 native workflow run `52630747032` produced the deterministic broker DEX hash `aeae9ad1f2424103744605f377e7a6ea2918c0272db614f763c3b71c1bbdbb24` and unchanged PTY JNI hash `f2bb0e539d65af52e38672151d8a9545745be77df5f6a64fcb1b5259490d5869`. Its first pin-verification attempt failed because the workflow parsed the environment fallback assignment instead of the literal pin; the parser was corrected in commit `b16959a`. The helper and regression test now pin the deterministic hash. A fresh `workflow_dispatch` run is still needed to publish the matching artifact ZIP. The artifact has not yet been installed on the phone; deployment and live acceptance remain pending RDC reconnect.

## Live recovery and acceptance sequence

After RDC reconnects:

1. Dispatch a fresh native build from Termux so the deterministic JAR and hash manifest are published:

   ```bash
   gh workflow run disu-native.yml -R onnxscibroccoli/kit4initA145g --ref fix/disu-broker-entrypoint-recovery-current
   ```

   Download the successful run's `disu-aarch64-manager-<commit-sha>` artifact with `gh run download <run-id> -R onnxscibroccoli/kit4initA145g -n disu-aarch64-manager-<commit-sha> -D "$HOME/.cache/disu-native-artifact"`. Verify `BUILD_COMMIT`, `SHA256SUMS`, and the broker DEX/JNI hashes before installation.
2. Verify KSU is already established and `KSU_SU_BIN -M -c 'id; id -Z'` is UID 0 in the KSU context.
3. Back up the installed `/data/local/tmp/disu/disu-broker-pty.jar`, then install only the verified deterministic JAR from the artifact. The PTY JNI hash is unchanged; do not replace the existing library unless its hash check fails. Do not replace the existing `su` shim or `disu-ctl` as part of this recovery.
4. Run the documented opt-in integrated init: `BROCCOLI_SETENFORCE_PERMISSIVE=1 ~/init`.
5. Verify `getenforce`, broker status, socket listener, broker PID/domain, and `allow_all_cli=false`.
6. From Kali PRoot, run `bash /android/data/data/com.termux/files/home/kit4initA145g/tests/test-kali-disu-uid0-live.sh`. Expected: PRoot guest UID 0 remains emulated; the Kali PATH resolves the Android DISU shim; the guest-visible socket path is correct; the DISU request returns actual Android host UID/GID 0 and the child command reports `u:r:toolbox:s0`.
7. Confirm a second `~/init` is idempotent and does not restart the healthy broker.
8. Install the corrected XFCE desktop entries. Kali Terminal must run `/bin/bash --login` inside the already-running guest; it must not call `nh-disu` or start nested PRoot.
9. Test Android Root Terminal separately through the existing DISU shim.

No broad reset, rootfs replacement, grant change, policy relaxation, or broker kill is part of this recovery.

## 2026-12-30 integration addendum — Firefox / DNS preservation

The PR branch now carries the minimal compatible portions of the open DNS
hardening work without retargeting this PR to the older DNS branch:

- `scripts/kit-nethunter` and `scripts/kit-nethunter-root-helper` now
  generate the accepted PRoot resolver order
  `127.0.0.1`, `1.1.1.1`, `1.0.0.1`. The invalid IPv6 loopback
  secondary `::1` is absent. Rootfs mount behavior is unchanged.
- `scripts/start-dnsproxy.sh` uses the existing listener
  `127.0.0.1:5354`, certificate-verified Google and Cloudflare DoH
  upstreams in parallel, bootstrap resolvers `8.8.8.8:53` and
  `1.1.1.1:53`, and the Termux CA bundle. No insecure TLS flag or
  plaintext upstream is added.
- `scripts/start-broccoli-dns-ksu-aware.sh` now invokes the tracked
  branch-local proxy and dnsmasq launchers. This makes the normal init path
  execute the same source files that Actions validates, while retaining the
  existing `$HOME/broccoli-dns` binary, config, state, and log locations.
- `init` comments and query-test diagnostics now describe DoH; no startup
  order, host source, mount, firewall, Firefox profile, CA bundle, or SELinux
  policy logic was changed.
- `scripts/test-kit-nethunter.sh` and
  `scripts/test-broccoli-dns-kali.sh` cover the IPv4 resolver fallback,
  reject `::1`, preserve explicit resolver overrides, and assert that the
  manual KSU/DISU DNS wrapper calls the tracked DoH launchers.
- The historical 2026-12-28 Firefox / DoH execution record is preserved in
  `notes/dns-resolver-doh-hardening-20261228.md`. It remains historical
  device evidence, not proof that this PR branch is installed or that the
  device has rebooted since that acceptance run.

### Runit lifecycle boundary

`scripts/install-broccoli-dns-runit.sh` is included for reproducibility but
is deliberately not called from every `~/init`. It backs up and writes the
two optional runit service scripts. Those scripts wait for
`$HOME/broccoli-dns/run/authorized_boot_id` to match the current kernel boot
ID. The tracked `init`, `scripts/ksu-services-init.sh`, and
`scripts/start-broccoli-dns-ksu-aware.sh` do not write that authorization
marker or activate those services. The default manual init path already
starts and verifies the tracked DoH launchers directly. Automatically
authorizing the runit daemons without inspecting the live service tree risks
starting a second dnsmasq, so the optional runit lifecycle remains
`NOT_PROVEN` and is not enabled by this patch.

### Updated validation scope

- Resolver and DNS wrapper source changes: committed on this PR branch.
- Launcher Actions workflow: successful on the current integration branch
  before the latest DNS-only source updates; a fresh run is pending for the
  newest head.
- Native broker build and deterministic JAR/JNI pin checks: the parser and
  hash comparison passed in a prior run; the latest head's build is pending.
- Actual device broker deployment, Kali-originated host UID/GID 0 acceptance,
  browser UI/network retest, repeated `~/init`, XFCE launch, and post-reboot
  acceptance: `NOT_PROVEN` because RDC command execution is still timing out.
- No device-side file, socket, service, grant, resolver, Firefox, rootfs, or
  SELinux change has been made by this GitHub-only source integration.

The DoH launcher additionally verifies any existing port-5354 process before
reusing it. It inspects the process command line for both approved DoH
endpoints and parallel mode, then checks the process environment for the
configured Termux CA bundle. A listener with old DoT arguments, missing DoH
arguments, or the wrong CA bundle is left untouched and causes a visible
exit-78 mismatch. The fake-proc test
`scripts/test-dnsproxy-doh-listener.sh` covers valid reuse, stale DoT, and
wrong-CA cases without launching, killing, or restarting a real process.

The manual dnsmasq launcher now applies the same non-destructive ownership
rule to port 5353. It checks for an existing listener before starting and
reuses it only when its command line references the approved
`$HOME/broccoli-dns/dnsmasq.conf`. A port-5353 listener with an unknown
owner or a different config causes exit 78; the existing process remains
untouched. This handles the case where the optional runit service is already
running but did not create the manual PID file. The fake-proc regression
`scripts/test-dnsmasq-listener-owner.sh` covers exact-config reuse,
wrong-config rejection, and unknown-owner rejection.

The dnsmasq ownership guard additionally checks the live process executable
path, not just its config filename. It accepts only the Android system
`/system/bin/dnsmasq` path used by the manual launcher or the Termux
`$PREFIX/bin/dnsmasq` path used by the optional runit service. For the
Termux binary, it checks the reported version and refuses the known
busy-looping 2.51 release. A foreign executable with the same config is not
accepted. The fake-proc regression covers both approved executable paths,
Termux 2.51 rejection, foreign executable rejection, wrong-config rejection,
and unknown listener ownership.

The dnsmasq identity check is grounded in the running process image as well
as its NUL-delimited command line. It reads `/proc/<pid>/exe`, compares the
resolved executable to the canonical `/system/bin/dnsmasq` or
`$PREFIX/bin/dnsmasq` path, and rejects an unreadable/replaced executable.
Only after the process image matches the Termux binary does it query that
binary's version and reject 2.51. The fake-proc test now supplies an
`exe` symlink and exercises both permitted image paths and an unapproved
image.

The proxy and dnsmasq launchers no longer depend on `netstat -anp` to
identify existing listeners. The shared
`scripts/find-udp-listener-pid.sh` helper reads the socket inode from
`/proc/net/udp`, then scans same-UID process file descriptors for the
matching `socket:[inode]` symlink. This matches the design requirement that
both daemons run under the Termux service UID rather than root, avoids
requiring privileged PID visibility from Toybox netstat, and distinguishes
no listener (exit 1) from active but unidentifiable/ambiguous ownership
(exit 78). The latter prevents any duplicate start. CI runs
`scripts/test-find-udp-listener-pid.sh` against fake procfs state.

## 2026-12-30 live device inspection — runtime preserved

This run used RDC against the SM-A146U. It intentionally separated the existing KSU root path from the DISU broker path and did not alter Firefox, RustDesk, policy grants, the Kali rootfs, the SELinux mode, or the production broker runtime.

### Observed device state

- `su -M -c 'id; id -Z'` returned Android host `uid=0(root) gid=0(root)` in `u:r:ksu:s0`. KernelSU root remained available.
- SELinux reported `Enforcing`.
- `/data/local/tmp/disu/su.sock` and `dirtyinit-sud.pid` were absent; no `DisuBroker` process or kernel Unix-socket listener was present.
- The existing policy remained `allow_all_cli=false` with its pre-existing grant entries. No grant or manager UID was changed.
- Before staging, installed hashes were: broker JAR `c4413001f5860ad4b1e269fd926ecc6770bb142d32478e534cb582179ecfd4f1`; `disu-ctl` `f0675fc8fde6c1cd97edb426b1242dfa14b60ce9ed234d4619bfc5cd2406b461`; JNI `f2bb0e539d65af52e38672151d8a9545745be77df5f6a64fcb1b5259490d5869`; `su` `c90507b5b53db27415a1fa6e39378defdbe0c4401866fab83e5b50e162e4839b`. Only the JAR and controller were stale relative to the new pinned build; the JNI and shim already matched.

### Historical-path verification and current DEXEC behavior

The device's preserved `/data/local/tmp/disu/pty-smoke/dexec-toolbox-shell.txt` still records the original successful toolbox child as UID/GID 0 with `u:r:toolbox:s0`. Historical broker audit files record live broker processes in that same toolbox context. This remains the golden behavior to preserve.

Current harmless probes established:

- `dexec -d toolbox /system/bin/app_process ... --help` is rejected by the current entrypoint-label check because `app_process` is `system_file`, not `toolbox_exec`.
- The corresponding `dexec -d zygote /system/bin/app_process ... --help` class-load probe succeeds with exit 0. It printed only the broker help and created no socket, PID file, or broker process.
- The test used the exact deterministic broker JAR downloaded from Actions. This verifies the zygote entrypoint can load the class; it does **not** prove a live broker or toolbox-context child yet.

### Artifact and test provenance

- GitHub Actions run `52660942398` produced artifact `18204091863` for the earlier PR head. Its extracted `SHA256SUMS` manifest verified successfully, including deterministic broker JAR `aeae9ad1f2424103744605f377e7a6ea2918c0272db614f763c3b71c1bbdbb24` and unchanged JNI `f2bb0e539d65af52e38672151d8a9545745be77df5f6a64fcb1b5259490d5869`.
- The complete verified artifact was staged under the normal `$HOME/.local/share/disu/staged` location for the integrated init contract. The initial manifest check caught an omitted Manager APK in the staging copy; after adding it, the full manifest passed. The production `/data/local/tmp/disu` JAR and controller hashes were re-read and remained unchanged. No production artifact replacement or backup rotation occurred.
- On-device shell regression `scripts/test-disu-broker-start.sh` passed all 11 checks. `tests/test-termux-kali-launchers.sh` passed all checks, and relevant shell syntax checks passed.
- A later native workflow run on the intermediate PR head failed in `scripts/test-dnsmasq-listener-owner.sh` because the test fixture set `REUSED_PID` to a literal dollar sign. The current PR branch has since corrected the fixture to `REUSED_PID=$$`; the fresh native run for that newer head is the authoritative CI result.

### Firefox and RustDesk coexistence baseline

The recorded successful `~/krdnh` run remains the baseline: `KRDNH_STATUS=READY`, `FIREFOX_NETWORK=READY`, `FIREFOX_WINDOW=RESTORED`, and `RUSTDESK_DESKTOP_STACK=READY`. That run also explicitly logged `DISU_BROKER=UNAVAILABLE`; the Android Root Terminal stayed consent-gated and did not block Firefox or RustDesk.

No Firefox profile, browser launcher, Xauthority, RustDesk service, X11 session, Kali rootfs, DNS listener, or overlay was modified during this DISU inspection. A post-recovery `~/krdnh` retest is still required after the broker is live.

### Current acceptance status

- Historical host UID/GID 0 in toolbox domain: `VERIFIED_BY_EXECUTION`.
- Current KernelSU `su -M` host UID/GID 0: `VERIFIED_BY_EXECUTION`.
- Deterministic CI artifact manifest: `VERIFIED_BY_EXECUTION`.
- Current zygote app_process class-load probe: `VERIFIED_BY_EXECUTION`.
- Live DISU listener, broker health, Kali-originated `su -c 'id; id -Z'`, idempotent `~/init`, Android Root Terminal, and XFCE Kali Terminal: `NOT_PROVEN`.
- Firefox/RustDesk coexistence after a live broker restart and physical reboot: `NOT_PROVEN`.

The next production step remains guarded: create a timestamped root-owned backup of the installed JAR/controller, install only the verified pinned JAR/controller, verify their hashes, run the PR helper, and accept only a live Kali request that returns actual host UID/GID 0. Keep the current SELinux state unless the operator explicitly opts into the repository's existing permissive-mode contract.

### Boot-scoped DNS process identity

The manual dnsmasq state now consists of PID plus
`$HOME/broccoli-dns/run/dnsmasq.boot_id`. A current kernel boot ID is required
before startup. State is atomically recorded only after the listener is
verified. If the sidecar is missing or refers to a previous boot, the PID is
discarded as stale state without sending any signal; this prevents Android
PID reuse from blocking bootstrap or targeting an unrelated process.

A reusable port-5353 listener must have exactly three NUL-separated argv
entries: approved binary, `--no-daemon`, and the exact Broccoli config path.
Its `/proc/<pid>/exe` link must identify the same canonical approved binary
inode, and the process must be the same-UID socket owner. The Termux binary
version must be readable and must not be 2.51. Prefix-like config paths,
extra flags, missing executable/version identity, and ambiguous owners fail
closed.

The DNSProxy re-use check now has the same exact-NUL-argv and executable
image requirement, in addition to both approved DoH URLs, parallel mode, and
the exact configured CA environment. Its regression test rejects DoT,
extra `--insecure`, wrong CA, foreign executable, and foreign-UID owners.

The manual stop helpers use the socket-inode finder and exact process identity
before sending SIGTERM. They discard stale DNSMasq PID/boot state without
signaling, reject a different socket owner, and refuse a process whose parent
is the relevant runit supervisor. Neither helper sends SIGKILL. Actions checks
shell syntax and verifies owner/supervisor checks occur before SIGTERM.
