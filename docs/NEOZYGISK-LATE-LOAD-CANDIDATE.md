# NeoZygisk late-load candidate — SM-A146U

**State:** candidate build workflow added; device installation intentionally gated.

## Evidence

- Installed provider: NeoZygisk v2.4 build 289, source commit `08080ef`.
- Installed tracer does not expose `stage`; installed module has no `late-load.sh`.
- The installed monitor process exists, but Sui supervisor waits for injection into current SystemServer PID 1532. The persisted Sui handoff marker predates the current boot.
- Upstream NeoZygisk commit `cc0bbba7c2e0215b0f3fe1fb27e2ee88ade9e688` includes `module/src/late-load.sh`, which dispatches `zygisk-ptrace64 stage late-load`. Upstream CI completed late-load workflow runs 393–396 successfully.
- Upstream CI build contract is `./gradlew zipRelease zipDebug`, Java 21, Android SDK, Rust nightly and cargo-ndk.

## Build

GitHub Actions workflow `.github/workflows/neozygisk-late-load-build.yml` builds the exact pinned upstream commit and uploads a 30-day artifact named `NeoZygisk-late-load-sm-a146u-candidate`. It verifies ZIP integrity, the late-load entrypoint, tracer and module metadata, and emits SHA-256 plus provenance.

This is an upstream-compatible candidate, not a custom Sui patch. Do not modify Sui unless the updated provider passes the injection gate but Sui still fails.

## Installation acceptance gates

1. Preserve the installed v2.4 module ZIP and record its SHA-256 before any replacement.
2. Download the Actions artifact; verify `SHA256SUMS` and provenance.
3. Inspect the candidate's `module.prop`, `late-load.sh`, tracer architecture and `managedFeatures`. Confirm it owns KernelSU `kernel_umount`; global KernelSU `kernel_umount` must remain disabled while NeoZygisk is active.
4. Stage through KernelSU Manager's supported module update mechanism. Do not manually copy over a live module directory and do not reboot as part of this build workflow.
5. After a separately planned activation/reboot window, verify current-boot monitor status, current Zygote/SystemServer injection, Sui Binder service and `rish -c id`. A successful build alone proves none of these runtime gates.

## Safety constraints

- No `zygisk-ptrace64 trace <pid>` experiment against Zygote. In the installed v2.4 source, failed injection can SIGKILL the target.
- No direct invocation of unsupported `stage` or `status` commands on v2.4.
- No Sui binary modification before testing the newer provider.
- No boot image, recovery, vendor, framework, or kernel modification.
- Preserve the existing module and rollback path. Do not reboot automatically.

## Current live checkpoint

Boot ID `c88374ad-3507-441b-a3d2-6781bd37913c`; SystemServer PID `1532`; SELinux Enforcing; KernelSU root available. Sui v13.5.4.3 build 619 and NeoZygisk v2.4 build 289 are installed. Current Sui Binder/rish service is **NOT_PROVEN**; the tested module-local rish path is not present at the guessed location, so acceptance must use the installed Sui documentation/actual binary path rather than assuming that path.


## CI validation refinement — 2026-12-24

The first pinned build completed successfully and produced `NeoZygisk-v2.4-301-cc0bbba-release.zip`; its post-build validation failed only because the ZIP stores module files at archive root, not under a directory wildcard. The upstream installer extracts `lib/arm64-v8a/libzygisk_ptrace.so` and renames it to `bin/zygisk-ptrace64` on-device. The corrected validator now checks the archive-root `late-load.sh`, arm64 daemon and ptrace library, and the installer's rename mapping. It does not mistake the pre-install archive layout for the installed module layout.


## NeoZygisk candidate build and staging — 2026-12-24 18:58 EST

- GitHub Actions run [#51689143851](https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51689143851) completed successfully: pinned upstream NeoZygisk commit `cc0bbba7c2e0215b0f3fe1fb27e2ee88ade9e688`, release/debug build, arm64 package-layout checks, late-load script check, and artifact upload all passed.
- Artifact ID: `17808914838`; outer artifact SHA-256: `18b79d7b74a197959cb079a2c61b42f43e97b6034f3df4eaf3d7259edeb945e0`.
- Inner install ZIP: `NeoZygisk-v2.4-301-cc0bbba-release.zip`; SHA-256: `35897810c6f221ca6a687dcc9aeea82c5e7a2782aae3b2a67d45e494a8de5011`.
- The package was downloaded to the device and both the outer artifact and inner ZIP were checksum-verified. KernelSU accepted the install command and placed the candidate in `/data/adb/modules_update/zygisksu`; registry reports `update=true`. The current active payload still reports tracer `v2.4-289-08080ef-release`, and its active directory lacks `late-load.sh`. The installer printed “Applying without a reboot”, but KernelSU did not complete hot activation; do not claim the candidate is active.
- Existing v2.4-289 active module backup SHA-256: `9ea73fd2fb9f3b4352b93658f062b4fda9932fc0c847dff2b6c91bedc2c1c3c3`.
- Candidate, Actions artifact, backup, checksum manifest, provenance and device-state record are preserved on external SD at `/storage/3639-6563/Broccoli/Kit4initA145g/NeoZygisk-candidates/2026-12-24`.
- Current boot ID remains `c88374ad-3507-441b-a3d2-6781bd37913c`; SystemServer PID remains `1532`; SELinux remains Enforcing. No reboot or framework restart was performed. Sui Binder/rish remains NOT_PROVEN; the supervisor still waits for current-SystemServer injection.


## Activation follow-through — 2026-12-24 19:08 EST

- KernelSU `ksud late-load` promoted the previously staged NeoZygisk v2.4-301 package from `modules_update/zygisksu` into the active `modules/zygisksu` directory. Registry changed to `update=false`; active tracer version verified as `NeoZygisk Tracer v2.4-301-cc0bbba-release`.
- KernelSU late-load reloaded its saved feature configuration and changed `kernel_umount` from the runtime value 0 back to persisted value 1. Corrected by setting `kernel_umount=0`, running `ksud feature save`, then `ksud feature load`; read-back verified disabled. Persisted `/data/adb/ksu/.feature_config` SHA-256: `9039e65533bdf00f2bd2f7ea831023be993bc2d78c49fd9529ece7745e792df5`. This prevents a later late-load from silently reapplying the previous saved value of 1.
- The prior v2.4-289 monitor survived module promotion with its executable and working directory deleted, still holding ptrace on init. Its own mapped executable was used for the supported `ctl exit`; this returned `command sent`, and `/proc/1/status` then showed `TracerPid: 0`.
- Running the new v2.4-301 `hotinstall.sh` then succeeded: it started the new monitor and reported `the new monitor is armed; zygote keeps the running injector until it restarts`. This avoids a full device reboot.
- Running the new `service.sh` stage under the KernelSU caller environment then returned `a zygote carries our library without hooks, which only a restart clears` and `restarting zygote`. The upstream release logic performs a userspace zygote stop/start asynchronously; it does not issue `reboot`. A follow-up runtime collection command was interrupted by that userspace restart and remains pending as of this note.
- **Still pending:** post-restart Zygote/SystemServer PIDs, Sui supervisor/Binder service, `rish` round-trip and UI allow/deny acceptance. No claim of successful Sui injection is made yet. The device kernel boot ID had not changed at the last completed checkpoint; check it again after the userspace restart settles.
