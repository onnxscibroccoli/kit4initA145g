# DISU + NetHunter Production RC1 — Unified Integration Specification

**Repository:** onnxscibroccoli/kit4initA145g
**Integration branch:** feat/disu-kali-production-rc1
**Base branch tip:** feat/agentic-blocker-resolution @ 644973436f9f01a8d7d0b42830d6047aab77feb6
**GUI branch integrated:** feat/kali-root-gui-prompt-spec-resolution @ f25bd57ccc4695f82c6fd239778e8f37b5d605b6
**Shared ancestor:** ca689c36fd732af6ace6e81bee8967b617b36cce
**Target:** Samsung Galaxy A14 5G SM-A146U, Android 15 / SDK 35, arm64-v8a, kernel 6.6.127-android15-8-abA146USQUKEZJ3-4k

## Evidence and delivery state

This document is the source of truth for the integration branch. This is source implementation plus local Termux-host testing. It is not a claim that the production broker, GUI prompt, OverlayFS bootstrap or Kali root session has passed a new device acceptance run.

- SOURCE_DOCUMENTED — unified policy, broker-launched prompt, root/proot CLI, bootstrap staging and acceptance procedure are implemented in this branch.
- VERIFIED_BY_HOST_CI — PENDING until the commit-bound GitHub Actions workflow completes successfully.
- VERIFIED_ON_DEVICE — target hardware identity was read-only confirmed during this session. New prompt/BAL behavior, post-reboot broker start, fresh artifact install, direct root chroot, capabilities, Kali DNS and mount teardown remain NOT_PROVEN.
- THEORIZED — a broker-originated Activity launch can surface through Android 15 / One UI when the necessary background-launch/overlay conditions are met.
- NOT_PROVEN — immediate visual prompt presentation on the SM-A146U. The Manager's overlay permission is user-controlled; permission declaration or a successful am start exit code does not prove the prompt was shown.
- UNAVAILABLE — transparent external IPv6 DNS interception on this kernel configuration. Do not mutate Android Private DNS as a partial workaround.

## 1. Immutable platform contracts

The DISU protocol remains v1: 12-byte header, magic 0x44495355, maximum payload 65,536 bytes, opcodes 0x01–0x0C unchanged. The runtime is Java/Dalvik through /system/bin/app_process plus the JNI PTY library. Do not replace it with a custom broker ELF or DEXEC-launched standalone service.

Authorization uses kernel SO_PEERCRED. Package names are derived from the peer UID with Android PackageManager; a caller-supplied package name, label, UID, PID or command string is never trusted. The prompt Intent carries only an opaque broker-generated request ID. The Manager retrieves request identity and the command summary from the authenticated broker RPC.

The policy remains default-deny. A missing Manager, failed Activity launch, timeout, malformed decision or invalid confirmation must never authorize execution. Audit events are appended to the root-owned private JSONL log. No allow_all_cli shortcut is introduced.

The approved hosts path remains a file-level bind for /system/etc/hosts with SHA-256:

    127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954

Never directory-bind /system/etc, never use full /system OverlayFS (known MS_PRIVATE EINVAL), never fall back to stock hosts, and never disable Broccoli DNS. The overlay set remains /vendor, /system_ext and /product through /dev/.overlay. Do not claim external IPv6 NAT/TProxy interception; CONFIG_IP6_NF_NAT is unset and OUTPUT TPROXY returned EINVAL in prior target observations.

Do not copy or fsck a live mounted scratch image. Keep original DirtyInit binaries and scratch images intact. The bootstrap's SD last-known-good snapshot must defer safely when freeze fails or an EBUSY condition is detected.

## 2. One authoritative approval-policy representation

Timed and permanent grants share the broker's existing root-owned policy.json representation and the same atomic save path. There is no second active persistent-grants.json authorization store.

- Allow Once: request-scoped decision; it does not write a UID grant.
- Allow Always: explicit second confirmation using I_ACCEPT_PERSISTENT_ROOT_RISK, then upserts a grant with expires_at=0. It persists through broker restarts and device reboots until revoked.
- Timed grant: expires_at is an absolute Unix timestamp greater than now.
- Deny / revoke: removes the UID grant from policy.json. The Manager's active-grant list permits one-tap revocation; disu-ctl deny --uid UID uses the same broker operation.
- The broker validates the Manager peer against the registered Manager UID before accepting manager-only RPCs. The administrator remains bound to SO_PEERCRED and the configured admin UID.

Atomic policy persistence uses a temporary sibling file, data fsync and rename. Android uses android.system.Os rename/stat operations; the host JVM fallback exists for isolated tests only. On Android the policy file must remain a regular root-owned file with mode 0600. The test suite checks serialization, reload, expiry pruning, restart-model persistence and revocation.

A pre-existing boot-scoped sidecar is historical data only; it is not read as an authorization source by the unified implementation. Do not delete historical files automatically during this integration.

## 3. Real-time GUI prompt

For a pending ungranted execution, the broker creates a pending request, schedules an asynchronous prompt-launch thread, then waits for an authenticated decision. The shell command is executed through ProcessBuilder argv, not shell interpolation.

The launch command targets Android user 0 and the explicit Manager component with NEW_TASK and EXCLUDE_FROM_RECENTS flags. Only request_id is included as an Intent extra. The Activity queries request_list, matches the exact request ID, shows SO_PEERCRED UID/GID/PID and a command summary, and maps UID to package names through PackageManager. A stale request ID never selects a different pending request.

The three decisions are:
- Allow Once — exactly one pending execution.
- Allow Always — an additional confirmation dialog, then permanent UID grant.
- Deny — reject the pending execution; the caller receives the broker's denial result.

The Manager declares QUERY_ALL_PACKAGES for UID-to-package visibility and suppresses Android Lint issue QueryAllPackagesPermission on that single permission with an in-manifest justification: a superuser prompt must map arbitrary requesting UIDs to installed packages, which a fixed <queries> list cannot do. This build is sideloaded, not Play-distributed. It also declares SYSTEM_ALERT_WINDOW; the user must grant overlay permission from Android Settings. The Activity uses a translucent dialog theme. This build does not include a full-screen-intent notification fallback. Android 15 background activity launch restrictions and Samsung One UI behavior must be verified on the actual device. If the Activity does not appear, the pending request still times out to default-deny; do not report prompt success from an am start exit code alone.

## 4. Unified NetHunter command

Use scripts/kit-nethunter for both execution modes:

    scripts/kit-nethunter status
    scripts/kit-nethunter check --mode root
    scripts/kit-nethunter check --mode proot
    scripts/kit-nethunter start --mode root
    scripts/kit-nethunter start --mode proot
    scripts/kit-nethunter stop
    scripts/kit-nethunter mounts

The root mode is a DISU-authorized chroot attempt. It requests real Android UID 0/GID 0 through the DISU shim, mounts /proc, /sys, /dev, /dev/pts and /dev/shm, binds Android / at Kali /android and adds the approved Android subpath binds. It writes Kali resolv.conf to nameserver 127.0.0.1. The root helper records every mount it owns before mounting, rejects pre-existing mountpoints, and unmounts only its own mounts in reverse order. A failed unmount retains its ownership record for recovery. It supports the system chroot command or toybox chroot where present.

UID 0/GID 0 do not imply full Linux capabilities. The target's capability bounding set, SELinux domain, mount policy and LSM checks still apply. Acceptance must record CapEff, CapPrm and CapBnd; this branch does not claim every capability is available.

The proot mode is a PRoot guest UID 0 emulation, not kernel root. It verifies the pinned PRoot and libtalloc SHA-256 values, clears inherited LD_PRELOAD, sets the private library/TMP paths, binds Android / at /android, exposes the DISU socket and shim under /android/data/local/tmp/disu, and bind-mounts a generated resolver file pointing to 127.0.0.1. Host-root operations inside the guest must explicitly use the DISU su shim and remain subject to broker policy.

Do not describe proot mode as a chroot, real UID 0, or full-capability execution. Do not use unsupported bind overrides. Stop the interactive shell with exit; its trap performs cleanup. The explicit stop command is the recovery path for an interrupted session.

## 5. Post-reboot ~/init reconciliation

The operator must first initialize the external SamsungRootKit/DirtyInit relay manually. The script will not create the relay or bootstrap privilege by itself.

The updated init sequence:
1. Confirms the relay is UID 0 and context u:r:init:s0.
2. Recovers/reconciles existing /dev/.overlay and /vendor, /system_ext, /product overlay state without reformatting or stacking.
3. Verifies and binds only the approved hosts file; stock-hosts fallback is forbidden.
4. Starts/verifies Broccoli DNS and performs both blocked-domain and normal-domain query checks.
5. If the broker is already healthy and default-deny, leaves its process, socket, policy and runtime artifacts untouched.
6. If the broker is absent and the complete staged artifact set exists, verifies SHA256SUMS, extracts the commit-bound JAR/JNI/control-client checksums, stages the DEX/JNI/control client through DirtyInit, independently verifies the installed JAR/JNI/control-client hashes, then calls scripts/disu-broker-start.
7. The broker-start helper verifies the live init-context relay, refuses stale sockets and orphan/live broker processes, refuses to unlink a socket or start a duplicate, verifies the JAR/JNI hashes, copies the launcher only when needed, launches detached app_process and polls the default-deny health RPC.
8. Re-queries the installed Manager package UID through PackageManager using the DirtyInit relay, then registers it through the admin-only manager_uid RPC.
9. Performs freeze-safe SD LKG backup, deferring safely on freeze failure / EBUSY.

The CI artifact staging directory defaults to:

    $HOME/.local/share/disu/staged

It must contain SHA256SUMS, BUILD_COMMIT, disu-broker-pty.jar, disu-manager-debug.apk, bin/su, bin/disu-ctl and bin/libdisu_pty.so (plus the build's ELF reports). The launcher and health helper are in the repository's scripts directory. The init script intentionally preserves an already-existing production su shim; staging exposes the new su artifact but does not replace that executable as an incidental side effect of routine bootstrap. Updating the production shim is a separately backed-up operator action.

If artifacts are missing, broker startup is reported as skipped; the bootstrap does not invent binaries, restart an unhealthy process, unlink a stale socket or weaken default-deny. A later rerun after staging can reconcile the broker. A healthy broker is always a no-op.

When init is copied to $HOME/init, SCRIPT_DIR falls back to $HOME/kit4initA145g if the copied script's parent has no scripts directory. Keep the checkout at that path or set up an equivalent script directory. The current session did not execute ~/init.

## 6. Host validation performed in this integration session

The following commands completed successfully on the connected Termux environment:

    bash scripts/test-filtering-defaults.sh
    bash disu/tests/test-shim-uid.sh
    bash disu/tests/test-disu-ctl-cli.sh
    bash scripts/test-blocker-resolution.sh
    bash scripts/test-disu-broker-start.sh
    bash scripts/test-disu-proot-mode.sh
    bash scripts/test-kit-nethunter.sh

Java compilation completed with:

    javac --release 8 -Xlint:all,-options -Werror
    clang -std=c11 -Wall -Wextra -Werror -fsyntax-only disu/disu-ctl.c

Executed Java tests:
- DisuApprovalPolicyTest — PASS, 24 checks.
- DisuBrokerPolicyAndPromptTest — PASS.
- DisuBrokerRequestQueueTest — PASS.
- DisuModuleArchiveTest — PASS, including archive/path/symlink/compression-bomb rejection cases.
- DisuModuleProviderTest — PASS.

The broker-start regression completed with 8 checks. The C client also passed strict Clang syntax/warning checks.

This is local Termux-host execution, not GitHub Actions. The Android Gradle/Kotlin build, AArch64 build, workflow artifact generation and GitHub CI result remain pending until Actions runs on the final commit.

## 7. SM-A146U device acceptance runbook

### 7.1 Verify the device and stage commit-bound CI artifacts

Read-only target check:

    getprop ro.product.model
    getprop ro.build.version.sdk
    getprop ro.product.cpu.abi
    uname -r

Expected target: SM-A146U, SDK 35, arm64-v8a, kernel 6.6.127-android15-8-abA146USQUKEZJ3-4k.

After the integration branch's GitHub Actions run is green, download the artifact for the exact commit (not from another commit):

    REPO="$HOME/kit4initA145g"
    COMMIT="<full-40-character-integration-commit>"
    RUN_ID="<successful-GitHub-Actions-run-id>"
    STAGE="$HOME/.local/share/disu/staged"
    mkdir -p "$STAGE"
    gh run download "$RUN_ID" --name "disu-aarch64-manager-$COMMIT" --dir "$STAGE"
    cd "$STAGE"
    test "$(cat BUILD_COMMIT)" = "$COMMIT"
    sha256sum -c SHA256SUMS
    test -s disu-broker-pty.jar
    test -s disu-manager-debug.apk
    test -x bin/su
    test -x bin/disu-ctl
    test -s bin/libdisu_pty.so

Install the APK only after checksum verification:

    termux-open --view "$STAGE/disu-manager-debug.apk"

Confirm the Android package installer. Reinstalling can change the application UID. The next ~/init queries PackageManager and re-registers the Manager UID. Do not manually trust a UID displayed by the app.

Back up the existing home bootstrap before replacing it with the integrated checkout version:

    test -f "$HOME/init" && cp -a "$HOME/init" "$HOME/init.pre-disu-rc1.$(date +%Y%m%d-%H%M%S)" || true
    install -m 0700 "$REPO/init" "$HOME/init"

### 7.2 Initialize relay, then run bootstrap twice

Manually initialize the external DirtyInit relay using the established operator procedure. Then run:

    "$HOME/dirtyinit" id
    "$HOME/init"
    "$HOME/init"

Expected: both runs preserve healthy broker state; the second run reports already-healthy/no-op for overlay, DNS and broker. Compare broker PID before/after the second run. A healthy broker must not be restarted. Confirm the Manager UID reported by broker status matches PackageManager output.

### 7.3 Test the interactive prompt and policy

With no grant for the Termux UID, run:

    su -c id

Check that the translucent DISU Manager prompt appears for this exact request and shows the peer UID/PID plus PackageManager mapping. Test Deny first; it must return a denial (EACCES) and must not execute id as UID 0. Run it again and choose Allow Once; it must execute once and must not add a persistent grant. Run it again, choose Allow Always, pass the second explicit confirmation, then inspect:

    /data/local/tmp/disu/bin/disu-ctl --socket /data/local/tmp/disu/su.sock list

The output must show that UID with expires_at=0 / permanent=true. Open Manager's active-grant list and revoke that UID with one tap; verify disu-ctl list no longer contains it and a new su request prompts again.

Test a broker restart only in a controlled maintenance window or with an isolated test broker. Do not kill the production broker as a routine acceptance step: the start helper deliberately refuses stale sockets and orphan processes, and the current production session must not be disrupted merely to obtain a test result. The unit test covers policy save/reload; device restart persistence remains unaccepted until that controlled procedure is run.

If the prompt does not display, verify that the user has explicitly granted overlay permission in Android Settings, keep default-deny, collect broker logcat/audit evidence, and record UI visibility as NOT_PROVEN. Do not change Android Private DNS or enable global CLI access to work around a missing prompt.

### 7.4 Test Kali root and PRoot modes

Set the repository script path for the current Termux shell:

    REPO="$HOME/kit4initA145g"
    KIT="$REPO/scripts/kit-nethunter"
    ROOTFS="/data/local/tmp/kali/rootfs"

Preflight:

    "$KIT" status --rootfs "$ROOTFS"
    "$KIT" check --mode root --rootfs "$ROOTFS"
    "$KIT" check --mode proot --rootfs "$ROOTFS"

Root-mode test (this asks DISU for real UID/GID 0):

    "$KIT" start --mode root --rootfs "$ROOTFS" -- /bin/sh -c 'id; grep -E "^(CapEff|CapPrm|CapBnd):" /proc/self/status; test -r /android/etc/hosts; getent ahostsv4 adservice.google.com; getent ahostsv4 example.com'

Require uid=0 and gid=0, record all three capability masks, confirm Android-root path visibility, confirm adservice.google.com resolves to the approved block response (normally 0.0.0.0), and confirm example.com resolves. UID/GID alone do not prove full capabilities.

PRoot mode:

    "$KIT" start --mode proot --rootfs "$ROOTFS" -- /bin/sh -c 'id; grep -E "^(CapEff|CapPrm|CapBnd):" /proc/self/status; test -r /android/etc/hosts; getent ahostsv4 adservice.google.com; getent ahostsv4 example.com; su -c id'

Require the PRoot guest to report its emulated UID 0 and the final su -c id to report the actual DISU-authorized host UID/context. Do not confuse the emulated identity with kernel root. Both modes must resolve through 127.0.0.1.

After each session, run:

    "$KIT" stop --rootfs "$ROOTFS"
    "$KIT" mounts --rootfs "$ROOTFS"
    grep -F "$ROOTFS/" /proc/mounts || true

Expected: no mounts remain below the Kali rootfs. If an unmount fails, do not delete the ownership state file or force-unmount unrelated mounts; preserve evidence and investigate.

### 7.5 Record results

Record exact UTC time, commit/build IDs, Manager UID, broker PID before/after, prompt visibility, each selected decision, policy list before/after revocation, root-mode UID/GID/capability masks, PRoot identity, DNS outputs, Android path visibility, mount list before/after, and any stderr/errno. Update logs/progress-ledger.json with only observed results and open a PR from feat/disu-kali-production-rc1 into feat/dirtyinit-sud-shim.

## 8. Explicitly unaccepted items

Until the device runbook is completed, do not describe this RC1 as production-complete. Specifically unaccepted:
- Android 15 / One UI immediate prompt display and timeout behavior.
- Manager overlay permission grant and background Activity launch reliability.
- Live broker re-registration after APK reinstall.
- Persistence across an actual production broker restart.
- One-command post-reboot restoration on the target.
- Direct chroot capability set / SELinux permissions / mount teardown.
- Broccoli DNS resolution and block response inside both live Kali modes.
- Zero leaked mounts after real root-mode shutdown.
- Android Gradle/Kotlin build and AArch64 CI artifact verification until the final workflow run is green.

The local source and test state is the candidate for review; a successful GitHub workflow and device evidence are release gates, not assumptions.
