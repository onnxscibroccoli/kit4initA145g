# Firefox + RustDesk + DISU bootstrap integration — 2026-12-30

## Purpose

This branch integrates the existing Firefox/RustDesk desktop stack (PR #22) with the existing DISU host-root bridge and NetHunter/boot recovery changes (PR #21). The DISU bridge is not a new implementation: historical on-device records prove that Kali's `su -c 'id; id -Z'` returned real Android UID/GID 0 in `u:r:toolbox:s0`. PRoot UID 0 by itself is not accepted as proof.

## Source and merge provenance

- Firefox/RustDesk parent: PR #22, commit `d96ee87c4adfca8e3c46b816c6146c0c3007466a`.
- DISU/NetHunter parent: PR #21, commit `419f35394e14158571b2bbfbe5cd0df891f4ab60`.
- Common merge base: `759f84d85cb74111bb8ad377d2ea6fd6cf595a22`.
- The integration commit retains both source histories as parents.
- 50 paths changed on the DISU branch and 74 on the Firefox/RustDesk branch from the common base; four overlapping paths were reconciled explicitly: README, runit installer, NetHunter wrapper and dnsmasq launcher.
- README sections from both lines of work are retained. The NetHunter wrapper uses a clean three-way merge. The runit installer uses the certificate-verified Google/Cloudflare DoH implementation.
- The dnsmasq launcher preserves PR #21's process-owner, executable, argv, boot-ID and stale-PID checks while retaining PR #22's runit authorization on manual init. The KSU-aware wrapper now calls only `start-dnsmasq.sh`; that script owns the runit/manual choice and starts DNSProxy itself only on the manual path, preventing a duplicate proxy race. Runit services remain gated by the current kernel boot ID; no Android boot receiver or Termux:Boot hook is added.

## Preserved Firefox/RustDesk invariants

The Firefox PR's canonical sequence remains `~/init` then `~/krdnh` (or the explicit `~/initrdknh` operator entrypoint). The Firefox profile, Xauthority, X11 session, RustDesk keys, rendezvous/relay, Kali rootfs and PRoot desktop are not rewritten by the DISU helper. Firefox's live Google/Example Domain rendering and existing RustDesk desktop/peer state remain the acceptance baseline. A post-DISU-start `~/krdnh` retest is required.

## Single-pass `~/krdnh` integration dependency

The single-pass recovery work in PR #17 is **not present** in this PR #23
integration branch as of the reviewed source head `4e490d318791003be5e58754b3dc5e7a31735087`.

This was verified by fetching and comparing the tracked files:

- PR #22 branch `fix/kali-desktop-launcher-reboot-20261229` has
  `scripts/krdnh` blob `80c0f875c8876f5e361ccc1c175e3050953bd902` (current-boot auth gate + `rust-init` + canonical supervisor).
- PR #17 branch `fix/rustdesk-reconnect-single-pass-20261229` has
  `scripts/krdnh` blob `120cc61d01fdc2e7ef973631878c445e1b6d9535`.
- The scripts differ; PR #22's version does not contain the internal
  `~/rust-init start` recovery step present in PR #17.
- Their `tests/krdnh-bist.sh` files also differ. PR #17's BIST verifies
  single-pass authorization recovery and idempotency; PR #22's BIST covers
  the desktop/devpts path.

Both source branches have separate successful static CI evidence:
PR #17 run `52607437927` and PR #22 run `52654233284`. Those results do
not prove the combined script and test suite.

**Required reconciliation:** combine PR #17's single-pass current-boot KSU
authorization and canonical supervisor handoff with PR #22's Xauthority,
Firefox launcher and devpts repair behavior. Preserve one lifecycle owner;
do not copy one script over the other or start HBBS/HBBR as unmanaged
duplicates. Run the combined BIST and the complete NetHunter/RustDesk static
suite before deployment. Keep Issue #16 open until the combined implementation
is verified on the device through repeated one-command recovery.

## DISU/security invariants

- Reuse the installed DISU bridge and current broker/control protocol; do not build a second root transport.
- Preserve `allow_all_cli=false`, manager identity and all existing grants.
- Keep SELinux Enforcing by default; no silent setenforce or bypass.
- Do not reset or replace Kali rootfs, Firefox profile, RustDesk library, approved hosts source or KSU modules.
- Reclaim a stale broker socket/PID only when listener/process evidence proves it stale. Unknown/live process identity fails closed.

## Verification matrix

| Check | Current state |
|---|---|
| Historical real host UID/GID 0 in toolbox context | VERIFIED_BY_EXECUTION (historical device records) |
| Current KernelSU `su -M` host UID/GID 0 | VERIFIED_BY_EXECUTION |
| PR #21 native DISU/DNS regressions at source head | earlier source-head run passed all 18 steps; current source-head runs queued |
| PR #21 launcher regression | VERIFIED_BY_EXECUTION |
| PR #22 Firefox/RustDesk static checks | VERIFIED_BY_EXECUTION |
| Current live DISU socket/broker | NOT_PROVEN; last inspection found no listener |
| Kali-originated live `su -c 'id; id -Z'` after recovery | NOT_PROVEN |
| Second `~/init` idempotency after broker start | NOT_PROVEN |
| Firefox/RustDesk after live broker recovery | NOT_PROVEN |
| Physical reboot persistence of integrated stack | NOT_PROVEN |

No production runtime files were replaced during branch integration. Deployment remains gated on green CI for this exact commit, a manifest-verified Actions artifact, responsive RDC, live host UID/GID/context acceptance, and Firefox/RustDesk coexistence retest.


## Exact-head CI verification — 2026-12-30

The baseline source head for the four runs below was
`4e490d318791003be5e58754b3dc5e7a31735087` on
`integration/firefox-rustdesk-disu-bootstrap-20261230`. The following
GitHub Actions runs were fetched by that exact commit SHA and all completed
successfully. Later follow-up commits corrected workflow branch triggers and
the shell-executable path in the OOM test; those changes are listed below and
have not yet received fresh CI evidence:

| Workflow | Run | Result |
|---|---:|---|
| Build DISU Manager and checksum exact commit | `52666546420` (run 165) | SUCCESS |
| DISU native AArch64 and Manager build | `52666546414` (run 319) | SUCCESS |
| Android OOM guard static and synthetic tests | `52666546456` (run 86) | SUCCESS |
| Termux Kali launcher regression | `52666546440` (run 129) | SUCCESS |

The native workflow's exact-head run completed all steps, including mandatory
hosts/DNS default checks, native AArch64 build, shim UID and NetHunter
regressions, deterministic broker/JNI pin verification, Manager build/lint,
checksum generation and artifact upload. The other three runs completed their
Manager checksum, OOM/wakelock, and launcher validation steps respectively.

These are repository CI results only. They do not establish that the latest
artifact is installed or that the phone's live state is healthy.

## Post-audit CI/test cleanup — exact-head CI verified

The workflow/test cleanup was committed and verified on
`c4f5adb2da5cadb0f659b04fcf515296a810a525`:

- `cc6bcb86ea99357b9b1a4213595e837f1cd170be`: removed a duplicate
  push-branch entry from the Termux/Kali launcher workflow and added the
  integration branch to its push trigger.
- `d086016a4b4c01f6f495cc05b5af2cd1a5e26548`: added the integration branch
  to the Android OOM-guard workflow's push trigger.
- `54074c13d345923bb0aa3b6f34e34937b1fe2089`: corrected the synthetic OOM
  test's executable-path lookup from `/proc/$/exe` to `/proc/$/exe`.

Fresh exact-head GitHub Actions results for `c4f5adb2`:

| Workflow | Run | Result |
|---|---:|---|
| Android OOM guard (push) | `52821723452` (run 95) | SUCCESS |
| DISU native AArch64 / Manager (push) | `52821723624` (run 328) | SUCCESS |
| Android OOM guard (pull request) | `52821732916` (run 96) | SUCCESS |
| Termux/Kali launcher regression (pull request) | `52821733234` (run 136) | SUCCESS |
| DISU native AArch64 / Manager (pull request) | `52821732921` (run 329) | SUCCESS |
| DISU Manager checksum (pull request) | `52821733115` (run 171) | SUCCESS |

These are source/CI results for the exact `c4f5adb2` commit only. They
do not establish that the phone has the same scripts installed or that
the live services are running. The subsequent README-only documentation
commit `87565618c03ed5b8b299a151000cf794f65f8b55` did not change runtime
code and was not represented as a fresh workflow run.


## Remaining device acceptance gates

| Gate | Status |
|---|---|
| Current DISU broker/socket and live authorization | NOT_PROVEN |
| Kali-originated `su -c 'id; id -Z'` returns Android UID/GID 0 in `u:r:toolbox:s0` | NOT_PROVEN |
| Second `~/init` remains idempotent after broker activation | NOT_PROVEN |
| Firefox renders HTTPS pages after broker recovery | NOT_PROVEN |
| RustDesk saved-peer first frame, input and reconnect after broker recovery | NOT_PROVEN |
| Termux/RDC/RustDesk/Firefox sustained coexistence under Android memory pressure | NOT_PROVEN |
| Physical Android reboot persistence | NOT_PROVEN |
| Samsung One UI home-screen layout lock is disabled | NOT_PROVEN — separate Android launcher setting; not changed by the Kali XFCE launcher work |

The Samsung home-screen setting must be changed through the One UI launcher
settings UI after the Android device control channel is responsive. Do not
write an undocumented Settings database key or alter XFCE panel configuration
as a substitute: those are separate interfaces.

No production runtime files, policy grants, SELinux mode, Firefox profile,
RustDesk state, approved hosts source, KernelSU modules, or Kali rootfs were
modified by this integration session. Device deployment and acceptance remain
gated on responsive RDC, manifest-verified artifact deployment, live DISU
host UID/GID/context acceptance, and Firefox/RustDesk coexistence retest.


## RDC and Android foreground/background recheck — 2026-12-30

**BLOCKED / NOT_PROVEN:** The phone remained registered as `localhost`, but
the RDC registry heartbeat became stale (last seen 11 minutes ago in the
latest check). Two minimal shell probes (`echo` + `date`) each timed out with
`Timeout - no response from device`. A process-list RPC remained executing
for more than 10 minutes; a read-only multi-file request and recent-call
history request also timed out. RDC configuration metadata reports Android
arm64, Node.js 26.4.0, Desktop Commander 0.3.9 and process metadata PID
10116, but metadata is not a live shell round-trip.

No Android service, process, OOM score, app-op, battery policy, navigation
setting or home-screen setting was changed during this recheck. No existing
RustDesk, XFCE, Firefox, DNS or DISU process was stopped or restarted.

The source audit confirms the intended design remains present: the
runit-managed `commander` process is an OOM-guard target only when its Node/npm
process has a `runsv`/`runsvdir` ancestor; synthetic tests deliberately
exclude a manual duplicate. The runit-managed partial CPU wakelock is installed
by the manual KSU services-init path when Termux:API is available. Current-boot
installation, live process ancestry, wakelock acquisition, and Android
battery-optimization exemption remain NOT_PROVEN.

The user-reported Home/Recents launch behavior has not yet been reproduced
with live focus or activity logs. Do not attribute it to touchscreen ghost
input, an accessibility service, the navigation bar, or the launcher without
fresh evidence. Samsung One UI's `Lock Home screen layout` remains a separate
user-interface setting and is still NOT_PROVEN disabled.

### Samsung One UI settings reference — layout and navigation

The handset's Home/Recents controls are Android system navigation, not Kali
XFCE launcher entries. Samsung documents these controls as the left Recents
button, center Home button, and right Back button when button navigation is
selected. To remove the dedicated touch targets, the reversible UI option is
**Settings → Display → Navigation bar → Swipe gestures**; gesture sensitivity
and behavior depend on the installed One UI version. See Samsung's
[navigation bar guide](https://www.samsung.com/us/support/answer/ANS10002427/).

The separate **Lock Home screen layout** switch is reached by long-pressing
an empty area of the Home screen → **Settings** → turn **Lock Home screen
layout** OFF. This unlock action has not been performed remotely.

For accidental screen touches, Samsung's documented A14 path is
**Settings → Display → Accidental touch protection**. This feature is
intended for dark/pocket conditions, not proof or a cure for active-screen
ghost touches. Do not diagnose phantom touch from unwanted Home/Recents
transitions alone; capture foreground-activity/focus events and reproduce
the event before changing accessibility services, touch settings or
navigation behavior. See Samsung's [accidental-touch guidance](https://www.samsung.com/us/support/answer/ANS10003301/)
and the [Galaxy A14 5G user guide](https://content.syndigo.com/asset/1683b9ba-861e-4653-a11c-aa6ad8d87214/original.pdf).


## Superseding Shizuku-only reconnaissance — 2026-12-30

The earlier RDC-offline snapshot above is historical and is superseded by the live Shizuku-only capture in
[ANDROID-FOREGROUND-FOCUS-FORENSICS-20261230.md](ANDROID-FOREGROUND-FOCUS-FORENSICS-20261230.md).

- RDC reconnected; read-only shell access worked through `rish` as Android shell UID 2000. Ten foreground command probes over 81 seconds completed successfully. This is not a background soak.
- Current-boot Home/Recents transitions were SystemUI virtual-key injections (Home 3 / Recents 187) after touches were delivered to `NavigationBar0`. No active Broccoli UI automation or accessibility service was present. Finger press vs phantom digitizer remains NOT_PROVEN.
- The local, newer KRDNH implementation was synchronized into this branch. `scripts/krdnh` now gates relays on current-boot authorization and routes through `~/rust-init` plus the canonical RustDesk start lock; pre-init dry-run reported zero changes and blocked both relays.
- Added the Commander runit service source and updated Termux:Boot to use the PID-file-backed `service-daemon start` path with exported `SVDIR`/`LOGDIR`. The live duplicate runsvdir was reconciled to one manager.
- Disabled automatic DirtyInit retry by default in new Termux shells; explicit opt-in is `DIRTYINIT_AUTO_RETRY=1`. No DirtyInit or root initialization was run.
- KRDNH startup-safety CI run 22 (`52831600752`) and Android OOM guard static/synthetic CI run 138 (`52831600363`) passed.

Post-init DISU, OOM-priority, Firefox/RustDesk/Kali coexistence, and physical reboot acceptance remain NOT_PROVEN until the user manually establishes KSU and runs the authorized initialization sequence.
