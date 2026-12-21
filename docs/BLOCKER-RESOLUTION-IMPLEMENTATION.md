# DISU + NetHunter Production RC1 — Unified Integration Specification

**Repository:** onnxscibroccoli/kit4initA145g
**Integration branch:** feat/disu-kali-production-rc1
**Base branch tip:** feat/agentic-blocker-resolution @ 644973436f9f01a8d7d0b42830d6047aab77feb6
**GUI branch integrated:** feat/kali-root-gui-prompt-spec-resolution @ f25bd57ccc4695f82c6fd239778e8f37b5d605b6
**Shared ancestor:** ca689c36fd732af6ace6e81bee8967b617b36cce
**Target:** Samsung Galaxy A14 5G SM-A146U, Android 15 / SDK 35, arm64-v8a, kernel 6.6.127-android15-8-abA146USQUKEZJ3-4k

## Evidence and delivery state

This document is the source of truth for the integration branch. Original RC1 and foreground-monitor commits passed exact-commit GitHub Actions. The current worktree adds the on-device UID registration helper, safe live-image backup deferral, DEFEX-aware Kali preflight and the Kali loopback DNS listener; final commit-bound CI is pending.

- SOURCE_DOCUMENTED — unified policy, authenticated request RPC, user-started specialUse monitor, permission-gated overlay UI, UID registration helper, root/proot CLI and bootstrap reconciliation are implemented.
- VERIFIED_BY_HOST_CI — RC1 commit dfea8b5cd604f7f979bc517be4c29cd41916f197 and foreground-monitor commit 62bec041f9b2f5a61b1bd07405d2acc678aca72d passed exact-commit workflows; current worktree changes await final CI.
- VERIFIED_ON_DEVICE — SM-A146U / SDK 35 / arm64-v8a / kernel confirmed; Manager UID 10416 is registered; broker PID 24447 is healthy with admin UID 10347, allow_all_cli=false and two grants. After reboot, ~/init and its second idempotency run passed. Overlay/hosts/DNS state was restored. DISU delivered real UID/GID 0 and CapEff/CapBnd 000001ffffffffff. PRoot guest root bridge, A/AAAA DNS filtering, Android path visibility and clean PRoot teardown were verified.
- NOT_PROVEN — actual One UI overlay visibility, live Allow Once / Always / Deny through the overlay, production broker restart persistence and Manager monitor startup. The Manager overlay AppOp is observed as allow, but the Manager process and foreground monitor service were not running at latest inspection; user must open Manager from the launcher and enable the monitor.
- NOT_AVAILABLE_ON_TARGET — direct Kali chroot execution: Samsung DEFEX SafePlace killed the child process despite real DISU UID/GID 0 and full observed capabilities. Root preflight returns error 77 before creating mounts. PRoot mode is verified with the DISU host-root bridge.
- UNAVAILABLE — transparent external IPv6 DNS interception on this kernel configuration. Local IPv6 loopback DNS is supported; do not mutate Android Private DNS or claim external IPv6 interception.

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

## 3. Real-time GUI prompt and Android 15 background execution

The broker does not force-start an Activity from its root daemon. Android 10+ background Activity launch restrictions (tightened in Android 14/15) make `am start` an unreliable approval transport, and a broker-originated Activity can be duplicated when the Manager is already monitoring requests. The broker now creates a pending request, writes an audit event, and waits for an authenticated decision. Missing UI, monitor failure, timeout, malformed decision or RPC failure remains default-deny.

The Manager provides an explicit operator-enabled monitor:

- The user opens DISU Manager and selects **Enable real-time background approvals**.
- If `SYSTEM_ALERT_WINDOW` is not enabled, the app opens Android's per-app **Display over other apps** Settings page. This permission is never silently granted or bypassed.
- On return from Settings, the Activity starts `SuPromptMonitorService` while the app is foreground. The service declares Android 14+ `specialUse` foreground-service type, posts an ongoing notification, and polls authenticated `request_list` RPC at a bounded interval.
- For a pending request, the service maps the verified SO_PEERCRED UID through PackageManager and displays a `TYPE_APPLICATION_OVERLAY` prompt. The overlay includes verified UID/GID/PID, package mapping, timestamp and broker-supplied command summary.
- **Allow Once**, confirmed **Allow Always**, and **Deny** are sent through the broker's manager-UID-authorized request RPC. Allow Always writes `expires_at=0`; Deny returns EACCES. UI touch targets reject obscured touches.
- The Manager's Stop button stops the foreground monitor. If overlay permission is revoked, the service cannot display prompts and requests time out denied.
- `SuPromptActivity` is now non-exported. The broker no longer launches it; this removes an externally invocable Activity surface and avoids relying on BAL exemptions.

The Manager declares QUERY_ALL_PACKAGES for arbitrary UID-to-package mapping and suppresses Android Lint issue QueryAllPackagesPermission on that single permission with an in-manifest justification. It also declares SYSTEM_ALERT_WINDOW, FOREGROUND_SERVICE, FOREGROUND_SERVICE_SPECIAL_USE and POST_NOTIFICATIONS. The user must explicitly grant overlay permission. Notification visibility is subject to Android notification settings; the foreground-service task remains visible to Android's system task manager.

The foreground monitor implementation has a host static regression script (`scripts/test-manager-prompt-monitor.sh`) and is compiled/linted by the Android Gradle workflow. The monitor must be enabled once by the operator after installation and overlay permission grant. **No Activity-launch exit code, service start result, or static test proves that One UI visibly rendered the prompt.** Device acceptance requires observing the overlay while another app is foreground and completing all three decisions.

## 4. Unified NetHunter command

Use scripts/kit-nethunter for both execution modes:

    scripts/kit-nethunter status
    scripts/kit-nethunter check --mode root
    scripts/kit-nethunter check --mode proot
    scripts/kit-nethunter start --mode root
    scripts/kit-nethunter start --mode proot
    scripts/kit-nethunter stop
    scripts/kit-nethunter mounts

The root mode is a DISU-authorized direct-chroot attempt, but it is currently unavailable on this SM-A146U. The broker delivered real UID 0/GID 0 with CapEff=CapBnd=000001ffffffffff, NoNewPrivs=0 and context u:r:toolbox:s0. The first Kali child exec (`/usr/bin/env`, followed by `/usr/bin/dash`) was killed with SIGKILL/137; kernel diagnostics recorded Samsung DEFEX SafePlace violations. The helper's new `check_root_chroot` probe detects this and returns error 77 before creating mounts. Do not disable DEFEX, patch the kernel, or shadow system executables as a shortcut. The second mount test left no helper-owned mounts and restored the resolver; the redundant `/android/system` alias bind was removed to avoid EBUSY.

The PRoot mode is a PRoot guest UID 0 emulation, not kernel root. On-device the guest reported CapEff=0 and NoNewPrivs=1, while `su -c id` from inside the guest returned actual host UID 0/GID 0 and CapEff=000001ffffffffff through DISU. `/android/data/data/com.termux/files/home` was visible. The PRoot binary and libtalloc SHA-256 values remain pinned, inherited LD_PRELOAD is cleared, and the DISU socket/shim are exposed under `/android/data/local/tmp/disu`.

Broccoli DNS inside Kali uses a loopback-only dnsmasq listener on 127.0.0.1:53 and [::1]:53, started through DISU and dropped to UID 9999 (`nobody`), forwarding to DNSProxy at 127.0.0.1:5354. The existing dnsmasq 127.0.0.1:5353 / [::1]:5353 remains the IPv4 REDIRECT target. A deterministic IPv6 companion hosts file is generated from the unchanged approved hosts file and loaded by both dnsmasq instances. On-device PRoot tests resolved example.com A/AAAA and returned 0.0.0.0 / :: for blocked adservice.google.com A/AAAA. External IPv6 DNS interception remains unavailable.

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
7. The broker-start helper verifies the live init-context relay and refuses orphan/live broker processes. If a socket inode exists, it checks /proc/net/unix and requires a numeric dead PID file before reclaiming the socket/PID pair. A kernel-visible socket, missing PID evidence, malformed PID, live PID or ambiguous state remains untouched and fails closed. It verifies the JAR/JNI hashes, copies the launcher only when needed, launches detached app_process and polls the default-deny health RPC.
8. Re-queries the installed Manager package UID through PackageManager using the DirtyInit relay, then registers it through the admin-only manager_uid RPC.
9. Performs an offline-only SD LKG backup. If `/dev/.overlay` is mounted or the scratch image is still loop-attached, it defers and preserves the previous LKG. It never freezes/copies/fscks a live mounted scratch image.

The CI artifact staging directory defaults to:

    $HOME/.local/share/disu/staged

It must contain SHA256SUMS, BUILD_COMMIT, disu-broker-pty.jar, disu-manager-debug.apk, bin/su, bin/disu-ctl and bin/libdisu_pty.so (plus the build's ELF reports). The launcher and health helper are in the repository's scripts directory. The init script intentionally preserves an already-existing production su shim; staging exposes the new su artifact but does not replace that executable as an incidental side effect of routine bootstrap. Updating the production shim is a separately backed-up operator action.

If artifacts are missing, broker startup is reported as skipped; the bootstrap does not invent binaries, restart a healthy broker, remove a kernel-visible or ambiguous socket, or weaken default-deny. A proven reboot-stale socket/PID pair is reclaimed only after checking /proc/net/unix, the broker process list and a numeric dead PID. A later rerun after staging can reconcile the broker. A healthy broker is always a no-op.

When init is copied to $HOME/init, SCRIPT_DIR falls back to $HOME/kit4initA145g if the copied script's parent has no scripts directory. Keep the checkout at that path or set up an equivalent script directory. After the 2026-12-21 reboot, the operator manually initialized DirtyInit and ran `~/init`; the broker, overlays, approved hosts and DNS were restored, Manager UID 10416 was registered, and the SD LKG backup safely deferred because the scratch image remained mounted. A second `~/init` run passed idempotency. This is a verified post-reboot cycle; a subsequent reboot cycle is not required to establish this one result.

## 6. Host validation performed in this integration session

The following commands completed successfully on the connected Termux environment:

    bash scripts/test-filtering-defaults.sh
    bash disu/tests/test-shim-uid.sh
    bash disu/tests/test-disu-ctl-cli.sh
    bash scripts/test-blocker-resolution.sh
    bash scripts/test-disu-broker-start.sh
    bash scripts/test-disu-proot-mode.sh
    bash scripts/test-kit-nethunter.sh
    bash scripts/test-disu-register-manager-uid.sh
    bash scripts/test-init-live-image-safety.sh
    bash scripts/test-broccoli-dns-kali.sh

Java compilation completed with:

    javac --release 8 -Xlint:all,-options -Werror
    clang -std=c11 -Wall -Wextra -Werror -fsyntax-only disu/disu-ctl.c

Executed Java tests:
- DisuApprovalPolicyTest — PASS, 24 checks.
- DisuBrokerPolicyAndPromptTest — PASS.
- DisuBrokerRequestQueueTest — PASS.
- DisuModuleArchiveTest — PASS, including archive/path/symlink/compression-bomb rejection cases.
- DisuModuleProviderTest — PASS.

The broker-start regression now completes with 10 checks, including protection of kernel-visible sockets and recovery of a proven reboot-stale endpoint. The C client also passed strict Clang syntax/warning checks.

This is local Termux-host execution, not GitHub Actions. The foreground-monitor commit's Android Gradle/Kotlin and AArch64 workflow passed on commit 62bec041f9b2f5a61b1bd07405d2acc678aca72. The current worktree follow-up's final commit-bound CI remains pending. The latest post-reboot device acceptance is documented in docs/ANDROID15-PROMPT-ACCEPTANCE.md.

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

Expected: both runs preserve healthy broker state; repeated current-session runs reported healthy/no-op overlay, DNS and broker, with Manager UID 10416 registered from PackageManager. The live scratch image backup is intentionally deferred while `/dev/.overlay` is mounted; the previous SD LKG is preserved. A true post-reboot test remains outstanding.

### 7.3 Enable and test the interactive prompt and policy

Tap the DISU Manager app icon in the Android launcher. A shell-originated launch created a visible task but Android 15 kept Termux top-resumed, demonstrating that the app must be foregrounded by the user. In Manager, select **Enable real-time background approvals**. If Android opens the per-app Display over other apps screen, explicitly enable permission for DISU Manager and return to the app. Allow notifications if prompted. Confirm the ongoing notification **DISU approval monitor active** is present. Leave the Manager and bring another app to the foreground before testing.

With no grant for the Termux UID, run:

    su -c id

The foreground monitor should display a DISU overlay above the foreground app for this exact request and show the broker-verified UID/PID plus PackageManager mapping. Test Deny first; it must return a denial (EACCES) and must not execute id as UID 0. Run it again and choose Allow Once; it must execute once and must not add a persistent grant. Run it again, choose Allow Always, pass the second explicit confirmation, then inspect:

    /data/local/tmp/disu/bin/disu-ctl --socket /data/local/tmp/disu/su.sock list

The output must show that UID with expires_at=0 / permanent=true. Open Manager's active-grant list and revoke that UID with one tap; verify disu-ctl list no longer contains it and a new su request prompts again.

Test a broker restart only in a controlled maintenance window or with an isolated test broker. Do not kill the production broker as a routine acceptance step: the start helper deliberately refuses stale sockets and orphan processes, and the current production session must not be disrupted merely to obtain a test result. The unit test covers policy save/reload; device restart persistence remains unaccepted until that controlled procedure is run.

If the prompt does not display, verify that the foreground-service notification is active and that the user explicitly granted overlay permission in Android Settings. Keep default-deny, collect broker audit/logcat and service notification evidence, and record UI visibility as NOT_PROVEN. Do not change Android Private DNS or enable global CLI access to work around a missing prompt.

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
- Android 15 / One UI overlay visibility after user grants SYSTEM_ALERT_WINDOW and starts the foreground monitor.
- Live Allow Once / confirmed Allow Always / Deny interaction and one-tap revocation.
- Persistence across an actual production broker restart (isolated broker test still to be run).
- A true post-reboot `~/init` cycle (current-session repeated runs passed).
- Direct chroot is blocked by observed Samsung DEFEX SafePlace; no bypass is claimed.
- PRoot + DISU host-root bridge is verified, including A/AAAA Broccoli DNS and Android path visibility.
- Zero leaked mounts after a real successful root-mode shutdown; current root-mode probe fails before mounts and cleanup after the prior attempt was verified.
- Final CI for the current follow-up commit.

The local source and test state is the candidate for review; a successful GitHub workflow and device evidence are release gates, not assumptions.
