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
