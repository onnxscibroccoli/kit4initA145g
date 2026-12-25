# Hosts File Updater Agent — SM-A146U

Status: the 2026-12-17 generated candidate was reviewed and explicitly approved by the operator on 2026-12-18. Its exact staged file is the required default-on hosts source. Ad blocking and Broccoli DNS are mandatory steady-state services; do not disable them, unmount the active hosts bind, or fall back to stock hosts in normal startup/recovery. Do not regenerate or replace the approved file without new review/approval.

## Objective

Maintain a conservative, auditable Android hosts file for the Galaxy A14 5G (SM-A146U, Android 15 / A146USQUKEZJ3), installed through the existing file-level bind mount:

- Backing file: `/dev/.overlay/system_bind/etc/hosts`
- Target: `/system/etc/hosts`
- Mount namespace: DirtyInit init context
- Existing full OverlayFS mounts: `/vendor`, `/system_ext`, `/product`

The updater must never format, replace, resize, or reinitialize the existing overlay image. It must not attempt a full `/system` OverlayFS mount.

## Important provider status

`base.dns.mullvad.net` was Mullvad's DNS-over-TLS/HTTPS profile for ads + trackers + malware. Mullvad shut down its public encrypted DNS service on **2026-11-02**. The hostname is therefore not a usable current filtering endpoint. Mullvad's public encrypted DNS endpoint is retired, but the separate `mullvad/dns-blocklists` repository is **not archived** and was updated on 2026-12-16. It remains an active source inventory for Mullvad VPN-relay DNS filtering. Its recipe is useful for rebuilding the Base policy locally, but it does not make `base.dns.mullvad.net` available again.

Historical Mullvad Base composition included:
- Advertising: OISD Small, Frellwit's Swedish hosts, AdGuardDNS (Firebog mirror), HaGeZi popup-ad domains, Mullvad's own ad list, AdGuard Mobile ad servers.
- Tracking: EasyPrivacy and selected vendor/device tracker lists plus Mullvad's own tracker list.
- Malware: Mullvad's own malware list, HaGeZi Fake Sites, URLhaus, HaGeZi Threat Intelligence Feeds Mini.

Do not import the whole historical set blindly. Some entries overlap, some are regional/device-specific, and some sources are RPZ or Adblock syntax rather than hosts format.

## Candidate source set for operator review

### A. Primary advertising + tracker filter (recommended baseline)

1. **AdGuard DNS filter**
   - Source: https://adguardteam.github.io/AdGuardSDNSFilter/Filters/filter.txt
   - Upstream: https://github.com/AdguardTeam/AdGuardSDNSFilter
   - Rationale: purpose-built for DNS-level filtering; aggregates AdGuard Base, Tracking Protection, Mobile Ads, EasyList and EasyPrivacy in a DNS-compatible filter.
   - Note: this is Adblock-style syntax, not a plain hosts file. Use AdGuard Hostlist Compiler or a parser that preserves supported domain rules and exclusions. Do not grep arbitrary tokens into hosts format.

This baseline already includes the AdGuard Mobile Ads component. Do not add the same mobile list again unless a measured gap justifies it.

### B. Additional security sources (separate category)

2. **URLhaus-derived AdGuard HostlistsRegistry mirror**
   - Source: https://raw.githubusercontent.com/AdguardTeam/HostlistsRegistry/main/assets/filter_11.txt
   - Upstream project: https://urlhaus.abuse.ch/
   - Rationale: malicious URL/domain infrastructure; security protection, not an advertising list.
   - Important: the anonymous URLhaus hostfile endpoint now returns HTTP 410; URLhaus exports require an Auth-Key. The HostlistsRegistry filter is the maintained AdGuard-compatible mirror and was used for the review candidate.

3. **HaGeZi Fake Sites**
   - Source: https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/fake.txt
   - Rationale: scam/fake-store/fake-streaming and trap domains; keep in a separate security category and review compatibility.

4. **HaGeZi Threat Intelligence Feeds Mini (optional, not enabled by default)**
   - Source: https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/tif.mini.txt
   - Rationale: broader malware/phishing/C2 intelligence. Larger and more aggressive than URLhaus; test separately before inclusion.

### C. Optional ad-specific supplement (not enabled by default)

5. **HaGeZi Pop-Up Ads**
   - Upstream project: https://github.com/hagezi/dns-blocklists
   - Select the maintained Adblock-format download, not RPZ, when the operator approves it.
   - Rationale: additional popup-ad coverage beyond the AdGuard DNS filter. Validate before inclusion.

### D. Historical Mullvad source inventory (reference only)

- Mullvad source repository: https://github.com/mullvad/dns-blocklists
- Historical inventory: `inventory/group_vars/all.yml`
- Historical source composition is documented in that repository's README.
- Repository is archived; do not treat Mullvad's historical list files as actively maintained.

## Required policy

1. Preserve the original stock hosts file and its localhost entries:
   - `127.0.0.1 localhost`
   - `::1 localhost`
2. Generate only `0.0.0.0 domain` entries for approved blocked domains. Never redirect legitimate domains to an ad server or unrelated IP.
3. Reject malformed entries, IP literals in domain lists, wildcards, URL paths, ports, and unsupported Adblock rules.
4. Preserve and apply explicit allowlist/exclusion rules after merging sources.
5. Never block entire cloud/CDN providers or broad shared infrastructure domains.
6. Keep ads, tracking, and malware source provenance separate in the manifest.
7. Deduplicate case-insensitively and record source URL, retrieval timestamp, checksum, parser version, and accepted/rejected counts.
8. Do not include social, adult, gambling, or vendor-specific native-tracker lists in the default profile.
9. Build to a staged file; validate syntax, line count, localhost entries, allowlist precedence, and diff against the current file before installation.
10. Back up the exact current backing file. Installation must preserve the active bind mount's backing inode or explicitly remount the file-level bind after an atomic replacement.
11. Verify `/system/etc/hosts`, `/proc/mounts`, DNS resolution for critical Android services, network connectivity, Play services, app sign-in, notifications, and browser navigation. Provide rollback immediately.
12. No new or changed source list is activated until the operator approves the source set and generated domain list. The already-approved candidate remains active by default and must not be silently uninstalled or replaced with stock hosts.

## Suggested profiles

- **Balanced (initial):** AdGuard DNS filter + URLhaus + HaGeZi Fake Sites; strict allowlist and staged review.
- **Expanded (opt-in):** Balanced + HaGeZi Pop-Up Ads; then evaluate HaGeZi TIF Mini separately.
- Do not enable the optional sources automatically.

## Generated review candidate — 2026-12-17

A review-only candidate was generated on the device and committed under `review/`:
- `review/hosts-candidate-20261217.txt.gz` — complete compressed hosts file; decompress to inspect.
- `review/manifest-20261217.json` — source versions, SHA-256 checksums, counts, exclusions, and final file hash.
- `review/README.md` — inspection instructions and format limitations.

Candidate statistics: 217,912 blocked domains; 217,927 lines; 6,319,196 bytes uncompressed. SHA-256: `127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`. Historical generation status only; superseded by the 2026-12-18 approval and default-on deployment record below.

## Updater workflow

1. Fetch each approved source with timeout, size limit, and checksum.
2. Parse according to its declared format using AdGuard Hostlist Compiler or an equivalently tested parser.
3. Convert only valid domain-blocking rules; discard cosmetic, URL-path, scriptlet, redirect, exception, and unsupported rules unless the parser correctly applies their semantics.
4. Merge, normalize, deduplicate, apply exclusions/allowlist, and emit a manifest.
5. Produce a review report with source counts, total unique domains, rejected-rule reasons, and a diff against the current hosts file.
6. Wait for explicit operator approval.
7. Back up, install, verify, and retain a one-command rollback.

## Overlay bootstrap dependency

The hosts updater depends on the existing DirtyInit scratch filesystem being mounted at `/dev/.overlay`, and the existing file-level bind being present or safely re-established. It must check these prerequisites and stop without destructive changes if either is missing.

The companion Termux bootstrap must reattach the existing scratch image after reboot before running:
- `overlay setup /vendor`
- `overlay setup /system_ext`
- `overlay setup /product`
- file-level bind for `/system/etc/hosts`

Do not assume `mount -o loop` works in DirtyInit; its option parser has historically treated `loop` as a no-op. The loop-device reattachment path must be positively tested before claiming reboot bootstrap is complete.


## Operator approval and deployment — 2026-12-18

The staged candidate at `/dev/.overlay/system_bind/etc/hosts` was approved
for activation. Required SHA-256:
`127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`.
The updated `~/init` fails closed if the file is missing or its hash differs,
and file-level binds it to `/system/etc/hosts` by default. The only opt-out
is `~/init --disable-hosts`. The earlier "review only/not installed" status
above records the state before this approval and is superseded by this section.


## Mandatory default-on operation — 2026-12-19

The approved candidate is the normal active hosts file, not a review-only artifact. The normal bootstrap must verify its exact SHA-256 and ensure the file-level bind is active at `/system/etc/hosts`; it must then start and verify Broccoli DNS. A missing or invalid candidate is a hard error, not permission to restore stock hosts. A resolver failure is reported as degraded/failed while preserving the hosts block; no plaintext fallback or automatic disable is permitted. There is no normal `--disable-hosts` path. Any emergency recovery procedure must be explicit, audited, time-bounded, and restore the mandatory defaults on the next successful bootstrap. Refer to [the normative core policy](docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md).
