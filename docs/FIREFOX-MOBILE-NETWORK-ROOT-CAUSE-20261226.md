# Firefox ESR mobile-network access — root-cause report (2026-12-26)

## Status

- Android mobile-data path: `VERIFIED_BY_EXECUTION`.
- Kali chroot DNS and HTTPS: `VERIFIED_BY_EXECUTION`.
- Firefox direct-proxy override: `VERIFIED_BY_EXECUTION` (persistent profile setting read back from both `user.js` and generated `prefs.js`).
- Firefox GUI page rendering: `NOT_PROVEN` by independent visual/title inspection in this session. Firefox was relaunched in the existing X11 display with `https://example.com` as its initial URL; its main process remained alive.

## Findings

### Android network stack is healthy and using cellular data

`dumpsys connectivity` reported:

- Active default network: `100`.
- `MOBILE[LTE] CONNECTED extra: VZWINTERNET`.
- Capabilities include `INTERNET`, `VALIDATED`, and `TRANSPORT_CELLULAR`.
- Interface: `rmnet1`, IPv4 `100.66.0.59/24`.
- Cellular default route: `0.0.0.0/0 via 100.66.0.1 dev rmnet1`; IPv6 default route is also present.

This proves that the Android default route at test time was Verizon LTE cellular, not Wi-Fi. No APN, VPN, modem passthrough, route rewrite, firewall change, or Android network-stack modification was needed.

### Kali network stack is healthy

Tests were executed inside `/data/local/tmp/kali/rootfs` using `chroot`, not merely from the Termux host:

- Kali resolver: `1.1.1.1`, `1.0.0.1`.
- `curl -IL https://example.com`: `HTTP/2 200`.
- `wget --spider https://example.com`: `HTTP/1.1 200 OK`.
- DNS returned both IPv4 and IPv6 records.
- The same Android cellular default network is shared by the chroot; no separate Kali network namespace or modem bridge is required.

Therefore the Android cellular route, Kali TCP/IP, DNS, outbound TCP/443, and TLS/HTTPS were functioning.

### Firefox configuration was the fault boundary

The active Firefox profile is:

`/data/local/tmp/kali/rootfs/tmp/firefox-root-home/profile`

Before the repair, the profile had no explicit `network.proxy.type` override. Firefox on Linux defaults to using system proxy settings unless overridden. The Kali image does not provide `gsettings`, and its log records that `/etc/dconf/db/local` cannot be opened. Thus system-proxy integration is not a reliable source of proxy configuration in this minimal chroot desktop. A browser-level proxy selection can fail even while `curl` and `wget` connect directly.

The repair adds this profile-level setting:

```javascript
user_pref("network.proxy.type", 0);
```

Firefox proxy type `0` means direct connection / no proxy. The file is stored as `user.js` so Firefox applies the setting on profile startup. The running profile's `prefs.js` was read back and contains:

```javascript
user_pref("network.proxy.type", 0);
```

The existing Firefox GUI process was relaunched with `https://example.com` in the existing X11 display `:1`. RustDesk and its desktop/rendezvous/relay services were not restarted or terminated by the repair commands. An existing Firefox profile backup was preserved at:

`/data/local/tmp/kali/rootfs/tmp/firefox-profile-backup-20261226-0258/profile`

## Implementation and verification

1. Added `user.js` with the explicit no-proxy setting; owner `root:root`, mode `0600`.
2. Confirmed Firefox copied the preference into `prefs.js`.
3. Started Firefox ESR with `--no-remote --new-instance --profile /tmp/firefox-root-home/profile https://example.com`.
4. Confirmed the main Firefox process remained present.
5. Captured the X11 root framebuffer to `/data/local/tmp/kali/rootfs/tmp/firefox-network-verified.xwd` and converted it to `/sdcard/firefox-network-verified.png`. The capture proves X11 capture completed, but without independent visual/title inspection it is not counted as proof that the page rendered successfully.
6. Confirmed the RustDesk processes remained present. No RustDesk service stop/start, process kill, server-key change, or relay configuration change was part of this repair.

## Root-cause conclusion

**Primary fault: Firefox's proxy-selection configuration, not the Android cellular network or Kali network stack.** The direct/no-proxy override is now persisted in the active profile. This is the minimal, reversible fix; it does not alter system routing or global Android settings.

The remaining acceptance check is to visually confirm in the RustDesk Firefox window that `https://example.com` renders and then test a second HTTPS destination. Until that browser-level visual check is completed, overall Firefox page rendering remains `NOT_PROVEN` rather than being overstated.

## Rollback

To revert the Firefox-only change, remove the one-line `user.js` override from the active profile (or restore the preserved profile backup while Firefox is stopped). Do not change Android routing, DNS, APN, VPN, or RustDesk services for this issue.
