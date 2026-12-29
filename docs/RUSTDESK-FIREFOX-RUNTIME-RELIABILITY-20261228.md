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
