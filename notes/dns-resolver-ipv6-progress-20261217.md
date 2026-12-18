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
