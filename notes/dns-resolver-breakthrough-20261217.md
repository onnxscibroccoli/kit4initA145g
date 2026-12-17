# DNS resolver engineering breakthrough — 2026-12-17

**Device:** Samsung Galaxy A14 5G, SM-A146U, Android 15  
**RDC device:** localhost, ID `566d623e-df45-4b16-b2be-4cbd08567a49`  
**Status:** IPv4 DNS interception proven in a narrow temporary test and rolled back. Production IPv4 scripts are staged, not applied. IPv6 TPROXY target parsing is supported, but a transparent socket helper remains unresolved. No production DNS service or firewall rule is active.

This continuation supersedes the 17:44 status in the earlier chronological log, which reported that dexec and firewall inspection were still blocked.

## 1. DirtyInit dexec execution recovered

The original installed `$HOME/dirtyinit` binary remains unchanged:

- SHA-256: `86969ed607e122f79edee3417663f27096fb77e2b016c48d2049ce7d754b00b2`
- ELF has no PT_INTERP segment (static).

A separate build from the checked-out DirtyInit source now works for the tested domain-execution path:

- Source HEAD: `0b00e38ae18842910a79c4156ee9bda07b8abaf5`
- Commit message: `dirtyinit.c: fix sockp->sock typo in exit FLAG_EXIT call`
- New binary: `$HOME/dirtyinit-source-build`
- SHA-256: `6a3909006426287f6bc84a63824eda7aed5c896ac8df84d8f750f38a5ff79714`
- ELF interpreter: `/system/bin/linker64` (dynamic).

The new binary successfully ran `dexec -d netd /system/bin/sh <script>`, returned an observable child exit status, and wrote verification files. The prior 12-attempt tests against the old installed binary returned 139. Because the old and new builds differ in both source/build and static-vs-dynamic linking, the exact single cause has not been isolated. Do not overwrite the original binary yet.

A bounded wrapper, `scripts/dexec-netd-script.sh` in the artifact bundle, was corrected to:
- cap execution at 12 attempts;
- write each attempt's stdout/stderr to a file (not command substitution);
- verify both the dexec child exit result and a marker in the remote status file;
- stop immediately after verified success.

The final wrapper ran the firewall write/rollback test successfully on its first attempt. Wrapper SHA-256: `cca19e47549483161ab089f66c23604043b2762ca02fbb0bafdb222ab7c449b7`.

## 2. Firewall baseline captured and preservation proven

The netd-domain read-only snapshot script successfully ran `iptables-save` and `ip6tables-save`.

| Snapshot | SHA-256 |
|---|---|
| IPv4 baseline | `5a8267aeef52055fd4a0ef6114001f18dff6f910b8f73a981680deaa932888e2` |
| IPv6 baseline | `e2bc5d2aec41e9f52d7ea123bcc2f107588ed5f3c37cc9c968c13a3481f25158` |
| IPv4 post-test | `6ab5be7304212e17a8251e54f49ce2406dc44a6ac834391d80f8dd77dae6feb0` |
| IPv6 post-test | `d13cf30927999eb7340d3a52a7c873e1f726683ec9a14fd82a4a40dcb09bb04b` |

A counter/comment-normalized comparison found:
- IPv4: 176 baseline lines, 176 post-test lines, identical.
- IPv6: 163 baseline lines, 163 post-test lines, identical.

The post-test status file confirms:
- no dnsmasq PID;
- no UDP listener on 127.0.0.1:5353;
- no `BRCL` chain in IPv4 NAT;
- no `BRCL` chain in IPv6 mangle.

The write/rollback test created and removed only its dedicated temporary chain. The v4 `iptables-restore --test --noflush` candidate passed with return code 0 and confirmed no mutation.

## 3. IPv4 DNS interception proven end-to-end

The Android `/system/bin/dnsmasq` test instance ran as Termux UID 10347 on 127.0.0.1:5353. The isolated resolver test returned:
- `broccoli-test.invalid -> 0.0.0.0`;
- successful upstream resolution for external names.

A second, narrowly scoped test installed a temporary chain named `BRCL_DNS4_PROBE`. It:
- excluded resolver UID 10347 to prevent forwarding loops;
- excluded 127.0.0.0/8;
- redirected only UDP DNS traffic addressed to 1.1.1.1:53 to local port 5353.

A netd-domain process sent a raw DNS query for `www.iana.org` to 1.1.1.1:53. The query reached dnsmasq, which forwarded it upstream and returned a valid response:
- transaction ID: `0xb17f`;
- DNS RCODE: 0;
- answer records: 3;
- A records: `104.18.24.232`, `104.18.25.232`;
- response size: 107 bytes.

The probe log records `ROLLBACK_VERIFIED`. The temporary chain and OUTPUT hook were removed. The dnsmasq test process was stopped afterward.

This proves the IPv4 OUTPUT REDIRECT mechanism for plain UDP/53 traffic. It does not prove interception of Android's normal resolver path or encrypted DNS.

## 4. IPv6 status

- The kernel has no IPv6 NAT table in `/proc/net/ip6_tables_names`.
- `ip6tables-restore --test --noflush` accepted the IPv6 mangle/TPROXY probe rules with return code 0; the dry run confirmed no mutation.
- TPROXY requires a socket configured with `IPV6_TRANSPARENT`. Both dynamic and static one-shot probe binaries were killed by SIGKILL when launched through the current dexec execution path. The temporary test-file SELinux labels were restored, and the probe binaries were removed.
- No IPv6 TPROXY rule, policy-routing rule, or transparent listener was installed.

**IPv6 interception is not complete.** The TPROXY target is available, but the transparent socket helper still needs a supported execution path and a separate end-to-end test.

## 5. Android DNS Resolver Binder inspection

A supported read-only Binder route was found from the netd SELinux domain:

- `service check dnsresolver` succeeds from `u:r:netd:s0`.
- Descriptor: `android.net.IDnsResolver`.
- `isAlive` returns true.
- AIDL transaction 4 (`getResolverInfo`) returns useful data when the six out-array placeholders are supplied as `i32 0`; omitting them returned “No data available”.

The active default network is netId 114 on cellular interface `rmnet1`. The resolver reports these DNS servers:

- `2001:4888:12:ff00:106:d::`
- `198.224.186.135`
- `2001:4888:13:ff00:123:d::`
- `198.224.187.135`

The resolver also reports a non-empty TLS-server array containing those DNS endpoint addresses. This establishes that a DNS-over-TLS-capable path is configured. The resolver-info method does not return the TLS hostname, and the explicit Private DNS mode was not recovered; therefore this log does not label the mode as strict or opportunistic.

The Android 15 AIDL reference is [IDnsResolver.aidl](https://android.googlesource.com/platform/packages/modules/DnsResolver/+/refs/tags/android-security-15.0.0_r14/binder/android/net/IDnsResolver.aidl).

**Operational consequence:** port-53 REDIRECT does not intercept DNS-over-TLS on port 853. Do not disable or rewrite Private DNS as a workaround. The approved system hosts file remains the primary blocking path for system-resolver lookups.

## 6. Production configuration staged, not deployed

The following files are staged under `$HOME/broccoli-dns/` and mirrored under `/data/local/tmp/broccoli-dns/`:

- production `dnsmasq.conf`: loopback 127.0.0.1:5353, upstreams 1.1.1.1 and 9.9.9.9, cache size 10000, no system hosts, query logging;
- `approved.hosts`: comment-only placeholder;
- Termux start/stop scripts;
- IPv4 apply and rollback scripts;
- IPv4 candidate rules;
- IPv6 TPROXY probe rules.

Validation:
- production dnsmasq configuration test passed;
- Termux service scripts passed `bash -n`;
- firewall scripts passed `sh -n`;
- the IPv4 apply guard was run with dnsmasq stopped and failed closed before any rule change;
- the rollback script was tested in the already-absent state and verified no chain/hook remained.

The production dnsmasq service was not started. The production IPv4 apply script was not run. The hosts candidate remains unapproved and was not copied into `approved.hosts`.

## 7. Preservation record

No production firewall rule is active. No dnsmasq process or port-5353 listener remains. The normalized v4/v6 rulesets match the captured baseline. No content change was made to the existing system hosts file, no Private DNS setting was changed, IPv6 was not disabled, and no system partition was modified.

The pre-existing netd PID 836 and its iptables-restore child PID 860 were not signalled, modified, or written to.

## 8. Next steps

1. Keep the current state unchanged until the actual hosts candidate is reviewed and explicitly approved.
2. After approval, install only the approved hosts file using the established file-level bind path, then verify the mounted file contents.
3. If plain DNS interception is separately authorized, start the staged dnsmasq service and execute `apply-v4.sh` through the bounded wrapper. Use `rollback-v4.sh` to remove only the dedicated chain.
4. Continue IPv6 work separately; do not claim full interception until a transparent socket or supported resolver path passes an end-to-end test.

## Artifact bundle

The 39-file audit bundle contains scripts, logs, baseline/post-test snapshots, and a SHA-256 manifest:

- `artifacts/dns-resolver-20261217.tar.gz`
- `artifacts/dns-resolver-20261217.manifest.sha256`

Archive SHA-256: `eedd9d126c878994e0451a804d85caca20e539ed13e451c3db9ebac80d489d27`  
Manifest SHA-256: `421fc49d131e480a7227e3be349769c280d6962b4327860ca38ebef7250b9bb3`
