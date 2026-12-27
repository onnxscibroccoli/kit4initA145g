# Firefox ESR / Android mobile-network diagnostics — 2026-12-26

## Status

**Kali rootfs network transport is verified. Firefox GUI page rendering over that transport is not yet verified.** Do not mark the Firefox browser issue resolved based on ICMP or curl alone.

## Device / execution context

- Device: Samsung Galaxy A14 5G, Android 15.
- Remote desktop: RustDesk GUI, X11 display :1, 1280x720.
- Kali rootfs: /data/local/tmp/kali/rootfs.
- Firefox ESR: 153.8.0esr, ARM64.
- Firefox profile: /tmp/firefox-root-home/profile.
- Existing Firefox process observed: PID 30704, with --no-remote --new-instance --profile /tmp/firefox-root-home/profile.
- RustDesk processes were not intentionally stopped during this diagnostic pass.

## Verified transport tests

Tests ran from inside the Kali rootfs using its curl binary.

| Target | Result | DNS | TCP | TLS | Total |
|---|---:|---:|---:|---:|---:|
| https://www.google.com | HTTP 200 | 0.064 s | 0.109 s | 0.233 s | 0.454 s |
| https://www.wikipedia.org | HTTP 200 | 0.048 s | 0.098 s | 0.198 s | 0.414 s |
| https://www.cloudflare.com | HTTP 200 | 0.039 s | 0.088 s | 0.183 s | 0.592 s |

Additional tests:
- Google full body: HTTP 200, 90,474 bytes downloaded.
- Wikipedia full body: HTTP 200, 122,176 bytes downloaded.
- Google DNS-over-HTTPS JSON endpoint returned DNS Status 0 and A records.
- Kali /etc/resolv.conf contains 1.1.1.1 and 1.0.0.1.
- Observed Firefox process network route table includes rmnet1, consistent with Android cellular interface visibility.
- User also reported successful ICMP ping to 1.1.1.1 from the Kali terminal.

## Firefox configuration observed

- Active profile user.js contains network.proxy.type = 0.
- prefs.js also contains network.proxy.type = 0.
- Firefox is therefore configured for direct connections; no manual HTTP/SOCKS proxy is configured in the active profile.
- No network.trr override was found in the inspected prefs output.
- X11 screenshot confirmed the desktop and Firefox are alive. The active tab was example.com with a blank content area. This is not a successful page-render test.
- Google and Kali-related tabs were visible, but a successfully rendered Google/Wikipedia page was not captured in this pass.

## Root-cause assessment

Confirmed NOT to be the general network-stack root cause: IP routing from Kali, DNS resolution through the Kali curl path, outbound TCP, and TLS/HTTPS. Google, Wikipedia, and Cloudflare all returned HTTP 200 from inside the Kali rootfs.

Not yet established: the Firefox-specific failing layer. Remaining candidates include Firefox network preferences beyond proxy type, DNS-over-HTTPS mode, certificate/clock state, content-process sandbox/runtime constraints, and browser navigation/rendering.

## Changes made

- Confirmed active profile user.js direct-proxy preference (network.proxy.type = 0). This preference was already present in prefs.js; this is not claimed as a proven fix.
- Profile backup exists at /data/local/tmp/kali/rootfs/tmp/firefox-profile-backup-20261226-0258/profile.
- No profile reset, broad package removal, network-stack reconfiguration, or RustDesk service restart was performed.

## Next required verification

1. Navigate the live Firefox GUI to https://www.google.com and https://www.wikipedia.org using the existing profile and capture the actual rendered page via X11/RustDesk.
2. If either fails, collect Firefox console/network diagnostics and compare a temporary clean profile against the preserved profile. Do not overwrite the user's profile.
3. Inspect Firefox stderr, content-process startup, sandbox/seccomp errors, and DNS-over-HTTPS settings.
4. Verify Android active default network is cellular during the browser test (Wi-Fi disabled or explicit Android connectivity evidence) before claiming cellular-only success.
5. Apply a narrowly scoped profile/runtime fix only after reproducing the failure and identifying the failing layer.

## Evidence classification

- Kali rootfs real-site HTTPS connectivity: VERIFIED_BY_EXECUTION
- Kali rootfs DNS and TLS: VERIFIED_BY_EXECUTION
- Cellular-only transport rather than Wi-Fi: NOT_PROVEN
- Firefox actual public-site rendering: NOT_PROVEN
- Firefox root cause: NOT_PROVEN
- Direct-proxy profile preference: SOURCE_DOCUMENTED