# Blocker Resolution Implementation — feat/agentic-blocker-resolution

**Status:** THEORIZED / TEST IMPLEMENTATION / NOT YET DEVICE-VERIFIED
**Base:** `feat/dirtyinit-sud-shim` @ `ca689c36fd732af6ace6e81bee8967b617b36cce`
**Companion branch docs:** `feature/kali-nethunter` @ `aa439e70b0e40783f05453c8bb00f289292cc69a`

This document describes the code-level test implementation that accompanies
[THEORIZED-AGENTIC-BLOCKER-RESOLUTION.md](THEORIZED-AGENTIC-BLOCKER-RESOLUTION.md).
Nothing in this document was run on the SM-A146U. Host-side unit tests and an
Android build/lint pass are the only evidence. Historical device facts cited
below come from the existing repository records and are not re-verified here.

## Safety invariants preserved

- Default-deny remains the baseline. An ungranted `su` request is queued and
  denied if no decision arrives within the existing 45-second window, if the
  queue is full, if the broker is stopping, or if the Manager is unavailable.
- Caller identity still comes only from kernel `SO_PEERCRED`.
- Decisions are accepted only from UID 0, the admin UID, or the registered
  Manager UID (`handleRequestControl` controller check is unchanged).
- No silent grants: every new decision path requires an explicit Manager action,
  and the persistent path additionally requires a confirmation token.
- No untrusted script is executed during inspection: `kit-nethunter status`
  and `check` only stat/hash files; module inspection is unchanged.
- Fail closed on errors: unreadable boot ID, unsafe or malformed persistent
  sidecar, missing broker status, invalid decisions and unknown states all deny.
- `policy.json` format is unchanged; persistent grants live in a separate
  root-private sidecar `persistent-grants.json`.
- Frozen infrastructure (`~/init`, hosts bind, Broccoli DNS, OverlayFS mounts,
  scratch image, DirtyInit binaries) is not modified.
- Mandatory hosts/DNS defaults are unchanged; `scripts/test-filtering-defaults.sh`
  still passes.

## Blockers and resolutions

| # | Prohibitive constraint (source) | Theorized resolution in this branch | Evidence |
|---|---|---|---|
| 1 | Default-deny vs interactive prompting; Gate 6 partial (docs/CORE-DEFAULTS §5 "GUI superuser request flow"; disu/README "Remaining Gate 6 boundary") | Manager polls authenticated `request_list` every 2 s **while the Activity is resumed** and opens the decision dialog for each new pending request. Choices: **Allow once**, **Allow always…** (bounded 15 min / 1 h / 24 h, or until reboot/revocation), **Deny**. Dismissing without a choice leaves the request pending until broker default-deny. No `SYSTEM_ALERT_WINDOW` permission is added. | Kotlin compiled in Manager debug build + lint (see ledger); not device-tested |
| 2 | No "Allow always" persistent path (disu/README "Policy and audit": grants are time-limited) | New `request_decide` decision `allow_always` requires `confirm=I_ACCEPT_PERSISTENT_ROOT_RISK`. Creates a UID-scoped grant bound to the current kernel boot ID; inactive after reboot; revoked by the existing `deny --uid` control op; listed by `list`. Bounded "Allow always" reuses existing `grant` with TTL. | `disu/tests/DisuApprovalPolicyTest.java` host test |
| 3 | Kali NetHunter integration | `scripts/kit-nethunter` now supports `disu-proot`: PRoot runs as Termux UID with guest UID 0 emulation, maps Android `/` to `/android`, unsets Termux LD_PRELOAD, verifies pinned PRoot/libtalloc hashes and DISU broker health, and exposes the DISU `su` shim. The installed `nh-disu` wrapper launches it. Actual `su -c id` from Kali returned UID 0 in toolbox context. This is a hybrid root bridge, not a true chroot or kernel-capability grant. `disu-root` true chroot remains fail-closed pending mount namespace and cleanup acceptance. | `scripts/test-disu-proot-mode.sh` covers 8 plan/dispatch checks; device `nh-disu /bin/sh -c 'id; su -c id'` passed |
| 4 | Broker not restored after reboot (README "Persistence and reboot model") | `scripts/disu-broker-health` reports socket and broker status when a usable `disu-ctl` is available. Termux read-only status/list verified admin UID 10347, Manager UID 10411, `allow_all_cli=false`, and three active UID grants. `~/init` is frozen and untouched; automatic broker start remains future work. | Termux read-only status/list; sidecar file visibility not proven |
| 5 | Inert package store / module activation safety (docs/DISU-MODULE-COMPATIBILITY matrix M3–M6) | `scripts/module-activation-gate` reports whether activation would be eligible from an M3–M6 status file; blocks on unknown/unpassed gates and on hosts/DNS overrides. Activates nothing. Store remains inert. | shell test |
| 6 | No full `/system` overlay (MS_PRIVATE / erofs root) | `scripts/system-bind-plan` prints file-level bind staging plans under `/dev/.overlay/system_bind/planned/`, rejects directories, non-/system paths, traversal, and `/system/etc/hosts` unless `--maintenance-hosts`. Never mounts. | shell test |
| 7 | External IPv6 DNS interception unverified (README "IPv6 interception barriers") | `scripts/dns-ipv6-capability` read-only report; keeps "NOT VERIFIED; not claimed". No firewall change. | shell test |
| 8 | BusyBox proposed only (feature/kali-nethunter docs §5) | `scripts/stage-busybox` stages a SHA-256-pinned binary into a private tools dir with overwrite guard and rollback; never touches `/system/bin/toybox`. No BusyBox binary is bundled. | shell test |

## Design note on the approval pop-up

The earlier branch document proposed requesting `SYSTEM_ALERT_WINDOW` for a
floating overlay. This implementation deliberately does not add that permission:
the pop-up appears when the Manager is open, which needs no special access.
A background heads-up notification or overlay would be a separate, explicitly
approved feature. If the Manager is closed, requests stay pending and are denied
after 45 seconds, exactly as before.

## Grant-ID caveat for Kali

The DISU protocol has no grant-ID concept; grants are UID-scoped. The
`--grant-id` argument to `kit-nethunter` is an operator-supplied audit
reference. Authorization itself is performed by the broker when the `su` shim
connects, using `SO_PEERCRED` and policy. The launcher cannot and does not
create a grant.

## Files

Added:
- `disu/runtime/DisuApprovalPolicy.java`
- `disu/tests/DisuApprovalPolicyTest.java`
- `scripts/kit-nethunter` (replaces the earlier stub on this branch)
- `scripts/stage-busybox`
- `scripts/system-bind-plan`
- `scripts/disu-broker-health`
- `scripts/dns-ipv6-capability`
- `scripts/module-activation-gate`
- `scripts/test-blocker-resolution.sh`
- `docs/BLOCKER-RESOLUTION-IMPLEMENTATION.md`

Modified:
- `disu/runtime/DisuBroker.java` — `allow_always` decision, boot-scoped persistent sidecar, revoke/list integration.
- `companion/app/src/main/java/com/onnxscibroccoli/disumanager/MainActivity.kt` — foreground approval pop-up and Allow always choices.
- `.github/workflows/disu-native.yml` — run on this branch; compile and run the new tests.
- `logs/progress-ledger.json` — theorized entry.
- `README.md` — link to this document.

## Required on-device verification (not done)

1. Build the DEX/JNI broker from this branch and deploy only to an isolated `DISU_BASE`/socket.
2. Verify Manager pop-up appears for a queued request and that Allow once / bounded / persistent / Deny behave as specified.
3. Verify non-Manager UIDs cannot call `request_decide`.
4. Verify persistent grant survives broker restart within the same boot and is inactive after reboot.
5. Verify revocation via `disu-ctl deny --uid`.
6. Recover and hash Kali rootfs artifacts; implement and test the scoped bind/mount-namespace transaction and cleanup before enabling any executable chroot path.
7. Confirm `persistent-grants.json` is created root-owned mode 0600 on Android.


## Follow-up audit — 2026-12-21

The persistent confirmation token is exactly I_ACCEPT_PERSISTENT_ROOT_RISK, matching the normative Core Defaults requirement. The literal phrase is displayed in the final Manager confirmation dialog. The foreground request poller now has an atomic in-flight guard and rechecks Activity lifecycle plus request identity on the UI thread before displaying a request.

The NetHunter launcher was tightened after review: its earlier execute path invoked chroot without performing the advertised bind mounts and had no reverse-order cleanup. Execute now fails closed with exit 78; stop refuses to delete a stale session marker without mount ownership evidence. A real launcher still requires a tested root-side mount transaction, isolated mount namespace, ownership-tracked mounts, cleanup on normal exit/signals, and crash recovery.

Device-verified Termux observations on 2026-12-20: the existing Kali GNU/Linux Rolling 2025.4 rootfs at /data/local/tmp/kali/rootfs and PRoot binary at /data/local/tmp/kali/bin/proot are present. Direct PRoot under Termux initially returned Function not implemented; after unsetting LD_PRELOAD and copying the matching libtalloc.so.2 into Termux-private storage, PRoot launches successfully. scripts/kit-nethunter disu-proot mode and ~/bin/nh-disu were installed and tested. Inside Kali, id reports emulated UID 0; the DISU su shim resolves from /android/data/local/tmp/disu/bin/su; su -c id returns actual UID 0 in u:r:toolbox:s0. Android / is visible at /android, with normal PRoot access still constrained to Termux permissions. Root commands require explicit su -c; raw kernel capabilities and true chroot are not provided. Direct chroot was killed and PRoot under DISU root returned 137, so disu-root remains fail-closed. DISU status/list verified admin UID 10347, Manager UID 10411, allow_all_cli=false, and three grants. No grant was added. The protected persistent-grant sidecar remains unavailable to unprivileged inspection. The live ~/init broker-reconcile block was added after a byte-for-byte backup; no broker restart, grant mutation, mount, chroot or module installation occurred. A Termux-private libtalloc copy and ~/bin/nh-disu wrapper were installed.

Host regression: scripts/test-blocker-resolution.sh passes 38 checks; scripts/test-filtering-defaults.sh passes. Android build/lint and Java regression evidence are tracked by branch CI; no device acceptance is claimed.


## Broker health gate — 2026-12-21

The main init bootstrap now checks DISU immediately after verifying the manually initialized DirtyInit relay and before any OverlayFS/DNS changes. The health helper requires a visible socket, a successful disu-ctl status, the expected Termux admin UID, and allow_all_cli=false. It is strictly read-only and fails closed. It does not start, stop, restart, unlink or kill a broker.

Broker auto-start is now wired through the reconcile helper, but actual post-reboot start is not yet accepted. The DirtyInit dexec -d toolbox /system/bin/sh -c 'exit 0' probe returned 0; launcher copy/chmod/hash/cleanup passed; and DirtyInit ps -eAT correctly exposed the live broker processes. The current device has two broker app_process processes: PID 8854 (--admin-uid 0) and PID 30330 (--admin-uid 10347), while the PID file still contains 8854. The active socket reports admin UID 10347. Neither process nor the PID file was modified. The helper no-ops on the healthy socket and refuses to start if any broker process remains without a healthy endpoint.


## Broker start reconciliation — 2026-12-21

The init bootstrap now calls scripts/disu-broker-start after the manual DirtyInit relay check. The helper is idempotent: it leaves a healthy broker untouched; only when the socket is absent, no broker process is found, and any PID-file PID is confirmed dead does it validate the pinned broker JAR/JNI hashes, stage the daemon launcher, and call DirtyInit DEXEC in toolbox domain. The launcher omits --foreground so DisuBroker.main performs setsid daemonization. The helper then polls the same default-deny health check. It never unlinks a socket, kills a process, clears a PID file, or changes grants.

The device currently has a healthy broker, so only the no-op path was exercised. The DEXEC toolbox shell probe returned 0. The current PID-file mismatch (PID 8854, while the active socket broker is PID 30330) remains; the helper refuses to start while any broker process is alive without a healthy endpoint. A real post-reboot start and recovery acceptance is still pending.


The staged daemon launcher was copied to a temporary protected path, chmodded, parsed with Android /system/bin/sh -n under toolbox DEXEC, hash-checked, and removed. This verifies launcher shell syntax and the DirtyInit staging path without starting a second broker.


### Kali hybrid-root implementation details

- PRoot binary SHA-256: f25ac0a0258e18671c699154cdc88001fbd1cbe09df75c960a1ee8dad29d88ae.
- Termux-private libtalloc path: ~/.local/lib/kali-proot/libtalloc.so.2; SHA-256: 368262b345120a4e09ae961f4bda92e0cdfc18004145317f923abe403df6facf.
- PRoot temporary state: ~/.cache/kali-proot.
- Launch: `nh-disu` or `bash ~/kit4initA145g/scripts/kit-nethunter start --mode disu-proot --execute`.
- Verify from Kali: `id` (emulated UID 0), then `su -c id` (real Android UID 0 through DISU).
- Termux LD_PRELOAD must be unset for this PRoot build; see https://github.com/termux/termux-app/issues/4555.
- The linkerconfig permission warning from the DISU shim is currently non-fatal; the command falls back to the default linker configuration and returned UID 0.
