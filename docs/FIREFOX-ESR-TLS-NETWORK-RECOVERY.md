# Firefox ESR TLS/SSL and Network Recovery

**Status:** `VERIFIED_BY_EXECUTION` for the current SM-A146U boot and current Kali PRoot/XFCE session. Controlled Kali reinitialization, reboot persistence, and Wi-Fi-path verification remain `NOT_PROVEN`. Firefox currently runs with its content/RDD/socket sandboxes disabled as a PRoot compatibility workaround; see the security qualification below.

**Target:** Kali NetHunter rootfs on Samsung SM-A146U, launched from Termux.  
**Scope:** Restore outbound HTTPS for Firefox ESR without weakening TLS certificate validation or disturbing the Android/Termux network stack.

## Engineering priorities

1. Preserve TLS certificate-chain and hostname verification.
2. Test layers in order: interface/route, DNS, TCP, TLS, CA validation, then Firefox proxy/profile.
3. Preserve the existing Android hosts/DNS overlay and Kali bind-mount design unless evidence identifies a defect.
4. Keep changes scoped to Kali. Do not globally disable IPv6, firewall rules, SELinux, certificate checks, or the Android network stack.
5. Back up changed files and verify with OpenSSL, cURL, and Firefox ESR.
6. Treat the PRoot Firefox sandbox workaround as a documented security trade-off, not as a fully hardened browser configuration.

## Known historical architecture

The integrated manual bootstrap is `~/init`; `~/initrdknh` is the existing manual post-reboot coordinator. The DNS/hosts work has an explicit dependency order: DISU broker before the DNS listener. Git history records DNS mount/Kali-attach work (commit `b8c9ebe07b145cc45f1128d147eee97786e52ae0`) and the correction to DISU-before-DNS ordering (commit `f5e3fb91faf01770e454d7c446a4b2832e8c5c9f`). Do not replace that architecture as a first response to a browser TLS symptom.

The Android hosts bind mount can affect name resolution in Kali if Kali sees the same mounted file and resolver path. It does **not** provide a CA trust store, repair TLS, configure a proxy, or prove that Kali's DNS resolver uses the intended listener.

## Required evidence collection (read-only first)

Run inside Kali after the normal manual initialization:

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

Isolate each layer:

```sh
# TCP reachability only; this does not validate TLS.
timeout 8 bash -c '</dev/tcp/1.1.1.1/443' && echo TCP443_PASS || echo TCP443_FAIL

# TLS handshake with SNI and certificate verification enabled.
openssl s_client -connect example.com:443 -servername example.com -verify_return_error </dev/null

# HTTPS with system CA and hostname verification; never add -k/--insecure.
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

Apply only the repair corresponding to the observed failing layer.

### 1. System clock

A materially incorrect device clock invalidates otherwise valid certificates. Confirm UTC time first. Correct the Android/device clock through supported system settings; do not falsify certificate dates or weaken verification.

### 2. Kali CA trust store

If the system CA bundle is missing, stale, or damaged **and package access is available**:

```sh
apt-get update
apt-get install --reinstall ca-certificates openssl
update-ca-certificates
```

Then verify:

```sh
test -s /etc/ssl/certs/ca-certificates.crt
openssl s_client -connect example.com:443 -servername example.com -verify_return_error </dev/null
curl -Iv https://example.com/
```

Do not import arbitrary certificates, copy private keys, or trust a proxy interception CA unless its ownership and purpose are independently verified and explicitly authorized.

### 3. Proxy configuration

Inspect shell environment and Firefox connection settings. Remove only stale or unreachable proxy values after recording them. Prefer Firefox's normal system/no-proxy configuration when no explicit proxy is required. Do not set a public proxy as a workaround.

### 4. Firefox ESR

Check `about:config`, `about:policies`, and connection settings. Preserve certificate validation. Ensure TLS 1.2/1.3 are enabled and do not lower the minimum TLS version. Do not set `security.enterprise_roots.enabled`, `security.tls.insecure_fallback_hosts`, or certificate-exception preferences as a blind fix. Test with a clean temporary profile only after recording the original profile state; do not delete or overwrite the user's profile.

### 5. DNS and IPv6

Compare `getent`, `curl -4`, and `curl -6` results. Do not disable IPv6 globally merely because one address family fails. Correct the specific resolver or route issue while preserving the established DISU-before-DNS startup dependency and current hosts/DNS mounts.

## Live RDC repair and verification — 2026-12-27

**Current-session result:** `VERIFIED_BY_EXECUTION`. All changes were limited to the Kali rootfs. RustDesk rendezvous/relay services and the existing X11 desktop were left running; no Android reboot, RustDesk restart, package installation, CA-store modification, or global network change was performed.

### Root cause

The Firefox profile and Xauthority files under `/tmp/kali-firefox-home` and its runtime directory were mode 0700/0600 but owned by guest UID/GID `100000:100000`. PRoot emulates guest UID 0/UID 100000, but filesystem access is still enforced by the Android host process UID `10347`; `runuser -u kali` inside PRoot does not change that host UID. The launcher therefore could not reliably inspect/use the profile and Xauthority files. A second failure was the launcher redirecting its log to a root-owned `/tmp/firefox-kali-launch.log`, which the Termux host process could not write.

### Applied repairs

- Reassigned ownership of `/tmp/kali-firefox-home` and `/tmp/runtime-kali-firefox` to the Termux host UID/GID `10347:10347`, preserving the private directory modes. The profile remains intact; no profile reset or deletion was performed.
- Updated `/usr/local/bin/firefox-kali` so profile/Xauthority preflight is evaluated as the Kali user, X11 window search/focus/URL typing runs with the Kali user's Xauthority, and the launch log is written under `$BROWSER_HOME/firefox-kali-launch.log`.
- Added the documented PRoot compatibility environment flags `MOZ_DISABLE_CONTENT_SANDBOX=1`, `MOZ_DISABLE_RDD_SANDBOX=1`, and `MOZ_DISABLE_SOCKET_PROCESS_SANDBOX=1`. The browser's TLS certificate verification remains enabled. Firefox displays its explicit warning that the security sandbox is disabled; this is a residual security limitation.
- Registered `/usr/local/bin/firefox-kali` as the default `x-www-browser` and `www-browser` alternative.
- The existing desktop shortcut `/root/Desktop/Firefox-ESR.desktop` and application entry `/usr/local/share/applications/firefox-kali.desktop` both point to `/usr/local/bin/firefox-kali`. Both pass `desktop-file-validate`.
- XDG defaults for `text/html`, `x-scheme-handler/http`, and `x-scheme-handler/https` resolve to `firefox-kali.desktop`. XFCE's `WebBrowser` helper resolves through `debian-sensible-browser`; `sensible-browser` and `xdg-open` successfully handed URLs to the running Firefox window when run with the active X11 environment.

### Network and browser evidence

Timestamp: `2026-12-27 06:48:39 UTC`.

- Kali resolver: `nameserver 127.0.0.1`, `nameserver ::1`.
- DNS resolved `example.com` and `www.mozilla.org`.
- IPv4 and IPv6 routes were present through the active cellular `rmnet1` interface; WLAN was down during this test.
- TCP/443: `TCP443_PASS`.
- OpenSSL: `Verification: OK`; `Verify return code: 0 (ok)`.
- cURL without `-k`/insecure flags:
  - `https://example.com`: HTTP 200, TLS verify result 0.
  - `https://www.mozilla.org`: HTTP 200, TLS verify result 0.
  - `https://api.ipify.org`: HTTP 200, TLS verify result 0.
  - IPv4 and IPv6 cURL tests both returned HTTP 200.
- Firefox ESR version: `Mozilla Firefox 153.8.0esr`.
- Visible Firefox GUI loaded Google, `api.ipify.org` (plain-text public-IP response), and Example Domain. Live screenshot evidence was captured on-device at `/tmp/firefox-google-current.png` and `/tmp/firefox-ipify-current.png`.
- Firefox profile settings use direct connection (`network.proxy.type=0`) and disable Firefox TRR/DoH (`network.trr.mode=5`); no proxy environment variables were set. A proxy was not needed because the PRoot resolver and direct HTTPS path passed.

### Changed-file backups and hashes

- Launcher: `/usr/local/bin/firefox-kali`
  - SHA-256: `c3d2cd82602b03a9f20fd5fcbce0cd40ee529f6743def3ccf3d905e74a7c0ec6`
- Pre-UID/Xauthority launcher backup: `/usr/local/bin/firefox-kali.pre-proot-uid-fix-20261227`
  - SHA-256: `630fe28e14a48ce6bc63104ccd16630e9abdf58ab3f09cf542f36002cc02940f`
- Pre-log-path launcher backup: `/usr/local/bin/firefox-kali.pre-logpath-fix-20261227`
  - SHA-256: `3d3713f39d197b95fb756238e87aa94c2dd5e348a7411a426dc18942a022c183`

### Residual gates

- `NOT_PROVEN`: Firefox after a controlled Kali reinitialization and after Android reboot.
- `NOT_PROVEN`: Wi-Fi-path verification. The active network during this run was cellular; both IP families passed on that path.
- `NOT_PROVEN`: Restoring Firefox's content/RDD/socket sandboxes under this PRoot/kernel combination. The current compatibility configuration works but is less secure than the normal sandboxed browser.
- No claim is made that reboot persistence or sandbox hardening is complete.

## Acceptance ledger

| Item | Status | Evidence |
|---|---|---|
| Existing manual bootstrap and DNS dependency history reviewed | `SOURCE_DOCUMENTED` | Repository history and commits listed above |
| Kali IPv4/IPv6 routes and DNS | `VERIFIED_BY_EXECUTION` | `ip route get`, `ip -6 route get`, `getent` |
| TCP/443 | `VERIFIED_BY_EXECUTION` | `TCP443_PASS` |
| TLS certificate verification | `VERIFIED_BY_EXECUTION` | OpenSSL verify return code 0; cURL TLS verify result 0 |
| cURL HTTPS on both IP families | `VERIFIED_BY_EXECUTION` | HTTP 200 for IPv4 and IPv6 |
| Firefox ESR HTTPS rendering | `VERIFIED_BY_EXECUTION` | Live GUI Google, api.ipify, and Example Domain pages |
| Desktop shortcut and desktop entry | `VERIFIED_BY_EXECUTION` | Both entries pass `desktop-file-validate` |
| HTTP/HTTPS/HTML default associations | `VERIFIED_BY_EXECUTION` | XDG MIME queries and browser alternatives resolve to wrapper |
| Controlled Kali reinitialization | `NOT_PROVEN` | Not run in this session |
| Android reboot persistence | `NOT_PROVEN` | Not run in this session |
| Wi-Fi transport | `NOT_PROVEN` | Cellular was active; WLAN was down |
| Normal Firefox sandbox under current PRoot | `VERIFIED_BY_EXECUTION` (fails) | Separate profile without sandbox flags produced repeated content-process SIGSEGV (signal 11); working session retained with compatibility flags |

**Next action:** Keep the working session intact. On a later authorized test, verify the launcher after a controlled Kali reinitialization and on Wi-Fi, do not remove the sandbox compatibility flags until a platform/PRoot/kernel change makes the sandbox-enabled content-process test pass. Do not remove the current working profile or disable TLS verification.


### Sandbox-enabled control test — 2026-12-27 06:52 UTC

A separate temporary profile was launched with `MOZ_DISABLE_CONTENT_SANDBOX`, `MOZ_DISABLE_RDD_SANDBOX`, and `MOZ_DISABLE_SOCKET_PROCESS_SANDBOX` all unset. Firefox parent PID 4220 started, but the log recorded repeated content-process exits on signal 11; the parent entered stopped state and did not complete a usable page-render test. Only the test process and its direct children were terminated. The test profile and XWD capture were removed; the failure log was retained at `/tmp/kali-firefox-home/firefox-sandbox-test.log` (SHA-256 `0af05fb77acc9bc740928c5813c5f78fffc0614a5f9ea0f340d10e27b5923eca`). The original working Firefox process (PID 21650) remained running and subsequently rendered the Kali Docs page. This confirms that the sandbox flags are currently required for stable Firefox GUI operation under this PRoot/kernel combination.

## RDC follow-up — 2026-12-29

**Status: PARTIALLY_RESOLVED.** This follow-up does not supersede the 2026-12-27 evidence above. The desktop shortcut's end-to-end launch is still **NOT_PROVEN**.

### Current boot diagnosis

RDC inspected the live rootfs at `/data/local/tmp/kali/rootfs`. The deployed files are present:

- `/usr/local/bin/firefox-kali`
- `/usr/local/share/applications/firefox-kali.desktop`
- `/root/Desktop/Firefox-ESR.desktop`

The current launch log contained:

```text
Invalid MIT-MAGIC-COOKIE-1 key
Error: cannot open display: :1.0
```

This is direct evidence of an X11 authorization-cookie mismatch in the attempted launch, not evidence of a TLS or DNS regression.

The RustDesk desktop supervisor also reported `RUSTDESK_GUI=NOT_RUNNING` while the VNC/X11 status checks were otherwise ready. Running the existing `kit4initA145g-rustdesk/scripts/nethunter-rustdesk-start.sh start` reconciled the GUI successfully:

- `RUSTDESK_GUI=STARTED`
- `RUSTDESK_GUI=RUNNING`
- `RUSTDESK_DESKTOP_START=PASS`
- command exit status 0

No RustDesk server restart or network configuration change was performed.

### Xauthority refresh

The active cookie was copied from Kali `/root/.Xauthority` to `/tmp/kali-firefox-home/.Xauthority`, with host UID/GID 10347 and mode 0600. A privileged Kali X11 probe using that file returned `X11_AUTH_RC=0`. This verifies that the refreshed cookie is accepted by the active X server.

A direct chroot Firefox launch probe was then rejected because `runuser -u kali` could not execute the launcher's `test` preflight (permission denied). That probe is outside the supported PRoot execution path and is not a valid end-to-end Firefox launch test. The supported DISU-authorized PRoot launch, visible rendering, and shortcut click remain unverified.

### Installer consistency defect

RDC inspection found that the Termux-side `install-firefox-kali.sh` currently writes an application entry named `firefox-esr-kali.desktop`, while the deployed application entry and MIME defaults use `firefox-kali.desktop`. A reinstall can therefore produce inconsistent application IDs and stale MIME associations. Normalize the installer to the deployed canonical ID and add a regression test before claiming reproducible installation.

### Updated acceptance ledger

| Item | Status | Evidence |
|---|---|---|
| Current launch error classified | `VERIFIED_BY_EXECUTION` | Launch log reports invalid MIT-MAGIC-COOKIE and cannot open display |
| RustDesk GUI supervisor reconciled | `VERIFIED_BY_EXECUTION` | GUI STARTED/RUNNING; desktop start PASS |
| Refreshed Xauthority accepted by active X server | `VERIFIED_BY_EXECUTION` | Privileged `xdpyinfo` returned exit 0 |
| Supported PRoot Firefox launch | `NOT_PROVEN` | Direct chroot probe is not equivalent and failed at runuser preflight |
| Visible Firefox rendering from desktop shortcut | `NOT_PROVEN` | No successful click/visible-window evidence in this follow-up |
| HTTP/HTTPS/HTML associations after reinstall | `NOT_PROVEN` | Installer/application-ID mismatch identified |
| Installer filename consistency repaired and tested | `NOT_PROVEN` | Repair not yet applied |

**Next engineering gates:** complete a supported PRoot launch through the existing DISU-authorized path; verify the shortcut opens a visible Firefox ESR window and URL; normalize the installer desktop-entry filename and MIME defaults; add static regression tests for Xauthority refresh and desktop-entry consistency. Keep this PR draft and do not merge until the launch and shortcut gates pass. Preserve the existing Firefox profile and TLS certificate verification.
