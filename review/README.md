# Hosts candidate review — 2026-12-17

**Status: REVIEW ONLY — NOT INSTALLED.**

The complete 217,927-line candidate is provided as a gzip-compressed text file:

- `hosts-candidate-20261217.txt.gz`
- Decompressed text size: 6,319,196 bytes
- SHA-256 of decompressed hosts file: `127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`
- SHA-256 of gzip file: `0cfe25258560df764a35c59527a6f0cd2609a81986dd360d33265eb251218315`

To inspect after downloading:
```sh
gzip -dc hosts-candidate-20261217.txt.gz > hosts-candidate
less hosts-candidate
```

## Sources and conversion counts

| Source | Unique accepted domains | Notes |
|---|---:|---|
| AdGuard DNS filter 1.0.90.30 | 205,756 | 184 exception domains; 785 unsupported/rejected rules |
| URLhaus-derived AdGuard HostlistsRegistry filter 1.0.30.92 | 2,579 | Direct anonymous URLhaus hostfile endpoint now returns HTTP 410; this is the maintained registry mirror |
| HaGeZi Fake domains | 9,638 | Plain domain list |
| **Union before allowlist** | **217,972** | Deduplicated |
| Excluded by allowlist | 60 | 184 AdGuard exceptions + 21 narrow Android/Samsung service exceptions; only 60 matched blocked entries |
| **Final blocked domains** | **217,912** | Exact hostname mappings |

The file retains:
```
127.0.0.1 localhost
::1 localhost
```

## Important interpretation

- AdGuard's source is an AdBlock-style DNS filter, not a hosts file. Only supported domain rules were converted. Regex, wildcard, IP-literal, cosmetic, redirect, and unsupported rules were excluded.
- Hosts format cannot express wildcard subdomain matching. This file blocks the exact hostnames listed; it does not perfectly reproduce AdGuard's subdomain semantics.
- The current AdGuard DNS filter includes Base, Social Media, Tracking Protection, Mobile Ads, EasyList and EasyPrivacy components according to the registry metadata.
- A hosts file cannot remove cosmetic ad elements or reliably block ads served from the same first-party domain as content.
- This list is large and intentionally staged for review. Do not install without checking it.

See `manifest.json` for source checksums and generation details. The live device hosts file has not been changed.
