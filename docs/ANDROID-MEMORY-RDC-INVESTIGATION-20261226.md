# Android memory pressure, duplicate RDC daemons, and RustDesk acceptance — 2026-12-26

**Repository:** `onnxscibroccoli/kit4initA145g`  
**Branch:** `feat/nethunter-rustdesk-local`  
**Device:** Samsung SM-A146U, Android 15 / SDK 35, ARM64  
**Collection window:** 2026-12-26 09:28–09:30 EST (14:28–14:30 UTC)  
**Evidence:** live RDC commands on device `localhost`; GitHub source inspection; prior same-device RDC tool history.  
**Status:** live root access verified; duplicate Desktop Commander process trees observed; one tree termination attempted but RDC disconnected before the result could be verified. Do not claim the redundant tree was removed.

## Executive findings

1. **KernelSU root access is currently available.** A live command returned `uid=0(root) gid=0(root) context=u:r:ksu:s0`. This supersedes the 2026-12-24 post-boot snapshot that reported Termux root unavailable and Shizuku rish UID 2000.
2. **Android memory pressure is real and independently confirmed by LMKD.** At collection, `MemAvailable=260060 kB`, `SwapFree=942408 kB`, against a device total of approximately 3.69 GB RAM and 3.15 GB swap. Memory PSI 5-minute averages were `some=12.38%` and `full=10.34%`; CPU PSI 5-minute average was 15.96%.
3. **Two Desktop Commander process trees were running concurrently.** One was supervised by Termux runit's `commander` service; another was a separately launched child of a Termux login shell. Their concurrent existence is verified. The aggregate RSS from the initial `ps` snapshot was approximately 503 MB across six npm/Node processes, but this is summed RSS, not unique physical memory (shared pages may be counted more than once). A subsequent `/proc/<pid>/status` snapshot showed lower RSS and substantial swapped memory.
4. **LMKD was reclaiming ordinary cached/background apps.** Logs explicitly state that the low watermark was breached and swap was low. The sample shows Samsung and Google background processes being reclaimed; it does not establish that ChatGPT or Termux was killed during this exact collection window.
5. **RustDesk Server OSS was running under runit.** Root bridge worked; loopback TCP checks to 21116 and 21117 passed; runit entries existed for `rustdesk-hbbs` and `rustdesk-hbbr`. The hbbr command line included `-k` with the matching server public key. This proves local listener availability, not Android endpoint registration or a remote-control session.
6. **Kali GUI/client acceptance is incomplete.** Recent device tool history showed a Kali PRoot/KeX session with XFCE and a RustDesk client process, but the client process entered a PRoot tracing-stop state and was terminated during diagnosis. The later live process snapshot showed only an orphaned PRoot process and no active XFCE/VNC/RustDesk client process. A clean restart and actual second-client session are still required.

## Live device snapshot

### Identity and root

- Device: SM-A146U.
- Android: 15 / SDK 35.
- Kernel: `6.6.127-android15-8-abA146USQUKEZJ3-4k`.
- KernelSU root command: PASS.
- Root identity: UID/GID 0; SELinux domain `u:r:ksu:s0`.
- Termux su wrapper invocation: `/data/data/com.termux/files/usr/bin/su -M -c id` returned root.
- No SELinux mode change was performed.

### Memory and pressure

| Metric | Live value |
|---|---:|
| MemTotal | 3,688,560 kB |
| MemFree | 109,492 kB |
| MemAvailable | 260,060 kB |
| Cached | 297,508 kB |
| SReclaimable | 112,620 kB |
| SwapTotal | 3,145,724 kB |
| SwapFree | 942,408 kB |
| CPU PSI avg300 (some) | 15.96% |
| Memory PSI avg300 (some) | 12.38% |
| Memory PSI avg300 (full) | 10.34% |
| I/O PSI avg300 (some) | 5.90% |

LMKD records during the sample included:
- `com.samsung.android.scs`: reclaimed about 40 MB RSS.
- `com.samsung.android.mobileservice`: reclaimed about 41 MB RSS.
- `com.google.android.tts`: reclaimed about 98 MB RSS.
- `com.samsung.android.app.contacts`: reclaimed about 31 MB RSS.
- `com.android.settings.intelligence`: reclaimed about 29 MB RSS.
- `com.sec.android.provider.badge`: reclaimed about 27 MB RSS.

Representative LMKD reason: `low watermark is breached and swap is low`, with free swap below the observed threshold of approximately 1,163,916 kB. This establishes genuine system-wide pressure; it does not identify one single app as the only cause.

### Duplicate Desktop Commander process trees

The initial process inventory showed:

**Tree A — runit-supervised Commander**
- runsv service: PID 2929, service `commander`.
- npm launcher: PID 2957.
- Node launcher: PID 3657.
- Desktop Commander server: PID 3804.

**Tree B — separately launched Commander**
- Termux login shell: PID 2854.
- npm launcher: PID 3526.
- Node launcher: PID 3685.
- Desktop Commander server: PID 3826.

Initial process-list RSS values were approximately 155 MB and 153 MB for the two server processes, 68 MB and 67 MB for the launchers, and 29 MB each for the npm processes. Process RSS fluctuated substantially between snapshots; do not treat summed RSS as unique memory.

The Desktop Commander `get_config` response identified process PID 3804 in one call, while a subsequent device command's PPID was 3826. This indicates that multiple local MCP server instances may have been servicing tool calls. Therefore **neither tree may be killed based only on its PID or on a single config response**. The first attempted termination targeted PIDs 3826, 3685 and 3526 with SIGTERM. RDC then reported the device offline before command completion could be retrieved. The termination result is **NOT_PROVEN**. No follow-up kill is authorized until the active server's ancestry and health-check endpoint are positively identified.

### Termux runit services observed

- `commander`
- `sshd`
- `ssh-agent`
- `overlay-image-backup`
- `rustdesk-hbbs`
- `rustdesk-hbbr`

The earlier Commander wake-lock exec-loop defect is recorded as fixed in the run script; preserve its pre-fix backup `run.pre-wake-lock-loop-20261225`. Inspect `overlay-image-backup/run` and its logs separately before changing its scheduling or lifecycle. Do not stop the backup service without proving whether a backup is active.

## RustDesk state

### RustDesk Server OSS

**VERIFIED_BY_EXECUTION in the live snapshot:**
- `hbbs` process present (runit service).
- `hbbr` process present (runit service).
- Loopback TCP 21116 accepted a connection.
- Loopback TCP 21117 accepted a connection.
- Server public/private key files existed in the local server state directory in the earlier status check.
- `hbbr` was started with `-k` and the matching public key.
- Android firewall policy uses the dedicated `BROCCOLI_RD_LOCAL` chain for IPv4 and IPv6.

**NOT_PROVEN:**
- Android RustDesk registration/heartbeat in hbbs database.
- Final app ID/Relay settings persistence after force-stop/relaunch.
- External ingress rejection from a separate device.
- Reboot persistence.
- Actual screen-capture and Accessibility input acceptance.
- End-to-end remote-control session.

Never commit the private server key, app configuration, peer list, database, or unique RustDesk device IDs.

### RustDesk Android app

Prior same-device tool history recorded:
- Package: `com.carriez.flutter_hbb`.
- Version: 1.5.0.
- Android UI displayed the local endpoint identity and tabs for Connection, Chat, Share screen and Settings.
- Server configuration was intended to use ID server `127.0.0.1:21116`, relay `127.0.0.1:21117`, API blank, and the local server public key.
- App permissions included foreground service and notification grants; camera and microphone were not granted. Those permissions are not prerequisites for the basic server registration test.
- The hbbs peer table had zero rows at the earlier database check, so registration/heartbeat remained NOT_PROVEN.

### Kali PRoot / KeX client

Prior same-device history recorded:
- Kali rootfs: `/data/local/tmp/kali/rootfs`.
- KeX display: `:1`; VNC listener: loopback TCP 5901.
- XFCE and VNC server processes had been running.
- Kali RustDesk client was launched from the PRoot display environment.
- The RustDesk client process entered state `t (tracing stop)`, with `TracerPid` equal to the PRoot process. The PRoot process was the tracer. A client PID was force-terminated during diagnosis; this was a diagnostic termination, not a successful client shutdown.
- A later live process snapshot showed an orphaned PRoot process with no visible XFCE, VNC or RustDesk child. The session must be considered stopped/degraded until freshly verified.

The client installer is pinned to official RustDesk 1.5.5 ARM64 Debian package SHA-256:
`3d9e5f106b7844a306f6b7041075c47510693b62b3aff3b37d69edb99e5d2520`.

## Broccoli Core source audit

Repository README states the product is non-root by design and uses documented Android interfaces, Termux and Shizuku/Rish; the optional device-root path belongs to the separate Kit4init/NetHunter integration.

Source inspected:
- `runtime/bootstrap.py` constructs a single in-process runtime stack using `runtime.eventbus.service.bus`, Governor, Scheduler, Lifecycle and transport registry. It does not start an Android app-killing daemon.
- `runtime/governor/production_governor.py` subscribes to production health topics and aggregates artifacts. It is a health/policy aggregator, not an Android process manager.
- `runtime/eventbus/__init__.py` exports EventBus/Event; bootstrap imports `runtime.eventbus.service.bus`. A separate legacy `runtime.event_bus` publisher fallback exists in production_governor.py; this is architectural duplication to reconcile, not proof of process termination.
- A GitHub code search for `oom_score_adj` and process-kill supervision in Broccoli Core returned no matches on the default branch during this audit.

**Conclusion:** no source evidence in the inspected Broccoli Core path shows it killing ChatGPT or Termux. Android LMKD is directly documented as reclaiming processes under low-watermark/low-swap conditions. The duplicate Desktop Commander daemons are a verified, avoidable local memory/CPU overhead and a possible source of tool-session instability, but causation for prior ChatGPT exits is not yet proven.

## Corrective engineering plan

### A. RDC daemon single-instance control

1. Reconnect and collect `ps -A -o PID,PPID,STAT,RSS,ARGS`, per-process `/proc/PID/status`, process start time, process group/session, open listening sockets and parent chain for every Desktop Commander process.
2. Determine which server PID owns the currently active transport connection by checking its own PID/config and making a harmless read-only round-trip.
3. Inspect runit `commander/run` and its supervisor state. The runit-managed instance should be the sole canonical daemon if the client architecture supports one instance; do not assume this until the connection ownership check succeeds.
4. Gracefully stop only the confirmed duplicate tree, then re-check the device list, active read-only command, runit status, CPU, RSS/PSS and PSI. Do not kill a process that is the active RDC transport.
5. Add a lock/PID/start-time identity check to the Commander runit launcher only after source inspection and a test of recovery after a normal exit. Avoid stale PID-file-only locking and avoid supervising two nested copies.

### B. Android process protection

1. Capture `dumpsys activity exit-info` for ChatGPT, Termux and Termux:API and correlate timestamps with LMKD logs.
2. Capture `oom_score_adj`, `oom_score`, process state, cgroup membership and Android importance for the actual running ChatGPT/Chrome and Termux processes.
3. Identify high-RSS/high-swap optional apps and user-space daemons using PSS (not summed RSS) and CPU deltas over a measured interval.
4. Reclaim only confirmed nonessential runaway/duplicate processes. Preserve SystemUI, system_server, netd, lmkd, Shizuku, DISU, KSU, DNS/firewall, accessibility and active RDC.
5. Do not globally disable LMKD, set all application `oom_score_adj=-1000`, alter Android memory cgroups, or exempt every process. That would transfer failure risk to system services and can cause a hard system hang. A narrowly scoped priority override is a last resort only after memory demand is below the device's measured budget and Android's own lifecycle semantics are understood.
6. Add a low-overhead memory-pressure observer that records PSI, MemAvailable, SwapFree, top PSS, exit reasons and process restarts; use event-driven sampling and rate limits rather than a busy polling loop.

### C. Kali RustDesk

1. Reconcile and stop the orphaned PRoot/KeX session only after checking whether any child or display session remains.
2. Re-run the PRoot integrity check and reversible rootfs directory access check; preserve the manifest.
3. Verify the pinned Debian asset checksum, package architecture and installed version.
4. Start KeX/XFCE as one supervised foreground session with a stable DBus/display environment.
5. Launch RustDesk from the same display/session; diagnose PRoot tracing state with process wait channels and PRoot logs before terminating any client process.
6. Configure the Kali client to use the local server, exact server public key and loopback relay; keep secrets local.
7. Complete Android endpoint registration, consent-gated screen capture and Accessibility input setup, then perform an actual second-client connection.
8. Test RustDesk stop/start and app relaunch. No automatic `~/init`, Termux:Boot or reboot hook until manual acceptance passes.

## Evidence classification

| Claim | Classification |
|---|---|
| KSU UID 0 / `u:r:ksu:s0` at 09:28 EST | VERIFIED_BY_EXECUTION |
| LMKD low-watermark / low-swap reclaim | VERIFIED_BY_EXECUTION |
| Duplicate Desktop Commander process trees existed | VERIFIED_BY_EXECUTION |
| Duplicate tree termination completed | NOT_PROVEN |
| Duplicate RDC instances caused all previous ChatGPT/Termux exits | NOT_PROVEN |
| RustDesk hbbs/hbbr loopback listeners were up | VERIFIED_BY_EXECUTION |
| Android RustDesk registered to hbbs | NOT_PROVEN |
| Kali RustDesk desktop client is operational | NOT_PROVEN |
| End-to-end RustDesk session | NOT_PROVEN |
| Broccoli Core inspected runtime path contains Android app-kill code | No matching source found; not proof for every repository/branch |

## Safety and preservation

- Do not alter the baseline `~/init`, KernelSU boot image, protected branches, existing module payloads, DISU policy, hosts hash, DNS rules or recovery archives.
- Do not commit private keys, RustDesk configuration, peer database, device IDs, access tokens, or raw logs containing credentials.
- Do not reboot, restart Zygote/SystemServer, or change SELinux mode as part of this investigation without a separate explicit approval.
- All remediation must be reversible, scoped and followed by a live read-back.
