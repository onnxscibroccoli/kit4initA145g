

## RDC execution recovery — 2026-12-17 17:20 local

### Channel restored

The two previously pending RDC calls completed. The first probe ran as ordinary Termux app UID 10347 / SELinux `untrusted_app_27`; it confirmed `/system/bin/iptables` and `/system/bin/ip6tables` exist, but the ordinary Termux shell has no DNS test-port listeners and no dnsmasq process. The second harmless liveness probe completed with no output.

A direct DirtyInit invocation through RDC succeeded and re-established:
- `uid=0(root)`, `gid=0(root)`, `context=u:r:init:s0`
- `getenforce=Permissive`
- No dnsmasq process was present.
- The socket table included an unrelated UDP listener on 127.0.0.1:5060 (hex 13C4); no listener on 5353 was observed. Do not confuse this with the dnsmasq test.

### Firewall command execution remains blocked

Read-only attempts to obtain the active ruleset were made through DirtyInit:
- Default `exec /system/bin/iptables -S` attempted a transition to `u:r:system_file:s0`, then failed with `setexeccon write failed: Invalid argument`.
- Explicit `exec -d u:r:init:s0` and `exec -d init` attempts segfaulted the DirtyInit process.
- `dexec -d netd /system/bin/sh -c ...` segfaulted before creating its requested output files.
- `dexec -d u:r:init:s0` produced no observable ruleset output.
- No firewall commands that mutate rules were issued.

The RDC tool is responsive again. However, this recovery does **not** provide an auditable iptables execution route. The current blocker is now specifically the DirtyInit domain-transition / child-execution implementation, not RDC connectivity.

### Safety state

No firewall chains or rules were changed. No DNS settings or Android Private DNS settings were changed. No dnsmasq daemon was deployed. The candidate hosts file remains unapproved and uninstalled. No IPv6 interception was attempted.

### Next engineering gate

Before implementing interception, fix or bypass the DirtyInit execution limitation with a supported, observable privileged execution method. A usable method must return both stdout/stderr and exit status (or write them to a verified file) for a harmless read-only command. Then capture `iptables -S`, `iptables -t nat -S`, `ip6tables -S`, `ip6tables -t mangle -S`, and all relevant policy/routing state. Only after baseline capture and a tested rollback mechanism may a dedicated, idempotent IPv4 chain be applied. IPv6 remains a separate design and test gate.
