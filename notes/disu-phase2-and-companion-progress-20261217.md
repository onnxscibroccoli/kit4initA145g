# DISU Phase 2 and companion progress — 2026-12-17

## Status

Phase 1 remains complete. Phase 2 is not complete. This checkpoint adds the Android companion project and CI build pipeline, but deliberately does not expose root command execution.

## Device audit

- Galaxy A14 5G / Android 15.
- RDC Termux session runs as UID 10347, SELinux domain untrusted_app_27.
- Clang 21.1.8 is available.
- Java 21 is available.
- No local Gradle installation, Gradle cache, or Android SDK was found in Termux.
- Existing `dirtyinit`, `dirtyinit-stable-v2`, and `dexec-safe.sh` were inspected only and not modified.

## Architecture constraint

The existing DEXEC v2 path is verified for basic command argv and exit status, but does not provide a bidirectional stdin/stdout/stderr/PTY transport or environment/cwd forwarding. The DISU daemon also must run in the DirtyInit init context; the current Phase 1 daemon was tested only as the Termux app UID. These are hard Phase 2 gates.

A file-spool transport is not accepted as an interactive `su` substitute. The next implementation must either add a separately versioned DEXEC stream transport or a narrowly scoped privileged relay with explicit descriptor passing. It must preserve exec-context readback, clear stale context, avoid post-start retries, and propagate exit/signal status.

## Companion application

Added `companion/` native Android project:
- package: `com.onnxscibroccoli.disumanager`
- minSdk 26, targetSdk 35
- security warning displayed on launch
- daemon socket reachability probe
- no grant/revoke controls until authenticated policy-control protocol exists

GitHub Actions workflow: `.github/workflows/disu-android.yml`. It builds debug APK, runs lint, and uploads the APK artifact. The workflow itself must run on GitHub before an APK build can be called verified.

## CLI policy semantics

The requested CLI flexibility is supported as a design requirement:
- `disu-ctl grant --uid <uid> --ttl <seconds>`
- `disu-ctl deny --uid <uid>`
- `disu-ctl allow-all-cli --confirm`

The last command, once implemented, will grant broad authority only to the explicitly identified CLI principal, not all app UIDs. It must print a prominent warning and write a durable audit record. Default policy remains deny. There will be no implicit fail-open behavior.

## No device changes

No production socket was created, no root daemon was started, no PATH or namespace hook was installed, no `su` shim was installed, and no DNS/hosts/OverlayFS component was changed.


## 2026-12-17 device verification addendum

- Added `disu-ctl.c` protocol client and compiled it on-device with Clang 21.1.8 using `-Wall -Wextra -Werror`.
- CLI usage validation passed (exit 64 on missing/invalid invocation).
- Explicit allow-all confirmation validation passed (wrong confirmation rejected).
- Explicit allow-all warning path passed; connection to a nonexistent socket failed closed with exit 1 after printing the prominent warning.
- Binary SHA-256: `a032549c55d9570ac0605d28a5fa79785e6714a7a7b90656f3778cda8fe78044`.
- This does not verify daemon-side policy handling; the Phase 1 daemon has no CTL_RESP handler and no production socket was started.

## GitHub Actions first run

Workflow run 50213867370 failed during the `android-actions/setup-android@v3` step; Gradle/build/lint/artifact steps were skipped. The workflow is being amended to request Android 35 platform and build-tools explicitly. No APK artifact exists from this run.
