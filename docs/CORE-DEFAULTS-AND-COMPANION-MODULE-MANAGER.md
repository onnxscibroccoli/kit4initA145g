# Core Defaults: Ad Blocking, Broccoli DNS, DISU and Module Manager

Status: normative product and runtime specification. This document supersedes older notes that describe stock hosts as the current desired state, treat the approved blocklist as review-only, or describe hosts/DNS as frozen or out of scope.

**Update (2026-12-20, feat/agentic-blocker-resolution):** Theorized extensions for development continuity are marked below. They remain NOT YET DEVICE-VERIFIED.

## 1. Required default state

The approved hosts filter and Broccoli DNS are mandatory default-on services. The product's normal operating state is:

1. The approved ad/tracker/malware-filtering hosts file is active at `/system/etc/hosts` through the existing file-level bind mount from `/dev/.overlay/system_bind/etc/hosts`.
2. Broccoli DNS is enabled and running: dnsmasq on `127.0.0.1:5353` and `[::1]:5353`, dnsproxy on `127.0.0.1:5354`, certificate-verified DNS-over-HTTPS upstreams (Google and Cloudflare in parallel over HTTPS/443), and the existing idempotent IPv4 UDP/TCP REDIRECT rules.
3. The existing OverlayFS remains mounted on `/vendor`, `/system_ext`, and `/product`; `/dev/.overlay` remains the ext4 scratch mount.
4. No normal startup, reconciliation, recovery, update, or documentation workflow may silently restore stock `/system/etc/hosts`, remove the hosts bind, disable Broccoli DNS, or replace the approved file with an unfiltered file.

The stock hosts hash `425c3e713d5bae19b031bc8639c20c6a23e311a54647ba1824cbf45969a11ff4` is a diagnostic/rollback reference only. It is not the desired steady state.

The approved candidate SHA-256 is `127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`. Do not regenerate, replace, or broaden the approved list without a new review and explicit approval. Preserve its manifest and source provenance.

## 2. Startup and reconciliation invariants

- The manual DirtyInit relay remains the privilege prerequisite. Do not launch exploits, claim root at boot, or add a privileged boot hook.
- Reconcile the existing scratch mount and three OverlayFS mounts without formatting, shrinking, replacing, or reinitializing the scratch image.
- Verify the staged hosts file exists and matches the approved SHA before binding. If missing or mismatched, fail closed and report the error; never fall back to stock hosts.
- If the hosts bind is absent, establish it. If it is present, verify the live file hash. Never unmount it as an automatic recovery action.
- Start Broccoli DNS on every normal bootstrap. Verify dnsmasq/dnsproxy listeners, certificate-verified DoH upstream configuration, IPv4 interception, and blocked plus ordinary DNS queries.
- dnsproxy must use certificate-verified DoH upstreams only; it must not fall back to plaintext upstream DNS. At the Kali PRoot resolver layer, `1.1.1.1` and `1.0.0.1` are explicit last-resort nameservers only after the local filtered listener fails. NSS must check the approved hosts file before DNS so the blocklist remains active during failover. Report degraded state if public resolver failover is used. Do not silently disable filtering, remove firewall rules, or rewrite Android Private DNS.
- Startup is idempotent. Repeated runs must not stack mounts, duplicate firewall rules, reformat images, or downgrade to stock.
- Reboot bootstrap must first wait for the operator-started manual relay; it must not attempt to create privilege itself.
- A normal user-facing toggle to disable ad blocking is not part of the product. Any future emergency recovery must be an explicit privileged maintenance operation, prominently warned, audited, time-bounded, and must restore the required defaults on the next successful normal bootstrap.

## 3. Resolver capability boundary

Verified implementation baseline (updated 2026-12-28): dnsmasq local IPv4/IPv6 loopback endpoints; dnsproxy uses certificate-verified Google and Cloudflare DoH upstreams in parallel over HTTPS/443; IPv4 UDP/TCP REDIRECT; hosts block and ordinary upstream resolution tests. The local IPv6 loopback resolver works, but transparent interception of arbitrary external IPv6 DNS is not verified and must not be claimed. IPv6 NAT is not built on the target kernel. Preserve the user's Android Private DNS configuration unless a complete, restorable native resolver transaction is proven.

## 4. Regression-prevention requirements

Every change touching `init`, hosts generation/installation, `broccoli-dns/`, firewall orchestration, overlay recovery, Termux:Boot, or setup documentation must:

- retain the approved hosts file and its checksum;
- retain default-on hosts binding and default-on Broccoli DNS;
- include a regression test proving no default path unmounts hosts or stops DNS;
- include a positive test for the block answer (`adservice.google.com -> 0.0.0.0`) and a normal upstream answer (`example.com`);
- verify listener sockets and the active mount target;
- update the progress ledger and relevant README/instructions/specification;
- document any intentional exception as a temporary, explicit, audited maintenance action.

CI should statically reject reintroduction of `--disable-hosts`, automatic hosts unmount, stock-hosts fallback, or a bootstrap path that skips Broccoli DNS. The stock hash may appear only in diagnostics/recovery documentation, not as an expected normal-state hash.

## 5. Companion app: external module repository manager

The Manager is provider-agnostic across Magisk and KernelSU module formats. It must not require an Onyx/ONNX-owned module repository.

### Initial repository/catalog sources

- KernelSU Modules catalog: `https://modules.kernelsu.org/`. The current catalog indexes author-owned public GitHub repositories and immutable GitHub Releases; module metadata is read from `module.yaml`, while ZIP assets are downloaded from the author's release. The catalog validates structure and records SHA-256, but a matching hash is provenance/integrity evidence, not a malware-safety guarantee.
- Magisk Modules Alt Repo JSON v2: `https://magisk-modules-alt-repo.github.io/json-v2/`; machine-readable module index: `https://magisk-modules-alt-repo.github.io/json-v2/json/modules.json`.
- Custom repositories: allow users to add any explicitly supported HTTPS repository/index URL or GitHub owner/repository. The Manager's custom JSON v1 format is a JSON object with `schema_version: 1` and a `modules` array; each module declares `id`, `name`, `version`, `versionCode`, `zipUrl`, and may include `description`, `author`, `sha256`, `releaseUrl`, and `immutable`. GitHub owner/repository sources use a `disu-modules.json` file at the repository root. Each source must declare its adapter/format; never assume all repositories share one JSON schema.

The legacy `KernelSU-Modules-Repo` GitHub organization is not a current source of truth; the current catalog is the separate `KernelSU-Modules` project. The old official Magisk modules repository is not the same as the active community Alt Repo. Do not seed suspended, archived, or stale catalogs as active without checking their current status.

### Repository registry

Each configured source records: stable source ID, display name, ecosystem (Magisk/KernelSU/custom), canonical URL, adapter/schema version, enabled state, last successful sync, pinned index checksum/ETag, trust label, and source status. User-added sources are disabled until URL validation succeeds. Show source provenance on every module card and detail page.

Repository support is extensible. The UI must support add, enable/disable source, refresh, inspect source metadata, and remove source. A source being listed is not an endorsement.

### Safe module acquisition and install lifecycle

- Fetch over HTTPS with strict connect/read timeouts, redirect limits, bounded metadata and ZIP sizes, and checksum verification.
- Pin immutable release/tag/commit identity where the ecosystem provides it. For mutable generic URLs, show that provenance is weaker and require explicit confirmation.
- Validate archive paths against traversal, absolute paths, duplicate/conflicting entries, symlinks/hardlinks, decompression bombs, excessive file counts, and oversized expanded content.
- Parse `module.prop` and/or `module.yaml`; validate module ID, version, versionCode, architecture, Android/kernel compatibility, declared hooks, and conflicts.
- Display requested install actions and scripts before approval. Never execute module scripts during browse, preview, or metadata inspection.
- Keep downloaded artifacts in quarantine; record URL, release/tag/commit, SHA-256, metadata, validation results, install actor, and timestamp.
- Install/enable/disable/update/remove only after a tested backend and isolated lifecycle transaction exist. Never pretend ZIP inspection is installation.
- Support Magisk and KernelSU packaging differences through adapters; do not assume the target device actually has a functioning Magisk or KernelSU kernel manager. The current device's DISU/DirtyInit capability boundary must be explicit.

### GUI superuser request flow

The companion app must provide a first-class Superuser Requests screen:

1. An app invokes the compatible `su` client or DISU request API. The broker derives caller UID/GID/PID from kernel `SO_PEERCRED`; package identity is resolved by Android package manager, never trusted from caller-supplied strings.
2. If no valid grant exists, the broker denies execution and emits/records a pending request containing peer UID, package label(s), requested command/argv summary, request time, and requested duration/scope. Do not launch the command while pending.
3. The Manager displays an explicit approval dialog with app identity, UID, command summary, risk warning, and choices: deny, allow once, or grant a bounded duration. Persistent grants are explicit and revocable.
4. Approval is authorized only from the registered Manager UID/admin identity and delivered through authenticated DISU control RPC. UI state alone is never authorization.
5. The broker rechecks policy immediately before spawn; default is deny. Grants are UID-scoped and time-limited. No implicit allow-all, package-name trust, silent auto-grant, or grant-on-install.
6. Record request, decision, grant, revoke, expiry, and execution outcome in append-only audit data. The UI exposes active grants and revoke actions.
7. If the Manager is unavailable, locked, or unregistered, requests remain denied; no fallback to permissive behavior.

**Theorized extension (feat/agentic-blocker-resolution, NOT YET DEVICE-VERIFIED):**
- Request `SYSTEM_ALERT_WINDOW` and implement a floating overlay dialog for pending requests so approval can occur without bringing the Activity to the foreground.
- Add an **Allow always** option that creates a persistent (or multi-year TTL) grant after an additional confirmation dialog containing the exact phrase `I_ACCEPT_PERSISTENT_ROOT_RISK`. This supports fluid Kali/dev workflows while remaining explicit, audited, and revocable.
- Overlay visibility does not constitute authorization; only the authenticated control RPC from the registered Manager UID is accepted.

The current DISU protocol's 0x09/0x0A control plane supports status/policy/audit and the bounded module-package RPCs (`module_install`, `module_enable`, `module_disable`, `module_remove`, `module_list`, `module_inspect`, and `modules_disable_all`). The package store is inert: enable/disable only changes DISU metadata; no module script, service hook, boot hook, or system overlay is executed or installed. Module opcodes 0x0B/0x0C remain reserved. The Manager now contains KernelSU Modules and Magisk Modules Alt Repo JSON v2 adapters, a custom JSON v1 adapter, repository management, catalog browsing, release provenance/digest display, bounded HTTPS download, and inert package staging. A bounded in-memory pending-request queue and Manager approval UI support request listing, allow-once, deny, and bounded grant decisions through authenticated control RPC. On 2026-12-20, the `425f866` broker was deployed to production PID 19320. A live ungranted `su` request from UID 10347 entered the queue; authenticated allow-once resumed `/system/bin/id` as UID 0 (exit 0), and a second request was denied with EACCES (13)/exit 126. The queue drained; `allow_all_cli=false` and no UID-10347 grant was created. The Manager package UID was re-registered as 10411 after reinstall. Its direct UI RPC still needs a fresh app launch/probe. The queue remains in-memory, clears on broker restart, and waits 45 seconds before default-deny. Do not claim active Magisk/KernelSU module loading: the package store is inert and does not execute hooks.

## 6. Delivery sequence

1. Preserve and enforce the ad-blocking hosts + Broccoli DNS defaults (this document and regression tests).
2. Implement repository adapters/catalog sync and source management UI without privileged install capability.
3. Implement the Superuser Requests queue and explicit grant/deny UI on top of SO_PEERCRED-backed broker policy.
4. Implement safe module lifecycle backend in an isolated test broker/mount namespace; add atomic staging, rollback, checksums, audit, and compatibility checks.
5. Integrate module install/enable/disable/remove UI only after backend acceptance tests.
6. Keep DISU Gates 3–6 status honest; CI build success alone does not pass runtime acceptance.

## 7. Upstream references

- KernelSU Modules catalog: https://modules.kernelsu.org/
- KernelSU developer docs: https://developers.kernelsu.org/docs/
- KernelSU module getting started: https://developers.kernelsu.org/docs/getting-started
- Magisk Modules Alt Repo JSON v2: https://github.com/Magisk-Modules-Alt-Repo/json-v2
- Fox2Code / Androidacy module manager lineage: https://github.com/Androidacy/MagiskModuleManager


## Production DISU acceptance — 2026-12-20

The installed Manager APK matches SHA-256 `8ec9b8274c88a424a7bb1297dd6b8ee7a62d7a389725d8993e7cefe83b86cabe` and runs under Android UID `10411`. Because uninstall/reinstall changed the package UID from `10410`, the broker's authenticated admin updated `manager_uid` to `10411`. The production broker now runs the `425f866` DEX/JNI artifacts at PID `19320`; status reports `admin_uid=10347`, `manager_uid=10411`, `allow_all_cli=false`.

The actual production `su` pending-request path passed: an ungranted UID `10347` request was queued, allow-once resumed a root `id` command, and a second request was denied with EACCES/exit 126. No persistent UID-10347 grant was created; the pre-existing UID-0 grant was preserved. `module_list` currently returns `no modules`.

The Manager is a standard Activity/dialog UI. The manifest does not request `SYSTEM_ALERT_WINDOW`; no overlay permission was granted because the current implementation has no floating overlay. Reopen the app to refresh its module-backend probe against the updated broker.
