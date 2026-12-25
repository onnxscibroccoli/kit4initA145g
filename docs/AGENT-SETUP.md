---
schema_version: "1.0"
document_type: "agent_setup_contract"
project: "onnxscibroccoli/kit4initA145g"
target_reference:
  model: "SM-A146U"
  android: "15"
  build: "A146USQUKEZJ3"
  kernel: "6.6.127-android15-8-abA146USQUKEZJ3-4k"
  architecture: "arm64-v8a"
  kmi: "android15-6.6"
  compatibility_scope: "reference_only; do_not_infer_other_variants"
status_vocabulary:
  - SOURCE_DOCUMENTED
  - VERIFIED_BY_EXECUTION
  - VERIFIED_BY_HOST_CI
  - MODELED
  - PROPOSED
  - NOT_PROVEN
  - UNAVAILABLE
entrypoint:
  command: "$HOME/init"
  shell: "Termux"
  prerequisite_order:
    - "Shizuku ready when required by SamsungRootKit"
    - "SamsungRootKit manually initialized for current boot"
    - "DirtyInit manually launched and relay identity verified"
    - "Run $HOME/init"
reboot_policy:
  automatic_reattach: false
  termux_boot_root_hook: false
  expected_manual_recovery: "repeat external prerequisites, then run $HOME/init"
  persistence_claim: "NOT_PROVEN"
optional_components:
  nethunter:
    required_for_core_setup: false
    edition: "Rootless userspace + project PRoot/DISU bridge"
    rootfs_default: "/data/local/tmp/kali/rootfs"
    rootfs_alternative: "$HOME/kali-arm64 via KIT_NH_ROOTFS"
    proot: "/data/local/tmp/kali/bin/proot"
    proot_library: "$HOME/.local/lib/kali-proot/libtalloc.so.2"
    temp_directory: "$HOME/.cache/kali-proot"
    launcher: "$HOME/bin/nh-disu"
    orchestrator: "$HOME/kit4initA145g/scripts/kit-nethunter"
    disu_socket: "/data/local/tmp/disu/su.sock"
    disu_su: "/data/local/tmp/disu/bin/su"
    disu_ctl: "/data/local/tmp/disu/bin/disu-ctl"
    proot_sha256: "f25ac0a0258e18671c699154cdc88001fbd1cbe09df75c960a1ee8dad29d88ae"
    libtalloc_sha256: "368262b345120a4e09ae961f4bda92e0cdfc18004145317f923abe403df6facf"
    mismatch_action: "STOP; do not override pins or disable verification"
safety_contract:
  - "Never flash or patch a boot/init_boot/vbmeta image as part of this guide."
  - "Never load a device-specific KSU LKM on a different kernel without ABI verification."
  - "Never assume model-family similarity implies binary compatibility."
  - "Never enable Sui or NeoZygisk in the current rollback baseline."
  - "Never silently change SELinux mode."
  - "Never enable DISU allow_all_cli."
  - "Never treat PRoot guest UID 0 as host root."
  - "Never copy or fsck a mounted/loop-attached overlay image."
  - "Never claim reboot persistence from current-boot evidence."
  - "Never expose secrets, personal data, tokens, private logs, or proprietary firmware."
agent_permissions:
  read_repository: true
  run_host_side_tests: true
  inspect_logs_after_redaction: true
  edit_docs_on_contributor_branch: true
  open_pull_request: true
  install_apps_or_change_device_state: false
  run_exploit_or_root_bootstrap: false
  load_kernel_module: false
  flash_firmware: false
  change_selinux: false
  grant_or_revoke_root: false
  alter_overlay_or_hosts_runtime: false
  change_disu_policy_or_grants: false
  reboot_device: false
  merge_pull_request: false
---

# Machine-readable setup contract for coding agents

This document is the agent-facing companion to [the human quickstart](XDA-QUICKSTART.md). Treat the YAML front matter as the machine-readable source of project identity, target scope, path contract, status vocabulary, reboot policy, optional NetHunter layout, and hard safety boundaries.

## Agent objective

Prepare and validate repository-side changes that help a human operator reproduce the documented setup. Do not perform privileged Android operations. The human operator owns app installation, exploit activation, root authorization, device-state changes, and reboot decisions.

## Required input from operator

Do not ask for values already recorded in a supplied sanitized device report. Otherwise, request only the missing facts needed to assess compatibility:

1. Exact model, CSC, build, baseband, Android version/security patch.
2. `uname -r`, architecture, KMI and page size.
3. DirtyInit/SamsungRootKit release or commit.
4. KernelSU manager, ksud, LKM source commit, binary SHA-256 and build configuration.
5. Which optional components are installed (Shizuku, Kali Rootless, KeX).

Never infer these from a product-family name.

## Deterministic workflow

| Phase | Agent action | Required evidence | Stop condition |
|---|---|---|---|
| 0. Scope | Read README, CONTRIBUTING, relevant runbooks and exact branch history | Repository/ref and current baseline recorded | Branch or evidence is ambiguous |
| 1. Device facts | Parse supplied report only; do not probe device without explicit human action | Exact model/build/kernel/KMI | Any required identity missing |
| 2. Prerequisites | Check whether Termux, Shizuku, SamsungRootKit, DirtyInit and optional NetHunter are documented/installed by operator | Operator-provided version/path evidence | Never install or launch apps autonomously |
| 3. Root relay | Ask operator to perform documented SamsungRootKit then DirtyInit sequence | Operator supplies sanitized `id` and SELinux context result | Anything other than UID 0 + `u:r:init:s0` |
| 4. Kernel compatibility | Compare exact running kernel, config, vermagic, symbol CRCs and module manifest | Reproducible ABI report and checksums | Any mismatch or unknown symbol/layout |
| 5. Repository validation | Run non-device host tests and static checks | Commands, exit codes, test counts, commit SHA | Any failed test |
| 6. Operator initialization | Present `~/init` instruction for human execution | Human-supplied current-boot output | Do not execute root/privileged bootstrap |
| 7. Optional Kali | Validate rootfs and pinned PRoot/libtalloc path/checksums; check DISU preflight output supplied by operator | Rootfs shell, binary hashes, broker health evidence | Missing path, hash mismatch, unhealthy broker |
| 8. Report | Mark each assertion using status vocabulary; separate current-boot from historical evidence | Device matrix, tests, limitations | Never elevate NOT_PROVEN to verified |

## Required checks and expected paths

Termux:
- `$HOME` = `/data/data/com.termux/files/home`
- `$PREFIX` = `/data/data/com.termux/files/usr`
- Project = `$HOME/kit4initA145g`
- DirtyInit CLI = `$HOME/dirtyinit`
- Manual init = `$HOME/init`

Kali/DISU (optional):
- Rootfs = `/data/local/tmp/kali/rootfs` or explicitly configured `KIT_NH_ROOTFS`
- PRoot = `/data/local/tmp/kali/bin/proot`
- libtalloc = `$HOME/.local/lib/kali-proot/libtalloc.so.2`
- Temporary files = `$HOME/.cache/kali-proot`
- Launcher = `$HOME/bin/nh-disu`
- DISU socket = `/data/local/tmp/disu/su.sock`
- DISU shim = `/data/local/tmp/disu/bin/su`
- DISU control = `/data/local/tmp/disu/bin/disu-ctl`

Pinned hashes are defined by `scripts/kit-nethunter`. Do not update the YAML hashes independently of the implementation. If either binary hash changes, require a reviewed source, provenance, reproducible checksum update, and tests.

## Agent output format

Every report must include:

- Repository URL, branch, base SHA and work SHA.
- Device identity and compatibility scope.
- Prerequisites: PRESENT / MISSING / NOT_CHECKED.
- Each stage status using the declared vocabulary.
- Commands executed, exit codes and test totals.
- Artifact SHA-256 values where applicable.
- Current-boot versus historical evidence distinction.
- Known failures, rollback path and next human action.

## Human approval gates

The agent may prepare a PR and request review. The agent must not merge it. The agent must not install or run DirtyInit, invoke KernelSU loaders, load modules, change SELinux, change DISU grants/policy, modify mounted hosts/OverlayFS state, or reboot the phone. Those actions require a human operator using the relevant upstream/project instructions.

## Related documents

- [Human quickstart](XDA-QUICKSTART.md)
- [Baseline-alpha manual init](BASELINE-ALPHA-MANUAL-INIT.md)
- [KernelSU post-DirtyInit procedure](KERNELSU-POST-DIRTYINIT.md)
- [DISU + NetHunter specification](BLOCKER-RESOLUTION-IMPLEMENTATION.md)
- [Contribution guidelines](../CONTRIBUTING.md)
