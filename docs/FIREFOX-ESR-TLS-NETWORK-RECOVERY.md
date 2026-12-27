# Firefox ESR TLS/SSL and Network Recovery

**Status:** `PROPOSED` runbook; live-device diagnosis and repair are `NOT_PROVEN` until RDC commands complete and Firefox passes the acceptance checks below. Do not interpret this document as evidence that TLS is currently fixed.

**Target:** Kali NetHunter rootfs on Samsung SM-A146U, launched from Termux.  
**Scope:** Restore ordinary outbound HTTPS for Firefox ESR without weakening certificate validation, bypassing TLS errors, or disturbing the working Android/Termux network stack.

## Engineering priorities

1. Preserve valid TLS certificate-chain and hostname verification.
2. Establish the lower network layers in order: interface/route, DNS, TCP/443, TLS handshake, CA validation, then Firefox profile/proxy behavior.
3. Preserve the existing Android hosts/DNS overlay and Kali bind-mount design unless tests identify a specific defect.
4. Keep changes scoped to Kali. Do not globally disable IPv6, firewall rules, SELinux, certificate checks, or browser security.
5. Record every mutation, backup changed files, and verify with both OpenSSL/cURL and Firefox ESR.

## Known historical architecture

The integrated manual bootstrap is `~/init`; `~/initrdknh` is the existing manual post-reboot coordinator. The DNS/hosts work has an explicit dependency order: DISU broker before the DNS listener. Existing Git history records the DNS mount and Kali-attach work (including commit `b8c9ebe07b145cc45f1128d147eee97786e52ae0`) and the correction to DISU-before-DNS ordering (commit `f5e3fb91faf01770e454d7c446a4b2832e8c5c9f`). Do not replace that architecture as a first response to a browser TLS symptom.

The Android hosts bind mount can affect hostname-to-address resolution in Kali if Kali sees the same mounted file and resolver path. It does **not** itself provide a CA trust store, repair TLS, configure a proxy, or prove that Kali's DNS resolver is using the intended listener.

## Required evidence collection (read-only first)

Run inside the Kali rootfs after the normal manual initialization:

```sh
date -u
id
ip -brief address
ip route
cat /etc/resolv.conf
getent ahosts example.com
getent ahosts mozilla.org
env | grep -iE '(^|_)https?_proxy|no_proxy|SSL_CERT|CURL_CA_BUNDLE' || true
command -v firefox-esr
firefox-esr --version
dpkg-query -W -f='${db:Status-Abbrev} ${Version}\n' ca-certificates openssl curl 2>/dev/null
ls -l /etc/ssl/certs/ca-certificates.crt
```

Then isolate each layer:

```sh
# TCP reachability (does not validate TLS)
timeout 8 bash -c '</dev/tcp/1.1.1.1/443' && echo TCP443_PASS || echo TCP443_FAIL

# TLS handshake and certificate verification
openssl s_client -connect example.com:443 -servername example.com -verify_return_error </dev/null

# HTTPS with the system CA bundle and hostname verification
curl -Iv --connect-timeout 8 --max-time 15 https://example.com/
curl -Iv --connect-timeout 8 --max-time 15 https://www.mozilla.org/
```

Interpretation:
- No default route or TCP/443 failure: routing, tethering, firewall, or upstream reachability; not a CA-store problem.
- DNS lookup failure while TCP to a known IP succeeds: resolver/DNS path problem.
- TCP succeeds but OpenSSL reports issuer/chain/expiry/hostname errors: certificate/time/trust-store problem.
- OpenSSL and cURL succeed but Firefox fails: inspect Firefox proxy settings, profile preferences, enterprise policies, and NSS database.
- All checks succeed: capture the exact Firefox error and timestamp; do not make speculative system changes.

## Safe, scoped repair sequence

Only apply the repair corresponding to the observed failing layer.

### 1. System clock

A materially incorrect device clock invalidates otherwise valid certificates. Confirm UTC time first. Correct the Android/device clock through supported system settings; do not falsify certificate dates or weaken verification.

### 2. Kali CA trust store

If the system CA bundle is missing, stale, or damaged **and package access is available**, use Kali's package manager:

```sh
apt-get update
apt-get install --reinstall ca-certificates openssl
update-ca-certificates
```

Verify:

```sh
test -s /etc/ssl/certs/ca-certificates.crt
openssl verify -CAfile /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
curl -Iv https://example.com/
```

Do not import arbitrary certificates, copy private keys, or trust a proxy interception CA unless its ownership and purpose are independently verified and explicitly authorized.

### 3. Proxy configuration

Inspect both shell environment and Firefox settings. Remove only stale or unreachable proxy values after recording them. Prefer Firefox's normal system/no-proxy configuration when no explicit proxy is required. Do not set a public proxy as a workaround.

### 4. Firefox ESR

Check `about:config`, `about:policies`, and connection settings. Preserve certificate validation. Ensure TLS 1.2/1.3 are enabled and do not lower the minimum TLS version. Do not set `security.enterprise_roots.enabled`, `security.tls.insecure_fallback_hosts`, or certificate-exception preferences as a blind fix. Test with a clean temporary profile only after recording the original profile state; do not delete or overwrite the user's profile.

### 5. DNS and IPv6

Compare `getent`, `curl -4`, and `curl -6` results. Do not disable IPv6 globally merely because one address family fails. Correct the specific resolver or route issue while preserving the established DISU-before-DNS startup dependency and current hosts/DNS mounts.

## Acceptance criteria

Mark the repair `VERIFIED_BY_EXECUTION` only after all applicable checks pass:

- [ ] Kali has a valid default route.
- [ ] DNS resolves at least `example.com` and `www.mozilla.org`.
- [ ] TCP/443 connects.
- [ ] OpenSSL completes TLS with certificate verification enabled and no verification error.
- [ ] cURL completes HTTPS requests without `-k` / `--insecure`.
- [ ] Firefox ESR opens HTTPS sites without a certificate warning or connection error.
- [ ] Firefox ESR remains functional after a controlled Kali reinitialization; reboot persistence is a separate test.
- [ ] No TLS verification bypass, global firewall disable, or destructive profile reset was used.

## Current execution ledger

| Item | Status | Evidence |
|---|---|---|
| Existing integrated manual bootstrap and DNS dependency history reviewed | `SOURCE_DOCUMENTED` | Repository README and commits listed above |
| Live RDC network/TLS diagnostics | `NOT_PROVEN` | RDC command submitted; remote result has not returned |
| Kali CA bundle and package state | `NOT_PROVEN` | Awaiting live device output |
| Firefox proxy/profile state | `NOT_PROVEN` | Awaiting live device output |
| TLS repair applied | `NOT_PROVEN` | No unverified mutation authorized |
| Firefox HTTPS acceptance | `NOT_PROVEN` | Requires browser-level test |

**Next action:** Resume the outstanding RDC diagnostic call, collect its output, and change only the layer proven defective. Update this ledger with exact command output, timestamps, changed-file backups, and SHA-256 hashes. Never report a successful fix based solely on package installation or a successful ping.
