# DNS transport hardening — 2026-12-28

## Status

**VERIFIED_BY_EXECUTION on the current SM-A146U boot and active cellular route.** Wi-Fi behavior and post-reboot persistence remain **NOT_PROVEN**. No package was installed, no Android Private DNS setting was changed, and the approved hosts file was not modified.

## Observed Firefox failure

The live Firefox ESR window showed three `Server Not Found` pages:
- `www.weymouth.ma.us/1552/Libraries`
- `support.mozilla.org` (Firefox's own server-not-found help page)
- `www.kali.org/tools/`

At the time of follow-up, Kali's resolver and HTTPS tests could resolve and reach these sites, and clicking Firefox's **Try Again** control loaded the pages. The error state was therefore real, but a single failed lookup was not sufficient to prove a permanent network outage.

The deployed dnsproxy service had one upstream: `tls://dns.google` on TCP/853. Earlier resolver notes recorded Cloudflare DoT/853 timeouts on this carrier and an initial Google DoT certificate-verification failure before the Termux CA bundle was explicitly supplied. This left the runtime dependent on one DoT endpoint/port. That is a plausible intermittent DNS failure mode; it is not asserted as the sole cause of every Firefox error.

## Minimal transport correction

Kept the existing listener and filtering topology unchanged:

```text
Kali resolver :53
    -> dnsmasq filtering listener :5353 / approved hosts
    -> dnsproxy :5354
    -> Google DoH + Cloudflare DoH in parallel over HTTPS/443
```

dnsproxy now uses:
- `https://dns.google/dns-query`
- `https://cloudflare-dns.com/dns-query`
- `--upstream-mode=parallel`
- Bootstrap resolvers `8.8.8.8:53` and `1.1.1.1:53`
- `SSL_CERT_FILE=$PREFIX/etc/tls/cert.pem`

No `--insecure` or `--doh-insecure-enabled` option is used. TLS certificate verification remains enabled. The filtering dnsmasq continues to use local port 5354 as its only upstream; the Kali port-53 listener and netd redirect were not reconfigured.

The runtime runit service was updated and only `broccoli-dnsproxy` was restarted. dnsmasq, RustDesk, VNC, XFCE and Firefox were not restarted or killed.

## Validation results

- Google DoH endpoint tested independently: valid DNS response, RCODE 0, one A answer.
- Cloudflare DoH endpoint tested independently: valid DNS response, RCODE 0, one A answer.
- Parallel Google + Cloudflare DoH test: **12/12** DNS queries passed.
- After live service restart:
  - dnsproxy port 5354: **8/8** successful answers.
  - filtering dnsmasq port 5353: **8/8** successful answers.
  - Kali dnsmasq port 53: **8/8** successful answers.
  - `adservice.google.com` returned `0.0.0.0` for A and `::` for AAAA on ports 5353 and 53; ordinary `example.com` A and AAAA answers resolved.
- Certificate-verified HTTPS returned HTTP 200 for `www.weymouth.ma.us`, `support.mozilla.org`, `www.kali.org`, `example.com`, and `www.google.com`.
- Firefox's Weymouth Libraries tab loaded after retry. A five-cycle browser reload soak retained the loaded Weymouth page title for all five cycles; DNS resolved and HTTPS returned 200 on every cycle (**5/5**). A subsequent ~60-second dwell sampler recorded six consecutive samples with the same loaded Firefox title, successful DNS resolution, and HTTPS HTTP 200 (**6/6**). The Mozilla Support `Server Not Found - Troubleshoot connection problems` article was confirmed to be a successfully loaded help page (not a Firefox error screen) and passed five reload cycles with DNS and HTTPS HTTP 200 (**5/5**). The Kali Tools page also passed five reload cycles with DNS and HTTPS HTTP 200 (**5/5**).
- `sh -n` passed for both active runit scripts; `bash -n` passed for the DNS proxy launcher and runit installer; dnsmasq configuration validation passed.
- The approved hosts SHA-256 was not changed. The hosts-block test remained successful.

## Second defect: PRoot resolver file had no usable failover

The latest GitHub branch already documented a local-first resolver policy with `1.1.1.1` and `1.0.0.1` as fallback. However, the live `kit-nethunter` PRoot launcher rewrote its managed `/etc/resolv.conf` bind source to only `127.0.0.1` plus `::1`. The live Kali port-53 listener is IPv4 loopback only, so `::1` was not a valid secondary resolver. The generated PRoot file therefore discarded the documented public fallback, even though the rootfs `/etc/resolv.conf` still contained public nameservers. This was a concrete failover mismatch and a likely contributor to intermittent Firefox `Server Not Found` failures when the local DNS listener was briefly unavailable.

Corrected both `scripts/kit-nethunter` and `scripts/kit-nethunter-root-helper`: with the default local DNS primary they now write `127.0.0.1`, then `1.1.1.1`, then `1.0.0.1`; the dead `::1` entry is removed. Explicit `KIT_NH_DNS_SERVER` overrides remain respected. The live managed PRoot resolver file was updated in place, preserving the existing bind-mounted inode, and the next PRoot launch regenerated the same three-line resolver configuration.

A controlled fallback test used an intentionally unreachable primary (`127.0.0.2`) followed by `1.1.1.1` and `1.0.0.1`. Kali successfully resolved `example.com`, completed certificate-verified HTTPS with HTTP 200, and still resolved `adservice.google.com` to `0.0.0.0` because NSS checks the approved hosts file before DNS. The updated `scripts/test-kit-nethunter.sh` BIST passed, including exact resolver ordering, absence of `::1`, and explicit DNS override behavior.

## Files and rollback

Timestamped, byte-preserving backups were created with suffix `pre-doh-20261228T212622Z` for:
- Termux runit `broccoli-dnsproxy/run`
- Termux runit `broccoli-dnsmasq/run`
- `kit4initA145g/scripts/start-dnsproxy.sh`
- `kit4initA145g/scripts/install-broccoli-dns-runit.sh`
- `broccoli-dns/dnsmasq.conf`
- `kit4initA145g/README.md`

Additional resolver-failover backups (suffix `pre-resolver-fallback-20261228T213620Z`) for `kit4initA145g-rustdesk/scripts/kit-nethunter`, `kit-nethunter-root-helper`, `test-kit-nethunter.sh`, and its README are stored under `$HOME/.cache/broccoli-doh-test/backups`. The original managed PRoot resolver file is backed up as `resolv.conf.pre-fallback-20261228T213620Z` in the same directory.

Each backup SHA-256 matched the original file at backup time. The active runit service can be rolled back by restoring its corresponding `run.pre-doh-20261228T212622Z` backup and restarting only that service. The matching source/installer backups preserve the previous DoT launch configuration.

## Firefox sandbox boundary

The Firefox launcher still sets `MOZ_DISABLE_CONTENT_SANDBOX=1`, `MOZ_DISABLE_RDD_SANDBOX=1`, and `MOZ_DISABLE_SOCKET_PROCESS_SANDBOX=1`. This is an existing PRoot compatibility workaround; the launcher documents that the default content sandbox crashes in this Android PRoot runtime. The Firefox UI therefore displays its reduced-security sandbox warning. A read-only `unshare -Ur` probe inside Kali failed with `Invalid argument`; the user-namespace sysctl was unavailable, and the PRoot process reported `NoNewPrivs=1` and `Seccomp=2`. I did not remove the workaround or restart Firefox because re-enabling the sandbox without a compatible user-namespace/seccomp path could crash the working browser. This is a separate security limitation, not the DNS failure fixed above.

## Remaining acceptance

- Wi-Fi path: **NOT_PROVEN** (no active Wi-Fi default route during testing).
- Reboot persistence: **NOT_PROVEN** (no reboot performed).
- Longer soak beyond the five reload cycles plus ~60-second dwell sampler: **NOT_PROVEN**.
- Latest memory snapshot was about 366 MiB MemAvailable and 8.6 MiB zRAM SwapFree; Firefox remained alive through the sampler. The sampled kernel/logcat window showed LMKD activity and `am_kill` entries for unrelated background Google-service processes, but no Firefox or RustDesk kill event. OOM-guard current-boot authorization remains a separate outstanding issue; its resource threshold was not lowered.
