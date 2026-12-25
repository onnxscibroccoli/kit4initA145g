# DISU Module Compatibility and Test Matrix

Status: provider delegation implemented behind a read-only filesystem probe and explicit install confirmation; device runtime remains NOT_PROVEN.

## Product direction

DISU Manager should use familiar superuser-manager interaction patterns without copying proprietary source, artwork, or branding:

- A dashboard with broker health and clear connection state.
- A first-class pending-request queue showing verified app identity, UID, PID, command summary, and timestamp.
- Explicit Allow once, Grant for a bounded duration, and Deny actions; active grants remain separately reviewable and revocable.
- A module catalog with source provenance, ecosystem, version, release identity, digest, compatibility, and validation state on every module detail view.
- A review-before-install flow that distinguishes download, inspect, stage, install, enable, disable, and remove.
- An audit/activity view that records policy and module lifecycle events.
- Clear state labels: Staged (inert) is not Installed, and metadata-only enablement is not runtime activation.

The first UI refinement keeps the existing broker protocol and policy semantics unchanged. It reorganizes the Activity into readable dashboard cards and uses consistent action sizing, typography, spacing, and state text. The familiar modality is the goal; no Chainfire/Sui assets or implementation code are copied.

## Backend architecture boundary

The Manager must select a backend only after a capability probe. It must never infer that a package format implies the matching root implementation is installed.

| Backend | Required evidence | Permitted operations |
|---|---|---|
| DISU private package store | Authenticated DISU module RPCs | Validate, stage, inspect, metadata enable/disable, remove. Hooks remain unexecuted. |
| Magisk compatibility backend | Magisk executable at the pinned system path plus writable /data/adb/modules; runtime health still requires a real test | DISU delegates to the documented magisk --install-module command only after explicit UI confirmation; no silent fallback. |
| KernelSU compatibility backend | ksud at /data/adb/ksud (fallback /data/adb/ksu/bin/ksud) plus writable /data/adb/modules; runtime health still requires a real test | DISU delegates to the documented ksud module install command only after explicit UI confirmation; no silent fallback. |
| DirtyInit-native backend | Explicitly implemented DISU mount/hook runtime and tested rollback contract | Only the declared DISU-native module subset. |

A provider adapter must expose capabilities, not just a boolean available flag. At minimum: package format, install mechanism, mount implementation, boot-stage hooks, property service, SELinux policy handling, disable/rollback, and uninstall semantics.

Magisk and KernelSU ZIPs are not interchangeable runtime contracts. Magisk modules use module.prop, systemless module directories and lifecycle hooks. KernelSU modules use a ZIP package with module.prop; catalog-published modules additionally use module.yaml. KernelSU's optional customize.sh is sourced by its installer, so it is executable trusted code, not harmless metadata.

## Candidate test modules

### Tier 0 — required first tests (no device system changes)

1. Synthetic DISU no-op fixture — a locally generated ZIP with a valid module.prop, a harmless payload file, and a sentinel install.sh/service.sh. Expected: archive validates, package stages, metadata lifecycle is testable, sentinel remains absent, and removal restores an empty package list. This validates DISU's existing inert-store contract, not Magisk/KernelSU compatibility.
2. KernelSU Modules example-module — canonical minimal example; its README explicitly says it installs nothing and does nothing on-device. Best external fixture for module.yaml plus module.prop parsing and catalog metadata. Do not execute any customizer. Source: https://github.com/KernelSU-Modules/example-module

### Tier 1 — compatibility fixtures (isolated test broker and disposable mount namespace only)

3. Synthetic Magisk-format no-op fixture — module.prop, a harmless system/etc/disu-test/marker.txt payload, and inert hook stubs. Validate Magisk ZIP layout, module ID/version parsing, path mapping, file ownership/mode policy, disable/remove rollback, and hook allowlist behavior. This should be built and owned by DISU tests rather than downloaded from an untrusted mirror.
4. Magisk module-template metadata fixture — compare module.prop parsing with the format documented by Magisk. Do not run its installer or boot hooks during parser tests. Source: https://topjohnwu.github.io/Magisk/guides.html

### Tier 2 — functional modules, only after a real backend is verified

5. BusyBox for Android NDK (busybox-ndk) — useful compatibility coverage for a binary-bearing Magisk module, ABI selection, extraction, permissions, and symlink handling. It modifies system command availability and is not a first test. Source: https://github.com/Magisk-Modules-Repo/busybox-ndk
6. Magisk Built-in BusyBox (BuiltIn-BusyBox) — another real module with post-fs-data.sh and service.sh; use only after hook execution and rollback are proven. It installs/symlinks applets and can affect command resolution. Source: https://github.com/Magisk-Modules-Alt-Repo/BuiltIn-BusyBox

### Explicitly exclude from initial testing

- Zygisk - Sui, LSPosed, ZygiskNext and other Zygisk/ART injection modules: require a compatible Zygisk injection runtime and can destabilize system_server/zygote.
- Magic Mount-rs / NoMount metamodules: change the mount implementation itself; they cannot validate a mount backend they replace.
- ADBlocker / systemless hosts modules: overlap with the required Broccoli hosts + DNS policy. Do not let a module overwrite /system/etc/hosts, stop Broccoli DNS, or replace the approved filter.
- Bootloop-saver modules: include boot-stage behavior and may disable modules or reboot the device.
- Charging, performance, prop-spoofing, integrity-bypass, VPN/firewall and other behavior-changing modules: defer until backend capability and rollback are proven.

## Acceptance gates

| Gate | Acceptance criteria |
|---|---|
| M0 — package safety | ZIP traversal, absolute paths, duplicate entries, links, bombs, digest mismatch and incompatible metadata rejected. |
| M1 — inert store | Synthetic fixture import/list/inspect/enable/disable/remove passes; hooks never execute; no system mount or boot state changes. |
| M2 — provider detection | Magisk and KernelSU are independently detected or reported unavailable with evidence; no format-based inference. |
| M3 — static overlay | A no-op payload is mounted only in a disposable private mount namespace; file visibility, ownership, disable and rollback verified. |
| M4 — hook compatibility | Each supported hook stage has a declared API and isolated test. Unsupported hooks fail closed; no arbitrary script execution by default. |
| M5 — boot lifecycle | Crash-safe transaction, persistent state reconciliation, boot-stage ordering, disable-all recovery and uninstall rollback pass on a disposable test target. |
| M6 — production eligibility | Independent review, CI, device acceptance, audit evidence, and verified recovery path all pass before production enablement. |

The Manager now probes for Magisk and KernelSU executables at fixed system paths and requires a writable /data/adb/modules directory. This is a filesystem-only candidate probe, not proof that provider runtime installation works. If a candidate is detected, the Manager exposes a separate provider install action with an explicit root-code warning and confirmation. The broker rechecks the provider and the staged ZIP's SHA-256 before delegating to the provider's own documented installer CLI. Installer output is captured in a root-private DISU log; raw output is not placed in the UI/audit response. DISU does not execute module scripts itself and does not silently treat inert metadata as provider installation. No real third-party module should be installed on the Galaxy A14 until provider detection is followed by an explicit no-op fixture test and recovery/rollback evidence. A green APK build or successful ZIP inspection does not establish module execution compatibility.
