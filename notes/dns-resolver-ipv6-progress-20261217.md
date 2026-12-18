# DNS IPv6 progress and post-DoT validation — 2026-12-17

Device: Samsung Galaxy A14 5G SM-A146U, Android 15.  
Runtime: Termux + DirtyInit relay; stable DEXEC build is separate from the installed original.

## Verified resolver stack

The already-deployed `/system/etc/hosts` file is read directly. No hosts file content was changed.

- dnsmasq v2.51 listens on `127.0.0.1:5353` and `[::1]:5353`.
- dnsmasq configuration uses `addn-hosts=/system/etc/hosts`, `no-resolv`, and the only upstream `127.0.0.1#5354`.
- dnsproxy v0.87.1 listens on `127.0.0.1:5354` and forwards to `tls://dns.google` using DNS-over-TLS on TCP/853.
- Go certificate validation required `SSL_CERT_FILE=$PREFIX/etc/tls/cert.pem`; with that set, the TLS certificate verified and queries succeeded.
- Cloudflare DoT port 853 timed out on the current carrier path; Google DoT was reachable. There is no plaintext fallback in the staged dnsmasq configuration.
- The hosts test `adservice.google.com` returned `0.0.0.0`; `example.com` resolved upstream.

### IPv4 REDIRECT — end-to-end after DoT integration

A raw DNS query was issued from the netd domain to `1.1.1.1:53`, not to the local resolver. The dedicated IPv4 REDIRECT chain delivered it to dnsmasq, which matched the deployed hosts file and returned the block response.

Observed response:
- transaction ID: `0x1234`;
- DNS RCODE: 0;
- answer count: 1;
- A record: `0.0.0.0`;
- response length: 54 bytes.

dnsmasq logged `query[A] adservice.google.com` from the device's cellular source address and `/system/etc/hosts ... is 0.0.0.0`. This verifies the active IPv4 interception path after switching dnsmasq's upstream to DoT.

### IPv6 resolver service

The production dnsmasq configuration was updated to:

`listen-address=127.0.0.1,::1`

Both IPv6 UDP and TCP were tested against `[::1]:5353`:
- UDP `adservice.google.com` returned `0.0.0.0`.
- TCP `example.com` returned RCODE 0 and two A answers.
- Equivalent IPv4 TCP queries also succeeded.

This establishes an IPv6-capable local resolver endpoint and encrypted upstream. It does **not** mean external IPv6 DNS traffic is transparently intercepted.

## IPv6 interception barriers

Read-only kernel/module inventory:
- IPv6 mangle, raw, and filter tables exist.
- IPv6 NAT is not built: `CONFIG_IP6_NF_NAT` is unset; no matching `ip6table_nat` module was found in the inspected module paths.
- The TPROXY target is available in ip6tables, but an actual insertion into the local `OUTPUT` chain returned `EINVAL`. The temporary test rule was not retained.
- No IPv6 firewall rule, fwmark, policy rule, or route was installed.

The conventional TPROXY path is PREROUTING. Locally generated OUTPUT traffic would need a separately validated mark + policy-routing path and a transparent IPv6 socket that preserves the original destination address as the reply source.

A custom C helper launched as a DEXEC child was killed with SIGKILL even after temporary file-label experiments. The generic DEXEC wrapper now correctly reports a child signal and refuses to retry after a child starts. No attempt was made to bypass the SELinux entrypoint restriction. The remaining IPv6 transparent-socket work must use a supported system entrypoint/service path or another documented kernel-supported mechanism.

A dnsmasq config using `listen-address=::` was rejected by this Android dnsmasq build; `listen-address=::1` is accepted and verified.

## DEXEC stability and shell integration

The separate stable binary is `$HOME/dirtyinit-stable-v2`; the original `$HOME/dirtyinit` is preserved.

Stable-v2 SHA-256:
`e2e43325bc77d21e06cfc106bfb6af11e2afc0a630b8ad325c5af8cd3f1c1205`

The updated source build:
- validates exec-context readback and fails closed on mismatch;
- clears stale exec context before a new DEXEC;
- checks exec request/response I/O;
- propagates real child exit codes, signals, and timeout 124;
- preserves argv boundaries in direct command mode;
- propagates nonzero status through top-level command/file modes.

Tests:
- explicit netd shell exited 0;
- child exit 23 was returned to Termux as 23;
- a following successful netd invocation worked;
- auto-label `/system/bin/id` transitioned to toolbox and exited 0;
- `dexec-safe.sh` passed exit-0, exit-23, and argument-with-spaces tests;
- the wrapper caps retries at 12 and does not retry after a child has started;
- the `~/init` hook exports the stable DEXEC binary and `~/bin` path; optional `~/init --dns` starts the resolver stack. The hook passed `bash -n`; the resolver orchestrator was tested directly.

### Startup orchestration repair

The dnsproxy PID file originally captured a launcher PID rather than the actual listener PID after process detachment. The start/stop scripts now discover the live listener through `netstat -anp`, record the actual dnsproxy PID, and avoid the `pipefail`/SIGPIPE issue by letting awk consume the complete netstat stream. The full `broccoli-dns/start.sh` orchestrator then completed with `BROCCOLI_DNS_START_VERIFIED`.

## Preservation

- Existing `/system/etc/hosts` content was not edited.
- Android Private DNS settings were not changed.
- IPv6 was not disabled.
- No IPv6 interception rule or route is active.
- The dedicated IPv4 Broccoli chain remains active and reversible.
- No unrelated firewall chains were changed.

## Next checkpoint

1. Continue with the Android native resolver configuration path only if it can preserve the user's Private DNS policy.
2. Find a supported system service/entrypoint that can create the required transparent IPv6 socket; do not bypass SELinux or retry a child that has already started.
3. Test any IPv6 mark/policy-routing changes with an impossible-match rule first, then end-to-end query/response source verification, and always roll back.


## 2026-12-17 19:20 — additional validation and resolver-path findings

### IPv4 TCP and UDP interception after DoT

Both transport protocols now have independent netd-domain end-to-end tests against external DNS server `1.1.1.1:53`:

- UDP query ID `0x1234`: 54-byte DNS response, RCODE 0, one A answer, `0.0.0.0`.
- TCP query ID `0x4321`: 56-byte DNS-over-TCP frame (54-byte DNS message), RCODE 0, one A answer, `0.0.0.0`.

The dnsmasq log recorded the intercepted `adservice.google.com` query and hosts-file answer. This confirms the active IPv4 REDIRECT path for both UDP and TCP after dnsmasq's upstream was changed to DNS-over-TLS.

### IPv6 loopback endpoint

The updated production configuration `listen-address=127.0.0.1,::1` passed validation. Tests against `[::1]:5353` passed:
- UDP query for `adservice.google.com` returned `0.0.0.0`.
- TCP query for `example.com` returned RCODE 0 with two A answers.

This is a functional IPv6 local resolver endpoint. It does not transparently redirect arbitrary external IPv6 DNS traffic.

### Native Android resolver route — read-only investigation only

- The read-only `IDnsResolver.getResolverInfo` Binder transaction previously succeeded for netId 114 and returned active DNS servers plus a non-empty TLS-server list.
- `ndc resolver help`, `ndc resolver getnetdns 114`, and `ndc resolver status` were killed through the current shell/netd execution path.
- Attempts to read `private_dns_mode` and `private_dns_specifier` through the shell settings command were also killed.
- `IDnsResolver.setResolverConfiguration` takes a `ResolverParamsParcel` containing plain DNS servers and TLS-related fields. The read-only result does not expose the TLS hostname (`tlsName`). A partial parcel write could clear or misconfigure the existing Private DNS path.
- No resolver configuration, Private DNS setting, or per-network DNS server was changed.

Reference: [Android 15 IDnsResolver.aidl](https://android.googlesource.com/platform/packages/modules/DnsResolver/+/refs/tags/android-security-15.0.0_r14/binder/android/net/IDnsResolver.aidl). The setter is permission-gated and is not being invoked without a complete, restorable snapshot.

### IPv6 interception status

- IPv6 NAT is not built (`CONFIG_IP6_NF_NAT` unset); no matching `ip6table_nat` module was found.
- An actual TPROXY insertion into local `OUTPUT` returned `EINVAL`; the temporary test was removed.
- A custom C transparent-socket helper was killed with SIGKILL through DEXEC even after temporary entrypoint-label tests. The safe wrapper reports the signal and stops; no retry or SELinux bypass was attempted.
- No IPv6 mark, policy rule, route, or interception chain is active.
- The IPv6 loopback resolver is active and verified. Transparent interception of arbitrary external IPv6 DNS remains unresolved.

No hosts content, Private DNS, IPv6 enablement, or unrelated firewall state was modified.
