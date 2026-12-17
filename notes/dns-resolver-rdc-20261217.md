# DNS resolver and DirtyInit/RDC session log — 2026-12-17

## Scope

Continue local DNS resolver work on the Samsung Galaxy A14 5G (SM-A146U, Android 15) using Termux, Kali PRoot, Remote Desktop Commander (RDC), and the DirtyInit relay. This log records prior RDC work and the handoff state; it does not claim a live deployment.

## Prior RDC work

### Resolver validation

- Started Android's existing `/system/bin/dnsmasq` through RDC using a separate test configuration in Termux home.
- The test listener was `127.0.0.1:5353`; upstreams were `1.1.1.1` and `9.9.9.9`; caching and query logging were enabled.
- The test-only override `broccoli-test.invalid -> 0.0.0.0` returned the expected local answer.
- `example.com` resolved through the configured upstreams.
- dnsmasq logs showed both the local override and upstream forwarding.
- Termination was requested using the RDC process PID and `pkill -x dnsmasq`. The prior operator report says the test instance was stopped. The follow-up socket check was inconclusive because `ss` was unavailable in the Termux shell and the fallback output was not a reliable verification. Recheck process/listener state with DirtyInit `ps`, `pgrep`, `ss`, or `netstat` before deployment.
- No persistent resolver configuration was installed. No Android Private DNS setting or firewall rule was changed.

### DirtyInit / execution-path observations

- DirtyInit is normally launched from Termux as `$HOME/dirtyinit`; prior sessions provided UID 0 in `u:r:init:s0`.
- DirtyInit includes built-in `ss`, `netstat`, and `ifconfig`; use these rather than assuming Termux has the binaries.
- DirtyInit also provides `exec` / `dexec` for domain-specific command execution.
- `dexec -d netd ...` is experimental, suppresses child stdout/stderr, and previously caused relay instability. It is not a validated firewall application path.
- Previous iptables inspection attempts through domain-transition execution produced no usable ruleset output. Never treat a successful relay return as proof that the child operation succeeded.
- Isolated DirtyInit commands are more reliable than multi-command batches.
- For SD redirection through DirtyInit, prior testing found that touching the destination file first avoids a redirect/path failure.

### Network constraints

- Android `/system/bin/dnsmasq` version 2.51 was confirmed present and usable for the isolated loopback test.
- IPv4 netfilter NAT and REDIRECT support were identified in the kernel configuration; live rule insertion and packet interception remain unverified.
- IPv6 NAT table support was absent in the prior audit. IPv6 needs a separately validated path (for example, TPROXY or an explicit resolver path); do not duplicate IPv4 REDIRECT rules.
- Android Private DNS was previously observed as opportunistic mode with a Mullvad hostname configured. DNS-over-TLS on port 853 is not handled by a plain port-53 redirect. Do not change Private DNS without explicit approval.
- The resolver test used `no-hosts`; it did not load, install, or approve the pending hosts candidate.

## RDC availability at handoff

The latest RDC `list_devices` call reported all registered devices offline:
- `localhost`, ID `566d623e-df45-4b16-b2be-4cbd08567a49`, last seen about 4 hours earlier, app version 0.3.6.
- The other registered workstations were also offline.

No new on-device command could therefore be executed or verified in this continuation. Reconnect localhost RDC, then resume with read-only checks.

## Resume sequence — read-only first

1. Confirm localhost RDC is online.
2. Inspect through RDC: `$HOME/dirtyinit whoami`, `id`, `getcon`, process list / dnsmasq process, `ss -lun`, `netstat -an`, and `ifconfig`.
3. Verify the test dnsmasq process and listener are absent before starting a production instance.
4. Identify exact Android iptables/ip6tables binaries and capture their help/output from DirtyInit. Avoid relying on experimental `dexec`.
5. Snapshot IPv4 and IPv6 rulesets before changes. Do not flush existing chains.
6. Implement a narrowly scoped, idempotent IPv4 interception shim with apply, verify, rollback; dedicated chain names; duplicate detection; UDP and TCP port 53; loopback/resolver exclusions; preflight checks; rollback on partial failure; and a state record of exact rules added.
7. Test a controlled local query before broadening traffic.
8. Design and validate IPv6 independently. Do not disable IPv6 as a workaround.
9. Preserve Android Private DNS and all unrelated firewall state.

## Preservation / approval constraints

- Do not replace `/system/etc/hosts` or install the pending hosts candidate without explicit approval.
- Do not change Android Private DNS without explicit approval.
- Do not flush existing iptables/ip6tables rules or disable IPv6.
- Do not claim interception, persistence, or startup integration until tested on-device.
- File-driven configuration and direct file bind mounts are acceptable; full-system OverlayFS propagation is not required for this resolver deployment.


## Live RDC continuation — 2026-12-17 16:20 local

RDC reconnected during this continuation. Read-only device checks completed:

- `$HOME/dirtyinit whoami` returned `root`.
- `id` returned `uid=0(root) gid=0(root) groups=3009(readproc) context=u:r:init:s0`; `getcon` returned `u:r:init:s0`.
- `pgrep dnsmasq` returned no PID.
- DirtyInit `ss -lun` completed. Its UDP section showed one loopback listener on port 5060 and no listener on 53, 5353, or 5300. Thus the prior test resolver is not currently listening on its test port; the process check also found no dnsmasq process.
- DirtyInit `ifconfig` completed and enumerated the device interfaces, including `lo`, `wlan0`, and cellular `rmnet*` interfaces.
- `which iptables` and `which ip6tables` returned not found because the relay's PATH lookup does not expose them. A listing of `/system/bin` confirmed both binaries exist there, alongside `iptables-save` and `ip6tables-save`. The binaries are ELF executables.

### Firewall execution-path test and blocker

- Direct shorthand invocation of an absolute executable is parsed by DirtyInit as a domain-transition request; malformed invocation produced `dexec: /-S: No such file or directory`. Use the documented `dexec` syntax, not a bare absolute path.
- Auto-detected transition for `/system/bin/iptables` and `/system/bin/ip6tables` selected `u:r:system_file:s0` and failed with `setexeccon write failed: Invalid argument`. That is not a viable execution domain.
- Explicit `dexec -d netd /system/bin/iptables -S`, `iptables --version`, and the corresponding IPv6 read command returned only the transition banner. DirtyInit's dexec redirects child stdout/stderr to `/dev/null`, so this did not expose ruleset output or an exit status.
- Attempted to use `iptables-save -f` / `ip6tables-save -f` and a shell-script redirection probe to capture output into `/data/local/tmp`; the resulting files remained empty. A script staged under Termux app-private home was not readable/executable through the netd transition. A subsequent DirtyInit echo-based script creation attempt was parsed as a command rather than a file write because its content began with an absolute executable path. No firewall mutation was attempted.
- The current blocker is therefore **observable, verifiable command execution in the required SELinux domain**, not absence of the binaries or kernel support. Need a supported way to stage a readable script/config under a path accessible to netd and retrieve exit status/output, or a different authorized netd control interface. Do not apply firewall rules until apply/verify/rollback can be proven.

No rules were added, deleted, or flushed. Android Private DNS, hosts, IPv6 enablement, and resolver deployment remain unchanged.


A follow-up attempt to stage a one-line shell script using DirtyInit's built-in `echo` also failed: the relay tokenized an absolute executable path embedded in the text and tried to dispatch it as a command (`dexec: /-S: No such file or directory`). Prefixing the script line with `:` did not avoid that parser behavior. The file was not created, so the script-based output capture path remains unresolved. This is a relay parser / staging limitation, not evidence that the firewall command itself succeeded or failed.


## Live RDC continuation — 2026-12-17 16:25 local

RDC localhost reconnected and the following read-only checks were executed directly through the device's DirtyInit relay:

- `$HOME/dirtyinit whoami` -> `root`.
- `$HOME/dirtyinit id` -> `uid=0(root) gid=0(root) groups=3009(readproc) context=u:r:init:s0`; `getcon` -> `u:r:init:s0`.
- `pgrep dnsmasq` returned no PID. The resolver test process is not running.
- DirtyInit `ss -lun` completed. Its UDP table showed loopback `127.0.0.1:5060` and wildcard `0.0.0.0:36368`; no UDP listener on 53, 5353, or 5300 was present. The relay's `ss -lun` output also included TCP and UNIX sections despite the requested flags, so treat it as a broad socket snapshot rather than a strict UDP-only report.
- The absolute binaries `/system/bin/iptables`, `/system/bin/iptables-save`, `/system/bin/ip6tables-save`, `/system/bin/sh`, `/system/bin/toybox`, and `/system/bin/ndc` exist. `which` does not resolve the iptables binaries from the DirtyInit command PATH.
- `help exec` and `help dexec` confirm both use domain-transitioning execution. Plain `exec /system/bin/iptables ...` auto-selects `u:r:system_file:s0` and fails with `setexeccon write failed: Invalid argument`.
- Explicit `exec -d netd` invocations of `iptables --version`, `iptables-save`, `ip6tables-save`, and `iptables -t nat -S` returned only the transition banner. Child output and exit status remain unavailable, so this is not proof that those commands succeeded.
- Explicit `exec -d init` attempts to create `/data/local/tmp/broccoli-iptables-v4.snapshot` and `...-v6.snapshot` using `iptables-save -f` / `ip6tables-save -f` did not produce either file. No snapshot was captured.

### Result and next step

The stale resolver test instance is conclusively absent by both process lookup and listener inspection. The firewall execution path remains unverified: domain-transition commands suppress child output/status, and neither the netd nor init-domain snapshot attempt yielded a retrievable artifact. No firewall rules were added, deleted, or flushed. Do not create the apply shim yet; first establish an observable, supported route to query the active ruleset and confirm command exit status (prefer an Android netd-supported control interface or a permitted execution domain that returns output). Then capture v4/v6 baselines before designing reversible changes.

Android Private DNS, `/system/etc/hosts`, the pending unapproved hosts candidate, IPv6 state, and all existing firewall rules remain unchanged.


### Follow-up execution probe — 16:26 local

- Touched `/data/local/tmp/broccoli-v4-readonly.txt`, then invoked `exec -d init /system/bin/sh -c '...iptables-save > file; echo EXIT:$? >> file'`. The target remained empty.
- Repeated with a harmless control command (`echo CHILD_OK > /data/local/tmp/broccoli-child-probe.txt`) after touching the file. The target also remained empty. This confirms the current domain-transition path is not providing a working shell/redirection execution channel, even for a harmless write probe; it does not establish whether the child failed to launch, was denied, or was killed before the write.
- Both temporary probe files were removed. No persistent device files were left by this probe.

This narrows the blocker: do not use `exec`/`dexec` as a file-writing shim in the present configuration. A viable path must either invoke a supported Android netd control surface directly from an authorized process, or use another documented DirtyInit facility that can execute and report a child result. No firewall changes were made.


## Live RDC continuation — 2026-12-17 16:32 local

RDC device discovery reports `localhost` (Galaxy A14 5G, device ID `566d623e-df45-4b16-b2be-4cbd08567a49`, app v0.3.6) online. The other registered workstations remain offline.

A read-only diagnostic batch was submitted through RDC to use the DirtyInit built-ins (rather than Termux binaries):
- `~/dirtyinit ps`
- `~/dirtyinit ss -lun`
- `~/dirtyinit ss -ltn`
- `~/dirtyinit netstat -an`
- `~/dirtyinit ifconfig`

The RDC start-process call remained in the remote `executing` state during this continuation and returned no command output. It has not been treated as a completed audit. Do not retry that same side-effecting call while its call ID remains pending/executing; poll its result or inspect the process output when RDC exposes the process PID. No new firewall command or mutation was issued in this continuation.

The preceding committed log remains the authoritative record of the prior resolver test and the 16:20–16:26 RDC probes. The established blocker remains the lack of an observable, supported firewall execution path. The next action is to recover the pending RDC diagnostic output; if the batch is stalled, terminate only that diagnostic process through RDC once its process PID is available, then run the DirtyInit checks individually (start with `whoami`, `id`, `pgrep dnsmasq`, and `ss -lun`). Continue with read-only firewall introspection only after the relay is responsive. No IPv4/IPv6 rules, Private DNS settings, hosts files, or IPv6 enablement were changed.


## Live RDC continuation — 2026-12-17 16:34 local

The previously pending diagnostic batch completed successfully (RDC shell PID 28511, exit code 0). It executed all five requested built-in checks. The output was very large because DirtyInit `ps`, `ss`, and `netstat` include extensive process/socket information; the command completed with the `ifconfig` interface inventory.

Follow-up narrow checks were then run individually:

- `~/dirtyinit pgrep dnsmasq` returned no PID.
- `~/dirtyinit ss -lun | grep -E '(:53|:5353|:5300)'` returned no matching lines. No DNS listener on those ports was found in this filtered socket check.
- `~/dirtyinit whoami` -> `root`.
- `~/dirtyinit id` -> `uid=0(root) gid=0(root) groups=3009(readproc) context=u:r:init:s0`.
- `~/dirtyinit getcon` -> `u:r:init:s0`.
- `/proc/net/ip_tables_names` lists `nat`, `mangle`, `raw`, and `filter`.
- `/proc/net/ip6_tables_names` lists `mangle`, `raw`, and `filter`; no IPv6 `nat` table is exposed.
- DirtyInit `ls` confirmed these binaries exist: `/system/bin/iptables`, `iptables-save`, `ip6tables`, `ip6tables-save`, and `ndc`.

These results confirm that the relay is responsive, the prior dnsmasq test instance is absent, the DNS test ports have no matching listeners in the filtered socket output, and the kernel table names match the earlier audit. They do **not** reveal the active firewall rules. No ruleset snapshot has been obtained and no firewall mutation has been attempted.

### Current engineering decision

Do not create or apply the IPv4 shim yet. The required baseline is the actual current v4/v6 ruleset plus an observable command result. The DirtyInit relay itself is responsive, but its `exec`/`dexec` child path still suppresses output/status and the previous file-output probes failed. The next investigation should focus on a supported Android netd control interface or another documented execution path that can return both stdout and an exit status. Keep all probes read-only until the baseline is captured. No DNS service, interception, persistence, hosts replacement, Private DNS change, or IPv6 change is active.


## Live RDC continuation — 2026-12-17 16:36 local

RDC `localhost` reconnected and accepted individual read-only commands. Device ID `566d623e-df45-4b16-b2be-4cbd08567a49`, app v0.3.6.

### Device and resolver state

- `$HOME/dirtyinit whoami` returned `root`.
- `$HOME/dirtyinit id` returned `uid=0(root) gid=0(root) groups=3009(readproc) context=u:r:init:s0`.
- `$HOME/dirtyinit pgrep dnsmasq` returned no PID.
- `$HOME/dirtyinit ss -lun` completed. Its UDP table showed `127.0.0.1:5060` and `0.0.0.0:41557` only; no listener on DNS port 53, test port 5353, or 5300 was visible. The command emits TCP/TCP6/UNIX sections too; it is a broad snapshot, not a UDP-only output.
- No resolver process or test listener is active. No resolver was started during this continuation.

### Netd / command-path probes

- `cmd netd help` from the Termux shell returned `cmd: Can't find service: netd`.
- DirtyInit `ls -l /dev/socket/netd` returned `No such file or directory`.
- DirtyInit `ls -l /dev/socket/dnsproxyd` showed an empty directory.
- `/system/bin/ndc help` produced no output and exited 1 after approximately 10 seconds.
- `/system/bin/ndc resolver getnetdns 0` also produced no output and exited 1 after approximately 10 seconds.
- `service list` was not available in the Termux shell (`service: command not found`).
- DirtyInit help confirms `raw <syscall_nr> [x0..x5]` is a raw-syscall interface, not a general child-process runner; `exec [-d domain|path] <binary> [args]` remains domain-transitioning execution.
- `/system/bin/ip6tables --version` ran in the Termux shell and returned `ip6tables v1.8.10 (legacy)`. This only confirms the binary version, not permission to inspect or change rules.
- An RDC request for `/system/bin/iptables --version` was blocked pending user confirmation and surfaced in the RDC approval panel. It has not been run. No retry was made.

### Result / decision

The device relay is responsive, root/init identity is verified, and the prior dnsmasq test instance remains absent. The ordinary Termux command route cannot find a `netd` service; the probed legacy `ndc` calls did not return a usable response, and the expected `/dev/socket/netd` path is absent. This does not yet identify the correct Android service interface or prove that no alternate netd control surface exists.

No iptables/ip6tables rules were read, inserted, deleted, or flushed in this continuation. No firewall snapshot was captured. No hosts file, Private DNS setting, IPv6 setting, or persistent DNS configuration was changed. The IPv4 shim remains blocked pending a supported, observable read-only ruleset query and verified command status. IPv6 remains a separate unresolved design path.


## Live RDC continuation — 2026-12-17 16:38 local

Additional read-only Android service discovery was performed through RDC:

- `/system/bin/cmd -l` and `/system/bin/dumpsys -l` both completed and exposed Android services including `connectivity`, `connectivity_native`, `network_management`, `netpolicy`, and `tethering`. Neither listed a service named `netd`.
- DirtyInit `ls /dev/socket` enumerated the available sockets. It includes `dnsproxyd` and `fwmarkd`, but no `netd` socket. The `dnsproxyd` directory itself was empty in the earlier targeted listing.
- `cmd network_management help`, `cmd connectivity help`, and `cmd tethering help` returned no output and exited successfully. These invocations did not return an inspectable command grammar or ruleset.
- The service inventory suggests Android's network-management / Connectivity service surface is the next place to inspect, but the empty help responses do not establish a supported command interface or grant firewall control.

No firewall command or mutation was issued. The IPv4 ruleset remains unobserved; no baseline snapshot exists. The pending RDC approval for the read-only `iptables --version` query remains separate and has not been run. No resolver, hosts, Private DNS, IPv6, or persistent-startup state was changed.


## Live RDC continuation — 2026-12-17 16:40 local

A deeper Binder/service-manager inspection found an important distinction:

- `/system/bin/service list` completed from the Termux shell and reported 375 services. Its listing includes `android.system.net.netd.INetd/default` (entry 76), `netd` (entry 219), `netd_listener` (entry 220), and `network_management` (entry 223, interface `android.os.INetworkManagementService`).
- This conflicts with the earlier `cmd -l` / `dumpsys -l` output, which did not list a shell-command service named `netd`. The Binder listing is stronger evidence that a netd Binder service is registered, even though there is no `/dev/socket/netd` path.
- `/system/bin/service check netd` and `service check android.system.net.netd.INetd/default` both reported not found. `dumpsys netd` reported `Can't find service: netd`. This indicates that the service listing and these legacy check/dumpsys interfaces do not resolve the entry in the same way; do not infer a usable CLI from the listing alone.
- `dumpsys network_management` from the Termux app UID was denied for missing `android.permission.DUMP`.
- A benign logging-channel probe was attempted with `dexec -d netd` and `dexec -d init`, invoking `/system/bin/log`; the corresponding marker did not appear in logcat. A shell-pipe variant also produced no marker. This did not establish child execution or an output channel, so the probe is treated as inconclusive.
- No firewall binary was executed through the domain-transition path in this probe. No rules were read or modified.

### Revised investigation direction

The next technical lead is the registered Binder interface `android.system.net.netd.INetd/default` / `netd`, rather than the absent legacy `/dev/socket/netd`. Identify a supported, read-only Binder inspection route and verify service identity/permissions before attempting any firewall operation. Do not guess Binder transaction numbers or invoke mutating methods. Continue to require a retrievable v4/v6 baseline and a separately verified rollback path before implementing interception.


## Live RDC continuation — 2026-12-17 16:17–17:07 local (history recovered 17:36)

RDC's local call-history file was queried to recover the exact command sequence from the preceding session. The connected device is `localhost` (ID `566d623e-df45-4b16-b2be-4cbd08567a49`, app v0.3.6); it is online at the time of this continuation.

### Read-only device checks

- At 16:17–16:18, DirtyInit `whoami` returned `root`; `id` returned UID 0 / `u:r:init:s0`; `getcon` returned `u:r:init:s0`.
- DirtyInit `ps`, `ss -lun`, and `netstat -an` completed, but their full outputs exceeded RDC's 4 KiB history cap and are not recoverable from the stored history excerpt.
- DirtyInit `ifconfig` enumerated Android interfaces including `lo`, `wlan0`, cellular `rmnet*`, and tunnel interfaces. The command returned normally.
- DirtyInit `which iptables` and `which ip6tables` returned not found; this is a PATH limitation, not proof that the binaries are absent. `/system/bin/iptables`, `/system/bin/ip6tables`, `iptables-save`, and `ip6tables-save` were found in prior listing probes.
- A later Termux-context snapshot at 17:06 showed app UID 10347 / `u:r:untrusted_app_27:s0`, no dnsmasq/iptables process in the filtered process list, and no matching DNS listener on the selected ports. The command did not run under DirtyInit; it must not be confused with the root/init checks.

### Earlier dexec failures (exactly distinguished)

- At 16:23, a file-staging attempt using DirtyInit `echo` parsed shell text as a command and returned `dexec: /-S: No such file or directory`. The attempted capture script was not validly staged.
- At 16:23, `dexec -d netd /system/bin/sh /data/local/tmp/broccoli-fw-capture.sh` returned the transition banner, but the expected capture file did not contain a usable ruleset or exit status.
- At 16:26, `exec /system/bin/iptables ...` auto-selected `u:r:system_file:s0` and failed `setexeccon ... Invalid argument`. Explicit `exec -d netd /system/bin/iptables --version`, `iptables-save`, `ip6tables-save`, and `iptables -t nat -S` returned only transition banners; child stdout/stderr were not visible.
- At 17:07, direct `exec` auto-domain attempts again selected `system_file` and failed. Explicit init-domain attempts for iptables caused the DirtyInit process to segfault. An explicit netd shell capture attempt also segfaulted before creating either expected output or status file.
- The 16:40 probes of `dexec -d netd` and `dexec -d init` with `/system/bin/log` did not produce the expected marker in logcat. They remain inconclusive, not evidence of successful child execution.
- No firewall mutation was issued in these attempts. No ruleset baseline was obtained.

### New dexec contract supplied for this continuation

The operator supplied the full dexec usage/behavior contract: explicit `dexec -d <domain> <command> [args...]` or `--domain=`; explicit SELinux domain selection; parent relay resumes after a vfork child; child output is redirected to `/dev/null`; logcat is the only documented observation channel; each child has a five-second SIGKILL timeout; zygote app domains are unreachable; environment is empty; and the child must be a valid entrypoint. This contract is recorded as operator-provided documentation and has not yet been independently validated on this device.

### Current handoff and next safe test

The immediate test is a bounded, read-only dexec reliability probe, not firewall deployment. First verify that a non-mutating executable can run in an explicit reachable domain and produce an independently observable marker. Use a retry wrapper capped at 12 attempts, record each attempt and outcome, stop immediately on a positive observable result, and do not interpret the transition banner alone as success. Only after a reliable observation channel exists should we query the active IPv4/IPv6 rulesets. Preserve existing rules, hosts, Private DNS, and IPv6 state; do not insert, delete, flush, or redirect traffic during this probe.


## Live RDC continuation — 2026-12-17 17:36–17:44 local

RDC history was recovered and committed before continuing. The exact 16:17–17:07 call-history summary is above. This continuation then tested the operator-provided dexec interface with bounded retries.

### Bounded dexec retry results

Two Termux-side retry wrappers were created under `$HOME`:

- `~/dexec-retry.sh`: up to 12 attempts of `$HOME/dirtyinit dexec -d tee sh -c '/system/bin/log ...'`, checking logcat for a unique marker after each attempt.
- `~/dexec-netd-retry.sh`: up to 12 attempts of the read-only `$HOME/dirtyinit dexec -d netd /system/bin/iptables --version`, stopping on a zero return code.

Results:
- All 12 tee-domain attempts returned exit code 139 (SIGSEGV); no marker appeared in logcat.
- All 12 netd-domain iptables-version attempts returned exit code 139.
- A direct single invocation of the same netd iptables version query also returned 139 after printing the dexec transition banner.
- A direct netd-domain `/system/bin/toybox id` attempt also returned 139.
- Therefore the transition banner alone is not evidence of child execution. The retry wrapper behaved as designed: it stopped after the 12-attempt cap and did not continue looping indefinitely.
- Crash log buffer inspection returned no useful crash entry. DirtyInit still reports UID 0, `u:r:init:s0`, SELinux Permissive.

### Important pre-existing Android netd process discovered

A read-only process check found:
- PID 836: `/system/bin/netd`, PPID 1, UID 0, SELinux context `u:r:netd:s0`.
- PID 860: `/system/bin/iptables-restore --noflush -w -v`, PPID 836, UID 0, SELinux context `u:r:netd:s0`, sleeping in `pipe_read`.

This appears to be a netd-owned child waiting on its input pipe. It was discovered by inspection, not started by this work. **Do not kill, signal, write to, or otherwise interfere with PID 860 or its pipe.** The existence of this process confirms that netd is active and uses iptables-restore internally; it does not expose the active ruleset or authorize injecting commands into the pipe.

### Resolver / firewall preservation check

- `pgrep dnsmasq` returned no PID.
- DirtyInit `ss -lntup` showed no listener on ports 53, 5353, or 5354.
- No firewall rules were inserted, deleted, flushed, or redirected.
- No hosts file, Android Private DNS setting, IPv6 setting, or startup configuration was changed.

### Engineering decision

The current dexec implementation is crashing deterministically in the tested configurations (12/12 for tee shell and 12/12 for netd iptables version). Stop repeating these same invocations. Next investigate why the DirtyInit dexec relay process segfaults and identify a supported, observable Android netd Binder/control path. Do not guess Binder transaction numbers, do not write to netd's iptables-restore pipe, and do not mutate firewall state until an actual v4/v6 baseline and verified rollback path are available.


## Live RDC continuation — 2026-12-17 (dexec diagnosis)

RDC localhost was online and selected explicitly (device ID `566d623e-df45-4b16-b2be-4cbd08567a49`). The previous 12-attempt wrappers and call history were recovered. The following additional probes were run read-only:

- DirtyInit `help` confirmed 163 built-ins, including `ss`, `netstat`, `ifconfig`, `getfattr`, `dmesg`, `find`, and experimental `exec/dexec`.
- Direct `dexec -d netd /system/bin/log -t ...` returned 139 after printing the transition banner. No logcat marker was observed.
- `dexec /system/bin/toybox true`, the documented auto-domain pattern, selected `u:r:toolbox:s0` and also returned 139.
- SELinux file labels were inspected using DirtyInit `getfattr`: iptables and log are `system_file`; toybox is `toolbox_exec`; netd is `netd_exec`; iptables-restore is `system_file`.
- This broadens the failure beyond the netd/iptables pair: the tested explicit-domain and auto-domain dexec paths both crash. The exact native cause remains unknown; no current dexec-specific tombstone was found. The visible `tombstone_31` belongs to an unrelated KernelSU zygote SIGSYS/seccomp crash dated 2026-12-10.
- `/proc/net/ip_tables_names` lists IPv4 nat/mangle/raw/filter. `/proc/net/ip6_tables_names` lists IPv6 mangle/raw/filter only. This does not reveal active rules.
- `/system/bin/service list` again displayed `android.system.net.netd.INetd/default`, `netd`, `netd_listener`, and `network_management`; however, `service check` and read-only `service call ... 1598968902` descriptor probes reported the service as not found. No usable Binder inspection path was established.
- Existing PID 836 (`netd`) and PID 860 (`iptables-restore --noflush -w -v`, waiting on `pipe_read`) remain untouched. Do not signal either process or write to PID 860's pipe.
- No dnsmasq PID was found and no listener matching ports 53/5353/5354 was found in the filtered socket check.

### Updated engineering decision

Stop repeating the same dexec invocations; the 12-attempt caps were honored. Do not launch a second netd daemon as a diagnostic. The next step is source-/binary-level diagnosis of DirtyInit dexec and a supported Binder metadata/control route. No firewall baseline exists yet, so no apply shim is authorized. No firewall, hosts, Private DNS, IPv6, or persistent startup state was changed.

A focused investigation report was added at `notes/dexec-failure-investigation-20261217.md`.


### Matching-domain dexec probe — 2026-12-17

The upstream DirtyInit README describes dexec as an experimental fork/grandchild transition workaround and explicitly warns that it is clunky and unreliable. To rule out a domain/entrypoint mismatch, a matching-domain test was run:

```
$HOME/dirtyinit dexec -d toolbox /system/bin/toybox id
```

The relay correctly identified `/system/bin/toybox -> u:r:toolbox:s0`, matching the observed `toolbox_exec` file label, but the process still exited 139. This further supports a defect in the dexec mechanism or its fork/relay lifecycle rather than only an incorrect target domain. No additional blind retry loop was started: the two 12-attempt wrappers had already exhausted their cap, and subsequent single-shot variants (direct log, auto-domain toybox, matching explicit toolbox) also failed.

No firewall mutation, DNS deployment, hosts change, Private DNS change, IPv6 change, or persistent startup change occurred.
