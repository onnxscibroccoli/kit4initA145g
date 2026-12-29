# Android app and service OOM guard — 2026-12-28

## Executive status

**VERIFIED_BY_EXECUTION:** Android Low Memory Killer (LMKD) terminated Termux, the native ChatGPT app, Chrome, and the RustDesk Android client. The evidence supports system memory reclamation, not one application intentionally killing another.

**VERIFIED_BY_EXECUTION (prior revision):** A bounded, runit-supervised priority policy was active on the device; the previous live readback showed Termux at `-1000`. That user-app exemption is superseded. **SOURCE_MODIFIED:** the corrected source now targets Termux at `-900`, retains the RSS ceiling, and leaves LMKD enabled. CI and device activation of this corrected revision are pending.

**NOT_PROVEN:** No long-duration simultaneous native ChatGPT/Termux soak has been completed. The app targets are configured and tested; ChatGPT/Chrome were not running at the final /proc readback.

## Observed failure evidence

Android dumpsys activity exit-info recorded LOW_MEMORY exits for:

| Package | Recorded local time |
|---|---:|
| com.termux | 19:01:20 |
| com.openai.chatgpt | 18:01:30 |
| com.android.chrome | 19:03:57, 19:11:00, 19:17:56 |
| com.carriez.flutter_hbb | 18:48:59 |

The previous guard values were insufficient: Termux was observed at oom_score_adj=-500 near its low-memory exit; ChatGPT had been reapplied to -300. Chrome had repeated low-memory exits and was not previously in the target set.

## Target priority policy (corrected source; activation pending)

| Target | oom_score_adj | Reason |
|---|---:|---|
| Termux (com.termux) | **-900** | Highest user-app priority while retaining LMKD eligibility |
| ChatGPT (com.openai.chatgpt) | -500 | Preserve native ChatGPT |
| Chrome (com.android.chrome) | -500 | Preserve ChatGPT web sessions in Chrome |
| RustDesk Android (com.carriez.flutter_hbb) | -300 | Preserve local RustDesk controller |
| RustDesk hbbs/hbbr | -250 | Preserve local rendezvous and relay |
| runit-managed Desktop Commander Node/npm tree | -250 | Preserve the active RDC MCP server and supervised launcher |
| runsvdir/runsv | -250 | Preserve service supervision |
| Kali Firefox ESR and desktop targets | -200 | Preserve the active browser/desktop |

The corrected source runs the application guard every two seconds. Termux is the explicit exception to the available-memory and swap gates: it remains at -900 when those gates fail, provided its RSS stays within the configured per-process ceiling. Termux is not exempt from the RSS ceiling. All secondary targets are protected only while:
- MemAvailable is at least 65536 kB;
- the configured RSS ceiling is not exceeded (786432 kB per target process);
- process identity, boot ID, UID, start time, and comm still match.

Secondary-target original scores are restored when resource gates fail or a process identity changes. Termux's original score is restored when the guard stops or its process identity changes. The guard does not disable LMKD globally and does not exempt all system processes.

## Installation and authorization

- The guard is installed as a runit service.
- It is started only after manual KernelSU root verification and the current-boot authorization gate in scripts/ksu-services-init.sh.
- No Termux:Boot receiver, automatic root reattachment, or reboot-time root bypass is introduced.
- The desktop guard separately protects Firefox ESR and the Kali desktop.

## Tests

The previous revision passed device working-copy checks:
- Shell syntax checks for the guard, installers, and test scripts.
- KSU_OOM_GUARD_INTEGRATION=PASS.
- OOM_GUARD_TESTS=PASS, including synthetic Termux, ChatGPT, Chrome, RustDesk, hbbs, and Firefox targets, original-score restoration, stale PID reuse, and RSS ceiling behavior.

The corrected `-900` revision updates the synthetic tests to verify Termux remains protected below the memory gate while under its RSS ceiling, and that Termux and secondary ChatGPT protection are withheld when their RSS exceeds the ceiling. These updated tests have not yet been executed in CI or on-device.

## Historical live readback (superseded Termux priority)

At the final live device snapshot:

| Process | PID | Observed score |
|---|---:|---:|
| Termux | 27759 | -1000 (historical readback under the superseded policy) |
| RustDesk hbbs | 21604 | -250 |
| RustDesk hbbr | 21242 | -250 |
| runsvdir | 28383 | -250 |
| Firefox ESR | 21837 | -200 |
| Firefox content process | 22676 | -200 |

The app guard was restarted after an older guard process remained stuck after TERM. The new runit-owned guard PID was 12152; its startup log included the Chrome target. These `/proc/PID/oom_score_adj` values belong to the prior revision; the Termux `-1000` value is superseded and must not be reactivated. The corrected `-900` target still requires a fresh device readback.

Chrome and the native ChatGPT package were not running during the final readback, so their live score application remains pending the next launch. Their target configuration and synthetic tests pass.

## Remaining operational caveats

- OOM scores are kernel/Android scheduling inputs, not a guarantee against all forms of process termination. Android may still reclaim processes during critical memory exhaustion.
- The final memory snapshot showed approximately 279 MiB available and almost no free swap. Memory pressure remains material.
- Two Desktop Commander server trees were present. The runit-managed active MCP server was PID 6356. A second terminal-attached tree (PID 6052 and parent processes on /dev/pts/3) was left untouched because it may belong to another active terminal/client session.
- A live simultaneous ChatGPT/Chrome + Termux foreground/background soak is still required after corrected source activation. Confirm both apps remain alive and their effective scores stay at -500/-900 after the user opens the preferred ChatGPT client.

## Safety

Do not disable LMKD, alter kernel memory policy globally, assign a user app `-1000`, kill unrelated Android services, or force-stop the secondary Desktop Commander terminal tree without establishing its ownership. Keep Termux at -900 (highest user-app priority while retaining LMKD eligibility); keep ChatGPT/Chrome one tier below it.


## Additional RDC process finding — 2026-12-28

The RustDesk Android client was launched and the live guard applied -300 to its process (PID 28592). After the saved-peer connection attempt, the RDC device connection stopped responding. The server-side ports had passed immediately before this attempt, but the subsequent RDC disconnect is not yet causally attributed.

A separate process inspection had shown:
- The active runit-managed Desktop Commander MCP server was PID 6356, with its Node/npm startup chain under the commander runsv service.
- A second manual Desktop Commander tree (PID 6052 and parent shell on /dev/pts/3) was attached to a terminal and was left untouched because it may serve another client.
- The runit-managed Desktop Commander process was not previously in the OOM target list.

A source update now adds desktop-commander at -250, but only when the Node/npm process has a runsv or runsvdir ancestor. This deliberately excludes the manual terminal-attached duplicate. The synthetic test covers both cases: the supervised server and npm wrapper must receive -250; the manual duplicate must remain unchanged.

**PROPOSED / TESTED_IN_SOURCE:** Desktop Commander target and runit-ancestry filter are committed to this branch. Device installation and live /proc verification are pending RDC reconnection. Do not treat this target as active on the device until the service run file is updated and the guard startup log confirms it.


## CI validation of Desktop Commander matcher

GitHub Actions workflow “Android OOM guard static and synthetic tests” completed successfully on 2026-12-28/29 (run #5, commit 21748c4). It passed:
- Shell syntax checks.
- KSU init integration assertions.
- Synthetic process/OOM-score tests, including runit-managed Desktop Commander Node/npm protection and exclusion of the manual terminal-attached duplicate.

This validates the source/test implementation. It does not replace the pending device-side activation and live /proc readback.


## On-device activation — 2026-12-28 20:19–20:21 EST

**VERIFIED_BY_EXECUTION:** The corrected app guard was installed on the SM-A146U after confirming the current boot authorization marker matched the kernel boot ID, KernelSU returned UID 0 in `u:r:ksu:s0`, and the Sui/NeoZygisk module disable markers remained present. The prior runit-owned guard was stopped through its identity-validating `--stop` path; the new runit-owned guard started as PID 8463. The installer and runit service now use Termux `-900` and include the runit-managed `desktop-commander` matcher.

**VERIFIED_BY_EXECUTION:** Live `/proc` readback after activation:
- Termux PID 5720: `oom_score_adj=-900`.
- Supervised Desktop Commander Node processes PID 12695 and PID 15693: `-250`.
- Manual terminal-attached duplicate Node tree (PIDs 10499, 13592, 16152 at inspection): `0`; intentionally excluded because it has no runsv/runsvdir ancestor.
- RustDesk server hbbs PID 7660 and hbbr PID 6725: `-250`.
- runsvdir PID 6209 and runsv supervisors, including `runsv commander` PID 6229: `-250`.
- Runit reports `broccoli-app-oom-guard`, `commander`, `rustdesk-hbbs`, and `rustdesk-hbbr` running.

**VERIFIED_BY_EXECUTION:** TCP loopback connections to `127.0.0.1:21116`, `:21117`, `:21118`, and `:21119` passed after the corrected guard activation and again after launching ChatGPT. The earlier firewall check reported `FIREWALL_LOCAL_ONLY=PASS`. The previous `Connection refused` was not reproduced during these checks; a saved-peer connection and first-frame test in the RustDesk Android UI are still required.

**VERIFIED_BY_EXECUTION:** Android `dumpsys activity exit-info` showed repeated `LOW_MEMORY` exits before this activation: ChatGPT through 20:14:24, Termux through 20:00:30, and RustDesk Android through 19:49:25. This supports Android memory reclamation rather than either app intentionally terminating the other. After activation, ChatGPT was launched as PID 27212 while Termux PID 5720 remained alive. This is a simultaneous-process snapshot, not a completed foreground/background soak. The new ChatGPT PID's effective OOM score was not read back before the RDC command channel stalled again.

**BLOCKED / NOT_PROVEN:** After ChatGPT was brought to the foreground, two RDC command RPCs remained pending while the device registry continued to report the phone Online (heartbeat age approximately one minute). The Termux/ChatGPT coexistence soak, the fresh ChatGPT `-500` readback, and RustDesk saved-peer reconnect remain unverified. Desktop Commander Help Center guidance says Android may stop Termux in the background; Termux's notification **Acquire wakelock** and Android battery-optimization exemption must be checked. Their current live state has not been verified. The official Android connection guide documents these exact steps: https://desktopcommander.app/help/devices/connect-android-phone.

**VERIFIED_BY_EXECUTION:** Latest GitHub Actions run for corrected branch head `8a24f96b080f89ef2109be7a807acebbd106f331` passed (run `52423584746`). Device shell syntax and KSU init static integration checks passed. The synthetic test on the phone did not return a conclusive result; CI success is not represented as an on-device synthetic-test pass.


## Background reliability follow-up — source added, deployment pending

After ChatGPT was brought to the foreground, the RDC device heartbeat remained Online but remote command RPCs stalled and timed out. The Help Center identifies Termux background sleep/battery management as a likely additional layer beyond LMKD.

The source branch now includes:
- `com.termux.api` in the OOM target list at `-250`, because Termux:API provides the `termux-wake-lock` / `termux-wake-unlock` interface.
- One `ps -A -o pid,args` snapshot per OOM scan and per status query, rather than one full process-list scan per package. This reduces repeated Android process enumeration.
- A safer OOM-guard installer handoff: on run-file changes, it requests runit down, invokes the guard's boot/starttime-validated `--stop`, waits for both runit-down and guard-inactive states, and refuses to replace the live run script if shutdown does not complete.
- A non-root `broccoli-runtime-wakelock` runit service. It acquires a partial CPU wakelock using Termux:API, holds it while the runit service is active, and releases it on stop. The manual `~/init` path installs/starts it when the Termux:API commands exist; failure is non-fatal. It does not add a Termux:Boot hook, perform root reattachment, disable LMKD, or change Android battery-optimization settings.

These changes are **SOURCE_MODIFIED / CI VERIFIED_BY_EXECUTION** on commit `ecc2752eb24ce3f0013f6f062ea16d53226ab958`, GitHub Actions run `52425993758` (success). CI passed shell syntax, KSU init integration assertions, synthetic process/OOM-score tests (including one process snapshot per scan/status and Termux:API `-250`), and the wakelock acquire/release test. They have **not** been deployed to the phone because the RDC command channel is still timing out while the device registry reports Online. The previously verified live guard (Termux `-900`, supervised Desktop Commander/hbbs/hbbr/runit `-250`) remains the last confirmed on-device state. Termux:API `-250`, the wakelock service, and battery-optimization exemption are NOT_PROVEN live. A partial wakelock can increase battery use; stop it with `sv down "$PREFIX/var/service/broccoli-runtime-wakelock"` if needed.
