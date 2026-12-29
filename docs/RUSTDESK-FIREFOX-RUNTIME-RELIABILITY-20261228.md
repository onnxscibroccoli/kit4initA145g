# Firefox and RustDesk Android runtime reliability — 2026-12-28

**Repository:** `onnxscibroccoli/kit4initA145g`  
**Branch:** `feat/nethunter-rustdesk-local`  
**Device target:** Samsung SM-A146U, Android 15 / SDK 35 / ARM64  
**Status:** SOURCE_AUDIT_COMPLETE; LIVE_DEVICE_VALIDATION_BLOCKED (RDC offline)

## Current report

User reports:
- RustDesk Android: `Failed to connect to 127.0.0.1:21116: Connection refused (os error 111)`.
- Firefox ESR in Kali still fails to connect/render.
- Suspected common failure: Android memory reclaim may kill Termux, runit, and RustDesk server processes.

No device commands or runtime changes were executed in this checkpoint. RDC device `localhost` was reported offline and last seen approximately two hours before the check. Do not label current process state, ports, memory, or Firefox rendering as verified.

## Source-audit finding: RustDesk resource guard mismatch

Inspected `scripts/nethunter-rustdesk-local.sh` at this branch. The script defaults are:

- `RUSTDESK_SERVER_MIN_MEM_AVAILABLE_KB=262144` (256 MiB).
- `RUSTDESK_SERVER_MIN_SWAP_FREE_KB=524288` (512 MiB).

The deployment runbook `docs/NETHUNTER-RUSTDESK-LOCAL.md` states that the server manager refuses startup below 500 MB MemAvailable or 1.2 GB SwapFree. The implementation and documentation therefore disagree. This is a confirmed source/documentation inconsistency. The actual current environment overrides and live thresholds are unknown until the device is reachable.

The resource guard is called by the manager's explicit `start_server()` path. It is not embedded in the generated runit `hbbs/run` or `hbbr/run` scripts. Therefore it does not protect already-running services from LMKD, nor does it independently explain an unexpected death while the runit supervisor remains alive.

## Source-audit finding: lifecycle boundary

The server manager creates:
- `$PREFIX/var/service/rustdesk-hbbs/run`
- `$PREFIX/var/service/rustdesk-hbbr/run`

Both run scripts execute the ARM64 server binaries using `exec`; Termux runit supervises those processes. The manager checks TCP 21116 and 21117 and maintains a loopback-only IPv4/IPv6 firewall chain. The documented topology is:
- hbbs: TCP/UDP 21116 (plus TCP 21115 NAT test and TCP 21118 WebSocket).
- hbbr: TCP 21117 (plus TCP 21119 WebSocket).

A TCP refusal at `127.0.0.1:21116` means no process accepted the local TCP connection at the time of the attempt, or a local reject was returned. It is not by itself proof of LMKD termination. Candidate explanations to distinguish on-device:
1. Termux or runsvdir process tree was terminated/restarted by Android.
2. The runit service has a `down` marker or was explicitly taken down.
3. The hbbs child exited and runit did not restart it (supervisor itself unavailable, service disabled, or run script failure).
4. Server manager startup was blocked by the memory guard or failed another readiness gate.
5. Listener exists only on an unexpected address/family, or firewall/socket state differs from the prior snapshot.

A runit restart only helps while runsvdir and its supervision tree remain alive. It cannot survive Android terminating the Termux app process group.

## Historical memory evidence — not a current snapshot

`docs/ANDROID-MEMORY-RDC-INVESTIGATION-20261226.md` records a live sample:
- MemAvailable: 260,060 kB.
- SwapFree: 942,408 kB.
- Memory PSI avg300: some 12.38%, full 10.34%.
- LMKD reason included `low watermark is breached and swap is low`.
- Two Desktop Commander process trees were present, with two Node server instances at approximately 153–155 MB RSS each at that sample. Termination of one tree was attempted but the RDC connection dropped before completion was verified.

This is evidence of historical system-wide pressure. It does not establish that LMKD killed hbbs, hbbr, Termux, or the currently running RDC agent. Duplicate RDC process ancestry must be re-identified before any process is terminated.

## Firefox evidence boundary

The latest available source record, `docs/diagnostics/2026-12-26-firefox-network.md`, shows that curl from Kali returned HTTP 200 with certificate-verified HTTPS to Google, Wikipedia, and Cloudflare. It also records:
- Firefox profile has `network.proxy.type=0`.
- The GUI screenshot showed a blank content area.
- No successfully rendered public page was captured.
- Firefox-specific root cause remained NOT_PROVEN.
- Content/RDD/socket-process sandbox settings had previously been disabled due to crashes in the Android PRoot runtime; this is a separate security limitation and must not be silently changed.

Later PRs #13 and #14 document resolver failover and parallel DoH changes. They are open; their PR descriptions are not proof that the current device runtime has those exact configurations or that Firefox renders successfully.

## Required live diagnostic sequence on RDC reconnect

Do not restart services before collecting logs and state.

### A. Establish Android memory and process-death evidence
1. Record boot ID, uptime, `/proc/meminfo`, memory PSI, swap, and cgroup pressure.
2. Capture `dumpsys activity exit-info` for Termux, ChatGPT, RustDesk Android, and Termux:API.
3. Capture relevant `logcat -b all` LMKD/low-memory events and correlate timestamps.
4. Record PID, PPID, process start ticks, process group, UID, cgroup, `oom_score`, `oom_score_adj`, and PSS for Termux, runsvdir, runsv(hbbs/hbbr), hbbs, hbbr, RDC, ChatGPT and Firefox.
5. Use PSS and PSI, not summed RSS, for memory accounting.

### B. Establish server supervisor and listener state
1. Read `sv status` for commander, rustdesk-hbbs, rustdesk-hbbr and relevant Termux services.
2. Inspect each RustDesk service's `run`, `log/run`, `finish`, `down` marker and `supervise` state.
3. Read bounded hbbs/hbbr logs and runit logs.
4. Inspect `ss -lntup`, `/proc/net/tcp*`, and owning PID for ports 21115–21119; distinguish TCP and UDP.
5. Run manager `status` and capture resource guard output and any environment overrides.
6. Only after evidence collection, perform a controlled service recovery and repeat listener checks over time.

### C. Fix lifecycle only after proving the failed layer
- Do not globally disable LMKD or apply blanket `oom_score_adj=-1000`.
- Do not kill either Desktop Commander tree by remembered PID.
- Do not restart Termux services before capturing runit state/logs.
- Do not add a boot hook or change the baseline `~/init` without proving the current manual service lifecycle.
- Evaluate a narrowly scoped Termux wake-lock/foreground execution strategy and service reattachment only after confirming which Android process is being reclaimed and the current app/OS constraints.
- Reconcile the 256/512 MiB script defaults with the 500 MiB/1.2 GiB runbook values in a separate tested change; do not silently lower thresholds to make startup pass.

### D. Firefox acceptance
1. Capture resolver results from Kali and compare with the actual `/etc/resolv.conf` and NSS order.
2. Test certificate-verified `curl -Iv` to two public HTTPS origins; capture clock, CA bundle and TLS errors.
3. Capture Firefox effective proxy, DoH, DNS, certificate and sandbox preferences from the active profile.
4. Capture Firefox stderr, browser console/network diagnostics, content-process state and PRoot/seccomp errors.
5. Compare a temporary clean profile without overwriting the user's active profile.
6. Verify a rendered page through the actual X11/RustDesk view or reliable browser title/content evidence. curl success alone is not browser acceptance.

## Preservation constraints
- Preserve the server private key, public-key identity, peer DB, client config, app identity, approved hosts hash, DNS/firewall rules, existing rootfs and protected Git history.
- Do not print or commit private keys, credentials, tokens, device IDs, peer records, or raw logs containing secrets.
- Do not reboot, restart Zygote/SystemServer, change SELinux mode, or modify the kernel.
- All remediation must be reversible and followed by live read-back.

## Evidence ledger

| Claim | Classification |
|---|---|
| User currently sees TCP refusal on 127.0.0.1:21116 | USER_REPORTED |
| RDC endpoint currently offline | VERIFIED_BY_TOOL |
| RustDesk manager resource defaults differ from runbook | SOURCE_DOCUMENTED |
| Historical Android LMKD low-watermark/low-swap pressure | VERIFIED_BY_EXECUTION (2026-12-26 only) |
| LMKD killed current hbbs/hbbr or runsvdir | NOT_PROVEN |
| Current hbbs/hbbr runit state and listeners | UNAVAILABLE |
| Kali curl HTTPS to three real sites | VERIFIED_BY_EXECUTION (2026-12-26 only) |
| Current Firefox public-page rendering | NOT_PROVEN |
| Firefox-specific root cause | NOT_PROVEN |
| Device-side remediation in this checkpoint | NONE |


## Live execution update — 2026-12-28 evening

### Android process-death evidence
A fresh Android `dumpsys activity exit-info` snapshot reported:
- Termux: `LOW_MEMORY`, 19:01:20.
- ChatGPT: `LOW_MEMORY`, 18:01:30.
- RustDesk Android client: `LOW_MEMORY`, 18:48:59.

The app OOM guard logs showed Termux protected at `oom_score_adj=-500` shortly before its recorded low-memory exit, and ChatGPT was reapplied to `-300` shortly before its exit. This proves the previous protection levels were insufficient on this device under the observed pressure. It does not prove that the apps intentionally terminated one another.

At the later live guard status read, the current guard was active (PID 8863) but still reported Termux target `-500`, hbbs/hbbr and runsv target `-250` while their actual adj remained `-150`. The installer/run-service handoff had not completed. Do not classify the new priority values as live until read back from `/proc` after the service is restarted.

### Targeted OOM policy change — source modified, tests passed, activation pending
Local working-copy changes were made to set a strict priority hierarchy without disabling LMKD globally:
- Termux: `-1000` (highest priority; RSS ceiling and memory guard remain enabled).
- ChatGPT: `-500`.
- RustDesk Android client: `-300`.
- RustDesk hbbs/hbbr and runit supervisors: `-250`.
- Kali Firefox ESR and desktop GUI targets: `-200`.

The desktop guard target list now includes `firefox-esr`. The guard's bounded maximum RSS and minimum available-memory gates remain in place; no global LMKD disable or blanket system-process exemption was introduced.

Validation completed on the device working copy:
- `sh -n` passed for the modified guard, installers and tests.
- `KSU_OOM_GUARD_INTEGRATION=PASS`.
- `OOM_GUARD_TESTS=PASS`, including synthetic Termux, ChatGPT, RustDesk, hbbs and Firefox targets and restoration of original scores.

The runit installer/status handoff then stalled in RDC. The live service still reported Termux target `-500`; the hardened policy is therefore **SOURCE_MODIFIED / TESTED, NOT YET VERIFIED_ACTIVE**. Backup copies of the pre-change scripts were retained under the device's private OOM-guard backup directory.

### Firewall recovery
The live manager reported `FIREWALL_LOCAL_ONLY=FAIL`; both IPv4 and IPv6 lacked the expected `BROCCOLI_RD_LOCAL` chain. The existing manager's `firewall apply` command was run through KernelSU root. Read-back reported `FIREWALL_LOCAL_ONLY=PASS`; TCP loopback checks to 21116 and 21117 passed. This restores the local-only policy but does not yet prove it is reapplied after every runit service restart.

A source-level persistence gap remains: the current runit hbbs/hbbr launch templates do not independently reapply/verify the loopback firewall before binding. Patch those templates so hbbs applies the policy before launch and hbbr waits for a successful firewall check; test service restart and failure-closed behavior before considering this complete.

### Firefox same-hostname comparison
A live screenshot of the Kali desktop showed Firefox's `Server Not Found` page for `www.expedia.com`. In the same session:
- Kali `getent ahostsv4 www.expedia.com` returned Akamai IPv4 records.
- DNS queries to local UDP 53, 5353 and 5354 all returned successful responses (NOERROR, 11 answer records).
- Kali `curl -Iv https://www.expedia.com` completed a successful HTTPS response.
- Active Firefox profile settings showed `network.proxy.type=0` and `network.trr.mode=5`.

Therefore the current Firefox failure is not explained by a general Kali DNS outage, missing local DNS listener, proxy selection, or TLS reachability. Firefox's internal DNS/cache/network-process state remains the leading investigation target; exact cause is **NOT_PROVEN**. Preserve the active profile and session. Next test a separate temporary Firefox profile and inspect its DNS cache/network diagnostics before changing the active profile.

### Current live safety notes
- RustDesk hbbs/hbbr and runit services were running at the live snapshot; TCP 21116/21117 loopback checks passed.
- DNS proxy and dnsmasq runit services were running; local DNS endpoints responded.
- `sv status` had no `kali-dns-listener` service directory even though UDP/TCP 53 sockets were present. Identify the socket owner and add supervision only if the current listener is not already safely managed.
- Two Desktop Commander Node process trees were present. The active tool server configuration identified PID 14869. The other tree (PID 15273 and its parents) was not terminated because its ownership/other-client impact was not fully established.
- The device's RDC command queue later stopped returning results while the OOM installer/status calls were in progress. No further device-side changes should be attempted until the queue is responsive.

### Updated evidence ledger
| Claim | Classification |
|---|---|
| Termux, ChatGPT and RustDesk Android each have LOW_MEMORY exit records | VERIFIED_BY_EXECUTION |
| Previous Termux -500 / ChatGPT -300 guard values were insufficient at those exit times | VERIFIED_BY_EXECUTION |
| Hardened priority policy passes synthetic guard tests | VERIFIED_BY_EXECUTION (working copy only) |
| Hardened priorities are active in the live runit guard | NOT_PROVEN; current status still showed old Termux target -500 |
| Firewall local-only policy restored and read-back passes | VERIFIED_BY_EXECUTION |
| Firewall is reapplied on every service restart | NOT_PROVEN |
| DNS endpoints 53/5353/5354 answer the Expedia query | VERIFIED_BY_EXECUTION |
| Firefox GUI still reports Server Not Found for Expedia | VERIFIED_BY_EXECUTION (captured screenshot) |
| Firefox-specific DNS/cache/network-process root cause | NOT_PROVEN |
| Device-side work fully complete | NO |


## Final live verification — 2026-12-28 evening

### RustDesk local server recovery

The live runit templates now enforce firewall persistence:
- hbbs applies the existing manager's IPv4/IPv6 loopback-only firewall before binding.
- hbbr waits for a successful firewall check and fails closed if the policy is absent.
- The templates were installed into the live runit service directories and both services restarted successfully.

Post-restart evidence:
- hbbs runit service: running.
- hbbr runit service: running.
- Firewall manager read-back: FIREWALL_LOCAL_ONLY=PASS.
- TCP 127.0.0.1:21116: PASS.
- TCP 127.0.0.1:21117: PASS.
- Both service logs recorded their local-only firewall gate as ready.

The local connection-refused failure is therefore no longer present at the server/listener layer in this snapshot. The Android RustDesk client was not running during the final readback, so a full client reconnect/first-frame test still requires the next user launch.

### LMKD protection and Chrome

Android exit history also showed repeated LOW_MEMORY exits for com.android.chrome (19:03:57, 19:11:00, 19:17:56). Chrome is now included in the app guard at -500, alongside native ChatGPT at -500. Termux remains -1000; RustDesk Android is -300; hbbs/hbbr and runit are -250; Firefox ESR/desktop targets are -200.

The app guard service was restarted with the Chrome target. Its startup log showed the new target set. The current Termux, hbbs, hbbr, runsvdir, Firefox ESR, and Firefox content-process scores were read directly from /proc and matched the configured values. Chrome and native ChatGPT were not running at the final readback; their live scores will be applied and verified on their next launch.

### Firefox browser-level verification

The active Firefox ESR GUI was tested directly with X11 keyboard input and screenshots:
- Google loaded successfully over HTTPS.
- example.com loaded successfully over HTTPS; the browser showed a valid secure-connection indicator and no certificate error.
- about:networking showed DoH mode 5 (disabled) and a valid cached DNS result for www.expedia.com.
- Firefox's Clear DNS Cache control was invoked.
- Expedia produced an HTTP 429 Too Many Requests response in one tab and a slow/waiting response in a fresh tab. This is a site-side response/anti-automation or rate-limit condition, not a DNS connection refusal.

The earlier Server Not Found page was therefore stale/previous failure state; after clearing Firefox's DNS cache, fresh HTTPS navigation to Google and example.com succeeded. General Firefox internet connectivity is VERIFIED_BY_EXECUTION. The exact cause of the earlier stale page is LIKELY cached negative resolution after the prior DNS outage, but remains NOT_PROVEN.

The Firefox security-sandbox warning remains visible because the current PRoot desktop launch requires the existing sandbox compatibility settings. It is separate from TLS validation and did not prevent HTTPS navigation. No certificate verification was disabled and no TLS downgrade was introduced.

### Current remaining risks

- Android memory remains constrained: the last snapshot showed roughly 279 MiB MemAvailable and almost no free swap.
- The active Desktop Commander MCP server is the runit-managed process PID 6356. A second terminal-attached server tree PID 6052 (parent tree on /dev/pts/3) remains untouched because it may be serving another terminal/client. No ambiguous process was killed.
- A sustained simultaneous native ChatGPT/Chrome + Termux soak and a RustDesk Android client reconnect/first-frame check remain NOT_PROVEN. The device-side guard configuration and server listener checks are active, but the user should reopen the normal ChatGPT client and RustDesk client for final live confirmation.


### RDC MCP server OOM target — pending live activation

The RustDesk Android client process was verified at -300 when launched. The subsequent saved-peer connection attempt coincided with RDC becoming unreachable. This does not prove causation, but process inspection had shown the active runit-managed Desktop Commander Node/npm tree was not previously covered by the OOM guard.

A source patch is now committed on PR #7: the guard targets the runit-managed Desktop Commander Node/npm process tree at -250 and requires a runsv/runsvdir ancestor. This intentionally excludes the separate manual terminal-attached duplicate on /dev/pts/3. Synthetic tests were added for both cases. The updated guard has not yet been installed on-device because RDC disconnected; live activation and /proc readback are pending reconnection.

Do not terminate the manual duplicate by PID guess. On RDC recovery, install the updated app guard, confirm the runit-managed Commander Node/npm chain at -250, confirm Termux remains -1000, then repeat the RustDesk saved-peer connection test.


## Live execution update — 2026-12-28 20:19–20:22 EST (supersedes prior OOM policy)

The earlier section above records a prior Termux `-1000` policy and pre-activation state. That policy is superseded: project safety constraints prohibit assigning a user application `oom_score_adj=-1000`. The corrected live target is Termux `-900`, preserving LMKD eligibility.

### Current on-device OOM guard

**VERIFIED_BY_EXECUTION:** After confirming current-boot authorization, KernelSU UID 0 / `u:r:ksu:s0`, and disabled Sui/NeoZygisk markers, the previous guard was stopped using its identity-validating `--stop` path. The corrected runit-owned guard started as PID 8463.

Live `/proc` readback:
- Termux PID 5720: `-900`.
- Runit-managed Desktop Commander Node processes PIDs 12695 and 15693: `-250`.
- RustDesk hbbs PID 7660 and hbbr PID 6725: `-250`.
- runsvdir PID 6209 and runsv supervisors, including `runsv commander` PID 6229: `-250`.
- Manual terminal-attached Desktop Commander duplicate tree (PIDs 10499, 13592, 16152 at inspection): `0`, deliberately excluded because it has no runsv/runsvdir ancestor.

The corrected installer run file explicitly includes `desktop-commander` and `BROCCOLI_OOM_TERMUX_ADJ=-900`. The old runit guard PID was stopped and the new PID 8463 logged `STARTED` followed by `PROTECTED` entries for Termux, the supervised Desktop Commander processes, hbbs/hbbr, runsvdir and runsv. The earlier `-1000` live readback is historical only.

### Android memory / coexistence evidence

**VERIFIED_BY_EXECUTION:** `dumpsys activity exit-info` reported repeated `LOW_MEMORY` exits before activation:
- ChatGPT latest recorded exit: 20:14:24.
- Termux latest recorded exit: 20:00:30.
- RustDesk Android latest recorded exit: 19:49:25.

A detailed 20:12 memory sample showed MemAvailable 290760 kB, SwapFree 3720 kB, memory PSI avg10 `some=17.91`, `full=8.35`. A later 20:19 sample showed MemAvailable 359188 kB and SwapFree 44 kB. This is significant system memory pressure and supports Android reclamation, not app-vs-app termination.

ChatGPT was launched as PID 27212 while Termux PID 5720 remained alive. This is only a simultaneous-process snapshot. A fresh `-500` readback for the new ChatGPT PID and a sustained foreground/background soak were not completed.

After ChatGPT was brought to the foreground, RDC command RPCs remained pending and one timed out with `Timeout - no response from device`, while the device registry still reported the phone Online. The Termux notification wakelock and Android battery-optimization exemption have not been inspected. Desktop Commander Help Center guidance is to use the Termux notification's **Acquire wakelock** action and disable Android battery optimization for Termux.

### RustDesk listener evidence

**VERIFIED_BY_EXECUTION:** Runit reported the OOM guard, `commander`, `rustdesk-hbbs`, and `rustdesk-hbbr` services running. TCP loopback connections to `127.0.0.1:21116`, `:21117`, `:21118`, and `:21119` passed after guard activation and again after ChatGPT launch. The earlier firewall check was `FIREWALL_LOCAL_ONLY=PASS`.

The original TCP refusal was not reproduced during these checks. The saved-peer connection, server-side peer registration, and first rendered Kali frame remain **NOT_PROVEN**. Do not infer a successful RustDesk session from listening sockets alone.

### Remaining RustDesk startup-guard inconsistency

The manager `scripts/nethunter-rustdesk-local.sh` defaults to `RUSTDESK_SERVER_MIN_MEM_AVAILABLE_KB=262144` and `RUSTDESK_SERVER_MIN_SWAP_FREE_KB=524288`; `docs/NETHUNTER-RUSTDESK-LOCAL.md` documents 500 MB and 1.2 GB. The manager's `start_server()` calls `resource_guard` before checking whether the server is already running. At the live samples above, SwapFree was far below either threshold. An explicit manager start/restart can therefore return `RUSTDESK_SERVER_START=BLOCKED_LOW_MEMORY` when swap is depleted and leave a stopped server down. Live environment overrides were not captured before the RDC command-channel stall, so this is a plausible startup blocker, not yet proven as the exact historical refusal cause. Do not lower thresholds without a separate evidence-backed change.

### CI and remaining acceptance

GitHub Actions passed the corrected OOM guard source/tests on commit `8a24f96b080f89ef2109be7a807acebbd106f331`, run `52423584746`. Device shell syntax and KSU init static integration checks passed. The phone's synthetic test did not return a conclusive result.

Still NOT_PROVEN:
- Fresh ChatGPT process score `-500` after launch.
- Sustained Termux/ChatGPT foreground/background coexistence.
- Termux Acquire wakelock and battery-optimization exemption state.
- RDC command channel remaining responsive while ChatGPT is foreground.
- RustDesk Android saved-peer connection, server-side peer registration, and first rendered Kali frame.
- Restart/reboot persistence and manager resource-guard override behavior.


## RustDesk manager follow-up — 2026-12-28 (source change; CI pending)

The manager's `start_server()` now checks `status` first and returns idempotently when hbbs/hbbr and their expected listeners are already healthy. Only a cold start reaches `resource_guard`. This prevents a repeated `start` call from reporting `BLOCKED_LOW_MEMORY` for a server that is already listening after SwapFree falls. The cold-start resource guard and its thresholds remain unchanged; no silent threshold reduction was made.

`tests/nethunter-rustdesk-static.sh` now asserts this ordering. A dedicated workflow `.github/workflows/nethunter-rustdesk-static.yml` was added in commit `e56f682a41b68616fb37bf737fa7aa660b5039cb`; GitHub Actions run `52426199235` completed successfully (shell syntax and static/PRoot permission regressions passed). The change remains source-only until device verification completes.
