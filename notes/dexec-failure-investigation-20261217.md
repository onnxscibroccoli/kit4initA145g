# DirtyInit dexec failure investigation — 2026-12-17

## Status

- DNS resolver binary/configuration remains validated only in an isolated loopback test.
- No system-wide DNS interception is active.
- No IPv4 or IPv6 firewall rules were changed.
- No hosts file, Android Private DNS setting, IPv6 enablement, or startup configuration was changed.
- The DirtyInit relay remains reachable as UID 0 in `u:r:init:s0`, SELinux Permissive.
- The current blocker is the DirtyInit `dexec` child-execution path: every tested invocation terminates the relay command with exit 139 (SIGSEGV) after printing its transition banner.

## Device and execution evidence

Device: Samsung Galaxy A14 5G, SM-A146U, Android 15, build A146USQUKEZJ3, kernel 6.6.127-android15.

RDC device: `localhost`, ID `566d623e-df45-4b16-b2be-4cbd08567a49`, app 0.3.6.

DirtyInit identity rechecked during this continuation:

```
uid=0(root) gid=0(root) groups=3009(readproc) context=u:r:init:s0
getcon -> u:r:init:s0
getenforce -> Permissive
```

### Bounded dexec tests

The previously created wrappers remain capped at 12 attempts and stop on verified success. Their recorded outcomes:

- `dexec -d tee sh -c ...`: 12/12 returned 139; no unique logcat marker appeared.
- `dexec -d netd /system/bin/iptables --version`: 12/12 returned 139.
- `dexec -d netd /system/bin/toybox id`: returned 139.
- A further direct `dexec -d netd /system/bin/log ...` probe returned 139; no marker was observed.
- A documented auto-domain example, `dexec /system/bin/toybox true`, selected `u:r:toolbox:s0` but also returned 139.

The repeated failures across explicit domains, direct executables, and the documented auto-domain path indicate that the failure is not specific to the iptables binary or the netd domain. The transition banner is not evidence of successful child execution.

### SELinux file-label evidence

Read-only `getfattr` checks returned:

- `/system/bin/iptables`: `u:object_r:system_file:s0`
- `/system/bin/log`: `u:object_r:system_file:s0`
- `/system/bin/toybox`: `u:object_r:toolbox_exec:s0`
- `/system/bin/netd`: `u:object_r:netd_exec:s0`
- `/system/bin/iptables-restore`: `u:object_r:system_file:s0`

This confirms why automatic domain selection for iptables/log is not a suitable entrypoint. The toybox auto-domain test is the more relevant generic dexec probe, but it still segfaulted. Do not attempt to launch a second `/system/bin/netd` merely to test its entrypoint: that risks starting a duplicate system daemon.

### Tombstone / crash evidence

- The crash log buffer returned no dexec-specific entry.
- `/data/tombstones/tombstone_31` is an older unrelated crash: `me.weishu.kernelsu_zygote`, SIGSYS / seccomp, timestamp 2026-12-10. It is not evidence about the dexec failures.
- No tombstone attributable to the current dexec tests was identified.
- Therefore the precise native crash location/cause inside DirtyInit remains unresolved. Do not state a confirmed root cause without a matching crash trace or source-level diagnosis.

### Netfilter and service discovery

Read-only checks confirmed:

```
/proc/net/ip_tables_names:
nat
mangle
raw
filter

/proc/net/ip6_tables_names:
mangle
raw
filter
```

IPv4 has a NAT table; IPv6 does not expose a NAT table in this kernel snapshot. This is table-presence evidence only, not the active ruleset.

`/system/bin/service list` displayed entries including:

- `android.system.net.netd.INetd/default`
- `netd`
- `netd_listener`
- `network_management`
- `connectivity`

However, `service check` and the read-only `service call ... 1598968902` interface-descriptor probes reported the service as not found. The registered-name listing therefore has not yet yielded a working Binder query route. Do not guess Binder transaction IDs or call mutating methods.

Existing Android processes previously observed and not touched:

- PID 836: `/system/bin/netd`, context `u:r:netd:s0`.
- PID 860: `/system/bin/iptables-restore --noflush -w -v`, child of PID 836, waiting in `pipe_read`.

Do not kill, signal, write to, or otherwise interfere with PID 860 or its pipe.

## Resolver and preservation checks

The latest DirtyInit checks found:

- No `dnsmasq` PID.
- No listener matching ports 53, 5353, or 5354 in the filtered `ss -lntup` output.
- No firewall commands completed through dexec.
- No firewall baseline has been captured.
- No rules were inserted, deleted, flushed, or redirected.
- Android Private DNS was not changed.
- IPv6 was not disabled.
- `/system/etc/hosts` was not replaced.
- The unapproved hosts candidate remains uninstalled.
- No persistent resolver startup was installed.

## Engineering conclusion

The immediate blocker is broader than an iptables/netd permission issue: all tested dexec execution forms crash after the transition banner, including the documented auto-domain toolbox entrypoint. Do not keep repeating identical commands or exceed the 12-attempt cap.

The next investigation should be source-/binary-level diagnosis of the DirtyInit dexec implementation and a supported Android Binder/service control path. Read-only Binder discovery must be based on actual interface metadata, not guessed transaction numbers. A duplicate netd daemon must not be launched.

Do not implement interception until all of the following exist:

1. A supported, observable method to inspect the active IPv4 and IPv6 firewall state.
2. A complete baseline snapshot that can be retrieved and reviewed.
3. A narrowly scoped, idempotent apply mechanism with dedicated chains and no flushing of unrelated rules.
4. A rollback mechanism tested independently before apply.
5. Separate, validated IPv6 handling; do not copy IPv4 NAT assumptions.
6. Explicit treatment of Android Private DNS / DoT. Do not silently alter it.

## RDC continuation — 2026-12-17 (current session)

The current RDC session was reconnected and the local call history recovered. Further read-only probes:

- DirtyInit `help` confirms 163 built-ins, including `ss`, `netstat`, `ifconfig`, `getfattr`, `dmesg`, `find`, `ps`, and the experimental `exec/dexec`.
- DirtyInit `id`, `getcon`, and `getenforce` reconfirmed root/init/permissive.
- The direct netd-domain logging probe and auto-toolbox `true` probe both returned 139.
- The current filtered DNS listener/process checks found no dnsmasq and no matching DNS test-port listener.
- The service-manager interface-descriptor probes did not resolve the listed AIDL service names.

No firewall mutation or resolver deployment was performed. The detailed chronological record remains in `notes/dns-resolver-rdc-20261217.md`.


## Additional exact-entrypoint test

The DirtyInit upstream README describes dexec as an experimental, deliberately rough fork/grandchild transition implementation and explicitly warns that it is unreliable. It explains that the original init-connected child must survive while a grandchild attempts the SELinux type transition. This is consistent with treating the feature as best-effort, not a production execution substrate.

One further matching-domain test was performed:

```
$HOME/dirtyinit dexec -d toolbox /system/bin/toybox id
```

The relay printed `/system/bin/toybox -> u:r:toolbox:s0`, matching the executable's observed `toolbox_exec` label, but the DirtyInit process still exited 139. This rules out the earlier mismatch between the explicit target domain and the toybox entrypoint as the sole explanation.

### Retry budget decision

The user-requested retry cap was honored: the two bounded wrappers each stopped at 12 attempts, and subsequent single-shot probes used materially different command forms (direct log executable, auto-domain toybox, and explicit matching toolbox-domain toybox). All still failed with 139. No additional blind retries are justified until the binary/source is inspected or the invocation path changes materially.

The repository's upstream README is itself candid that dexec is a clumsy experimental implementation and that its success rate is unreliable. That supports pausing repeated retries rather than treating the transition banner as success.

No firewall mutation was performed.
